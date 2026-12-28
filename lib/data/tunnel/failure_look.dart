import 'dart:async';
import 'dart:io';

import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/connection/connection_variant.dart';
import '../../domain/connection/failure_layers.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/server/server.dart';
import '../config/xray_flavour.dart';
import 'probe_address.dart';
import 'probe_result.dart';
import 'probe_target.dart';
import 'xray_probe_answers.dart';

const AppLogger _logger = AppLogger('failure');

/// Two repeats of a lost first packet of TCP, the second three seconds in.
const Duration failureStepTimeout = Duration(seconds: 5);

/// The most ports of a machine asked beside the entrance's own.
const int _otherPorts = 3;

/// One way into a server, as it is asked layer by layer.
@immutable
final class FailureLook {
  const FailureLook({
    required this.opening,
    required this.through,
    this.host,
    this.port,
    this.document,
    this.machinePorts = const <int>[],
    this.machineKnown = false,
  });

  final EntranceOpening opening;

  /// The server the device dials, first of a chain. Null for a storage.
  final String? host;
  final int? port;

  /// What to greet, that server alone. Null where nothing opens with TLS.
  final String? document;

  /// A request the way the session goes.
  final ProbeTarget through;

  final List<int> machinePorts;

  /// Whether [machinePorts] are ones the app knows to be open.
  final bool machineKnown;
}

/// Null for a protocol nothing can be asked of from outside.
FailureLook? failureLookAt(Server server, ConnectionVariant variant) {
  final through = probeTargetFor(server, variant);
  switch (through) {
    case HandshakeTarget(:final host, :final port):
      final known = _knownPorts(server, host);
      return FailureLook(
        opening: EntranceOpening.silent,
        host: host,
        port: port,
        through: through,
        machinePorts: known.isEmpty ? const [443] : known,
        machineKnown: known.isNotEmpty,
      );
    case XrayTarget(:final documents):
      final dialled = xrayDialledOf(documents.first);
      if (dialled == null) {
        return FailureLook(opening: EntranceOpening.silent, through: through);
      }
      final (:document, :host, :port, :masked) = dialled;
      final overTcp = xrayCarriesTcp(document);
      final known = [
        for (final other in _knownPorts(server, host))
          if (!overTcp || other != port) other,
      ];
      return FailureLook(
        opening: switch (masked) {
          _ when !overTcp => EntranceOpening.silent,
          true => EntranceOpening.reality,
          false => EntranceOpening.tls,
          null => EntranceOpening.plain,
        },
        host: host,
        port: port,
        document: overTcp && masked != null ? document : null,
        through: through,
        machinePorts: known.isEmpty
            ? [if (overTcp && port == 443) 80 else 443]
            : known,
        machineKnown: known.isNotEmpty,
      );
    case SshPortTarget() || NoProbeTarget() || null:
      return null;
  }
}

/// The TCP ports that ought to be open at [host]: its XRay entrances and SSH.
List<int> _knownPorts(Server server, String host) {
  bool isHere(String other) => other.toLowerCase() == host.toLowerCase();
  final ssh = sshPortTargetFor(server);
  final entrances = <int>{
    for (final container in server.containers)
      if (container.protocolConfig case XrayProtocolConfig(
        :final clientConfig?,
      ))
        for (final entrance in XrayEntrance.values)
          if (clientConfig.documentOf(entrance) case final document?)
            if (xrayDialledOf(document) case final dialled?
                when isHere(dialled.host) && xrayCarriesTcp(dialled.document))
              dialled.port,
  };
  return [
    if (ssh != null && isHere(ssh.host)) ssh.port,
    ...entrances,
  ].take(_otherPorts).toList();
}

/// How a look reaches the network, all of it past the app's own sockets where
/// a kill switch would hold them.
final class FailureSources {
  const FailureSources({
    required this.lookup,
    required this.reach,
    required this.through,
    required this.freezes,
  });

  final ServerLookup lookup;

  final Future<ServerReach> Function({List<String> doors, String? document})
  reach;

  final Future<ProbeResult> Function(ProbeTarget target) through;

  /// What a long answer through the documents came to.
  final Future<List<FreezeVerdict>> Function(List<String> documents) freezes;
}

