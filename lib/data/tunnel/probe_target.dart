import 'dart:convert';

import 'package:meta/meta.dart';

import '../../domain/connection/connection_variant.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../config/awg_conf.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../config/xray_balancer.dart';
import '../config/xray_fingerprint.dart';
import '../config/xray_outbound_migration.dart';

sealed class ProbeTarget {
  const ProbeTarget();
}

@immutable
final class HandshakeTarget extends ProbeTarget {
  const HandshakeTarget({
    required this.host,
    required this.port,
    required this.clientPrivateKey,
    required this.serverPublicKey,
    this.presharedKey,
    this.obfuscation = const <String, Object?>{},
  });

  final String host;
  final int port;
  final String clientPrivateKey;
  final String serverPublicKey;
  final String? presharedKey;

  /// Empty for plain WireGuard.
  final Map<String, Object?> obfuscation;

  /// Two probes of one key race and the server drops one, so a live server
  /// reads as dead. The server key tells containers on one address apart
  /// without putting a private key in a map key.
  String get contention => '$host:$port:$serverPublicKey';
}

/// Asked for a page through a core raised on the entrance's own outbounds, as
/// a client that shows a ping asks: an answer means the way in, the exit and
/// the way back all work, whatever carries them.
@immutable
final class XrayTarget extends ProbeTarget {
  const XrayTarget({required this.documents});

  /// Outbounds, one document per server a balancer picks among.
  final List<String> documents;
}

/// The machine rather than a way in: asked only for a server none of whose
/// entrances can be.
@immutable
final class SshPortTarget extends ProbeTarget {
  const SshPortTarget({required this.host, required this.port});

  final String host;
  final int port;
}

/// Recorded, so the row can say it is not checked.
@immutable
final class NoProbeTarget extends ProbeTarget {
  const NoProbeTarget(this.reason);

  final String reason;
}

/// Null when [server] has no such entrance. Only the WireGuard family and XRay
/// can be asked, the rest are not «unreachable».
ProbeTarget? probeTargetFor(Server server, ConnectionVariant variant) {
  if (variant.serverId != server.id) return null;
  for (final container in server.containers) {
    if (container.containerName != variant.containerName) continue;
    final config = container.protocolConfig;
    if (config case XrayProtocolConfig(:final clientConfig?)) {
      return switch (clientConfig.documentOf(variant.entrance)) {
        final String document => _xrayTarget(document),
        null => null,
      };
    }
    final client = switch (config) {
      AwgProtocolConfig(:final clientConfig) => clientConfig,
      WireGuardProtocolConfig(:final clientConfig) => clientConfig,
      _ => null,
    };
    if (client == null) return const NoProbeTarget('protocol');
    return HandshakeTarget(
      host: client.hostName,
      port: variant.endpointPort ?? client.port,
      clientPrivateKey: client.clientPrivateKey,
      serverPublicKey: client.serverPublicKey,
      presharedKey: client.presharedKey,
      obfuscation: switch (container.secondObfuscation) {
        final second? when variant.secondSet => clientWithObfuscation(
          config.client,
          second.settings,
        ),
        _ => config.client,
      },
    );
  }
  return null;
}

/// Null without SSH access, or behind a jump host, whose own port it would time.
SshPortTarget? sshPortTargetFor(Server server) {
  final credentials = server.credentials;
  if (credentials == null || credentials.jumpHost != null) return null;
  return SshPortTarget(host: server.hostName, port: credentials.port);
}

ProbeTarget _xrayTarget(String nativeConfig) {
  final documents = xrayProbeDocuments(nativeConfig);
  if (documents.isEmpty) return const NoProbeTarget('document');
  return XrayTarget(documents: documents);
}

/// Empty when there are no outbounds. Inbounds and rules go, as a rule could
/// send the page past every outbound. A balancer gives a document per server it
/// picks among, as until its observatory answers it dials the fallback.
List<String> xrayProbeDocuments(String nativeConfig) {
  final decoded = decodeJsonObject(nativeConfig);
  if (decoded == null) return const [];
  final outbounds = readObjectList(decoded, 'outbounds');
  final candidates = xrayBalancerCandidates(decoded);
  final leading = candidates.isEmpty
      ? [?xrayServerOutbound(decoded)]
      : candidates;
  return [
    for (final first in leading)
      // The session greets with the browser's fingerprint, so the probe too.
      jsonEncode(
        withCurrentOutbounds(
          withBrowserFingerprint(<String, Object?>{
            'outbounds': _chainOf(first, outbounds),
          }),
        ),
      ),
  ];
}

/// One document per outbound that may carry the XRay session under [config],
/// dialled as the session does. Empty for any other.
List<String> sessionProbeDocuments(Map<String, Object?> config) {
  final protocol = VpnProtocol.fromWireName(
    readString(config, ConfigKeys.protocol) ?? '',
  );
  if (protocol == null || !protocol.runsOnXray) return const [];
  final data = readObject(config, protocol.configDataKey);
  final document = decodeJsonObject(readString(data, ConfigKeys.config) ?? '');
  if (document == null) return const [];
  final outbounds = readObjectList(document, 'outbounds');
  final carrying = readStringList(data, ConfigKeys.tunnelOutbounds).toSet();
  return [
    for (final outbound in outbounds)
      if (carrying.contains(readString(outbound, 'tag')))
        jsonEncode(<String, Object?>{
          'outbounds': _chainOf(outbound, outbounds),
        }),
  ];
}

/// [first] and every outbound it reaches its server through, the rule the
/// probe core reads a document by. The rest would grow each document of a
/// balancer by every server of the subscription.
List<Map<String, Object?>> _chainOf(
  Map<String, Object?> first,
  List<Map<String, Object?>> outbounds,
) {
  final byTag = <String, Map<String, Object?>>{
    for (final outbound in outbounds)
      if (readString(outbound, 'tag') case final String tag) tag: outbound,
  };
  final chain = [first];
  final taken = <String>{?readString(first, 'tag')};
  for (var next = 0; next < chain.length; next++) {
    final outbound = chain[next];
    final through = [
      readString(
        readObject(readObject(outbound, 'streamSettings'), 'sockopt'),
        'dialerProxy',
      ),
      readString(readObject(outbound, 'proxySettings'), 'tag'),
    ];
    for (final tag in through.nonNulls) {
      final hop = byTag[tag];
      if (hop != null && taken.add(tag)) chain.add(hop);
    }
  }
  return chain;
}
