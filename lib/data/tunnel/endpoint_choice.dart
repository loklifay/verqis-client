import 'dart:async';
import 'dart:io';

import '../../core/logging/app_logger.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../config/xray_flavour.dart';
import 'probe_address.dart';
import 'probe_result.dart';
import 'probe_target.dart';

const AppLogger _logger = AppLogger('endpoint');

/// Past a round trip and the server's work on a handshake.
const Duration _endpointStagger = Duration(milliseconds: 500);

/// The start waits on this, so a server whose every address is silent costs no
/// more than it.
const Duration endpointBudget = Duration(seconds: 3);

typedef HandshakeProbe = Future<ProbeResult> Function(HandshakeTarget target);

/// One answer per document, in their order, through the core.
typedef XrayProbe = Future<List<ProbeResult>> Function(List<String> documents);

/// [config] carrying, under [ConfigKeys.answeringAddress], the address of its
/// server's name that first answered a handshake, or the only one, see
/// [_withOnlyAddress]. Unchanged where there is none to name.
Future<Map<String, Object?>> withAnsweringEndpoint(
  Map<String, Object?> config, {
  required ServerLookup lookup,
  required HandshakeProbe probe,
  required XrayProbe xrayProbe,
  Duration stagger = _endpointStagger,
  Duration budget = endpointBudget,
}) async {
  final protocol = VpnProtocol.fromWireName(
    readString(config, ConfigKeys.protocol) ?? '',
  );
  if (protocol == VpnProtocol.xray) {
    return _withAnsweringXrayAddress(config, lookup: lookup, probe: xrayProbe);
  }
  if (protocol != VpnProtocol.awg && protocol != VpnProtocol.wireGuard) {
    return config;
  }
  if (config.containsKey(ConfigKeys.portHopping)) return config;
  final data = readObject(config, protocol!.configDataKey);
  final host = readString(data, ConfigKeys.hostName)?.trim();
  final port = readInt(data, ConfigKeys.port);
  final clientKey = readString(data, ConfigKeys.clientPrivKey);
  final serverKey = readString(data, ConfigKeys.serverPubKey);
  if (host == null || port == null || clientKey == null || serverKey == null) {
    return config;
  }
  if (InternetAddress.tryParse(host) != null) return config;

  final (addresses: candidates, :encrypted) = await _addressesOf(host, lookup);
  if (candidates.length < 2) {
    return _withOnlyAddress(config, candidates, encrypted: encrypted);
  }

  final answering = await _firstAnswering(
    candidates,
    (address) => probe(
      HandshakeTarget(
        host: address.address,
        port: port,
        clientPrivateKey: clientKey,
        serverPublicKey: serverKey,
        presharedKey: readString(data, ConfigKeys.pskKey),
        obfuscation: data,
      ),
    ),
    stagger: stagger,
    budget: budget,
  );
  if (answering == null) {
    _logger.info(
      'None of ${candidates.length} addresses of the server answered a '
      'handshake; the engine takes the first',
    );
    return config;
  }
  if (answering != candidates.first) {
    _logger.info(
      'The first of ${candidates.length} addresses of the server did not '
      'answer a handshake; another is used',
    );
  }
  return <String, Object?>{
    ...config,
    ConfigKeys.answeringAddress: answering.address,
  };
}

Future<Map<String, Object?>> _withAnsweringXrayAddress(
  Map<String, Object?> config, {
  required ServerLookup lookup,
  required XrayProbe probe,
}) async {
  final data = readObject(config, VpnProtocol.xray.configDataKey);
  final document = readString(data, ConfigKeys.config);
  final host = document == null ? null : xrayDatagramHost(document);
  if (document == null || host == null) return config;

  final (addresses: candidates, :encrypted) = await _addressesOf(host, lookup);
  if (candidates.length < 2) {
    return _withOnlyAddress(config, candidates, encrypted: encrypted);
  }
  final documents = [
    for (final address in candidates)
      xrayProbeDocuments(withXrayAddress(document, address.address)).first,
  ];
  final List<ProbeResult> answers;
  try {
    answers = await probe(documents);
  } on Object catch (error, stack) {
    _logger.warning('The addresses of the server were not asked', error, stack);
    return config;
  }

  InternetAddress? fastest;
  Duration? best;
  for (var i = 0; i < candidates.length && i < answers.length; i++) {
    if (answers[i] case ProbeAnswered(:final roundTrip)
        when best == null || roundTrip < best) {
      best = roundTrip;
      fastest = candidates[i];
    }
  }
  if (fastest == null) {
    _logger.info(
      'None of ${candidates.length} addresses of the server answered through '
      'the core; it takes the first',
    );
    return config;
  }
  if (fastest != candidates.first) {
    _logger.info(
      'Another of ${candidates.length} addresses of the server answered '
      'first through the core',
    );
  }
  return <String, Object?>{
    ...config,
    ConfigKeys.answeringAddress: fastest.address,
  };
}

/// The network's own answer is not handed on, nor a lone IPv6 address, as only
/// the engine knows whether the network reaches it.
Map<String, Object?> _withOnlyAddress(
  Map<String, Object?> config,
  List<InternetAddress> found, {
  required bool encrypted,
}) => switch (found) {
  [final address] when encrypted && address.type == InternetAddressType.IPv4 =>
    <String, Object?>{...config, ConfigKeys.answeringAddress: address.address},
  _ => config,
};

/// Distinct, in the order the resolver gave them, empty when it failed.
Future<ServerAddresses> _addressesOf(String host, ServerLookup lookup) async {
  try {
    final (:addresses, :encrypted) = await lookup(host);
    return (
      addresses: {for (final address in addresses) address.address: address}
          .values
          .toList(),
      encrypted: encrypted,
    );
  } on SocketException {
    return (addresses: const <InternetAddress>[], encrypted: false);
  }
}

/// The first of [candidates] whose probe answered, the next asked as well
/// whenever every one in flight has failed or none answered within [stagger].
/// Null when none answers within [budget].
Future<InternetAddress?> _firstAnswering(
  List<InternetAddress> candidates,
  Future<ProbeResult> Function(InternetAddress address) probe, {
  Duration stagger = _endpointStagger,
  Duration budget = endpointBudget,
}) {
  final chosen = Completer<InternetAddress?>();
  var started = 0;
  var inFlight = 0;
  Timer? next;

  void finish(InternetAddress? address) {
    if (chosen.isCompleted) return;
    next?.cancel();
    chosen.complete(address);
  }

  void ask() {
    final address = candidates[started++];
    inFlight++;
    next?.cancel();
    next = started < candidates.length ? Timer(stagger, ask) : null;

    void settle({required bool answered}) {
      inFlight--;
      if (answered) {
        finish(address);
      } else if (chosen.isCompleted) {
        return;
      } else if (started < candidates.length) {
        ask();
      } else if (inFlight == 0) {
        finish(null);
      }
    }

    probe(address).then(
      (result) => settle(answered: result is ProbeAnswered),
      onError: (Object error, StackTrace stack) {
        _logger.warning('A handshake probe failed', error, stack);
        settle(answered: false);
      },
    );
  }

  ask();
  final deadline = Timer(budget, () => finish(null));
  return chosen.future.whenComplete(deadline.cancel);
}