/// Asks [look] from the name down and hands [report] what is known after each
/// answer, complete in the last.
Future<void> findFailure(
  FailureLook look,
  FailureSources sources, {
  required void Function(FailureLayers layers) report,
}) async {
  final host = look.host;
  final named = host != null && InternetAddress.tryParse(host) == null;
  var layers = FailureLayers(
    opening: look.opening,
    port: look.port,
    named: named,
    machineKnown: look.machineKnown,
    asksHandshake: look.through is HandshakeTarget,
  );
  void learn(FailureLayers next) => report(layers = next);
  learn(layers);

  var asked = look;
  if (host != null) {
    final address = await _addressOf(host, sources.lookup);
    if (named) {
      learn(
        layers.copyWith(
          name: switch (address) {
            null => ServerNameAnswer.missing,
            final found when _isNoServers(found) => ServerNameAnswer.misled,
            _ => ServerNameAnswer.found,
          },
        ),
      );
    }
    if (address == null || layers.name == ServerNameAnswer.misled) {
      learn(layers.copyWith(complete: true));
      return;
    }
    asked = _at(look, host, address);
  }

  Future<void> through() async {
    final answer = await _through(asked, sources);
    learn(layers.copyWith(through: answer));
  }

  Future<void> doors() async {
    final host = asked.host;
    if (host == null) return;
    final port = asked.port;
    final overTcp = asked.opening != EntranceOpening.silent && port != null;
    final reached = await _reach(
      sources,
      doors: [
        if (overTcp) _door(host, port),
        for (final other in asked.machinePorts) _door(host, other),
      ],
    );
    if (reached == null) return;
    final own = overTcp ? reached.doors.first : null;
    learn(
      layers.copyWith(
        door: own,
        machine: _best(overTcp ? reached.doors.skip(1) : reached.doors),
      ),
    );
    if (own != ServerDoor.open || asked.document == null) return;
    final greeted = await _reach(sources, document: asked.document);
    learn(layers.copyWith(greeting: greeted?.greeting));
  }

  await (through(), doors()).wait;
  learn(layers.copyWith(complete: true));
}

/// The first IPv4 one, as a network without IPv6 is the more common.
Future<InternetAddress?> _addressOf(String host, ServerLookup lookup) async {
  if (InternetAddress.tryParse(host) case final literal?) return literal;
  try {
    final (:addresses, encrypted: _) = await lookup(host);
    return addresses
            .where((address) => address.type == InternetAddressType.IPv4)
            .firstOrNull ??
        addresses.firstOrNull;
  } on SocketException {
    return null;
  }
}

/// Loopback, the unspecified address and the range fake answers come from. A
/// private one may well be a server at home.
bool _isNoServers(InternetAddress address) {
  final bytes = address.rawAddress;
  return address.isLoopback ||
      bytes.every((byte) => byte == 0) ||
      (bytes.length == 4 && bytes[0] == 198 && (bytes[1] & 0xfe) == 18);
}

FailureLook _at(FailureLook look, String host, InternetAddress address) {
  final literal = address.address;
  String moved(String document) =>
      withXrayEndpoint(document, from: host, host: literal);
  return FailureLook(
    opening: look.opening,
    host: literal,
    port: look.port,
    document: switch (look.document) {
      final String document => moved(document),
      null => null,
    },
    through: switch (look.through) {
      final HandshakeTarget target => HandshakeTarget(
        host: literal,
        port: target.port,
        clientPrivateKey: target.clientPrivateKey,
        serverPublicKey: target.serverPublicKey,
        presharedKey: target.presharedKey,
        obfuscation: target.obfuscation,
      ),
      XrayTarget(:final documents) => XrayTarget(
        documents: [for (final document in documents) moved(document)],
      ),
      final other => other,
    },
    machinePorts: look.machinePorts,
    machineKnown: look.machineKnown,
  );
}

String _door(String host, int port) =>
    host.contains(':') ? '[$host]:$port' : '$host:$port';

ServerDoor? _best(Iterable<ServerDoor> doors) =>
    ServerDoor.values.where(doors.contains).firstOrNull;

Future<ServerReach?> _reach(
  FailureSources sources, {
  List<String> doors = const <String>[],
  String? document,
}) async {
  try {
    return await sources.reach(doors: doors, document: document);
  } on AppFailure catch (failure) {
    _logger.failure('The server could not be looked at', failure);
    return null;
  }
}

Future<ThroughAnswer> _through(FailureLook look, FailureSources sources) async {
  switch (await sources.through(look.through)) {
    case ProbeSilence():
      return ThroughAnswer.silent;
    case ProbeUnaskable():
      return ThroughAnswer.unasked;
    case ProbeAnswered():
  }
  if (look.through case XrayTarget(:final documents)
      when look.opening != EntranceOpening.silent) {
    try {
      final verdicts = await sources.freezes(documents);
      if (verdicts.isNotEmpty &&
          verdicts.every((verdict) => verdict == FreezeVerdict.frozen)) {
        return ThroughAnswer.frozen;
      }
    } on AppFailure catch (failure) {
      _logger.failure('The freeze check could not ask', failure);
    }
  }
  return ThroughAnswer.answered;
}
