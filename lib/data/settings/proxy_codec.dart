import '../../domain/network/trusted_network.dart';
import '../../domain/settings/proxy_profile.dart';
import '../config/json_read.dart';

abstract final class ProxyKeys {
  static const String profile = 'proxy';

  static const String mode = 'mode';
  static const String port = 'port';
  static const String user = 'user';
  static const String password = 'password';
  static const String rules = 'rules';
}

/// The keys both native sides read, so stored and sent blocks share a shape.
Map<String, Object?> encodeProxyProfile(ProxyProfile profile) =>
    <String, Object?>{
      ProxyKeys.mode: profile.mode.wire,
      ProxyKeys.port: profile.port,
      ProxyKeys.user: profile.user,
      ProxyKeys.password: profile.password,
      ProxyKeys.rules: profile.rulesApply,
    };

ProxyProfile decodeProxyProfile(Map<String, Object?> document) {
  final port = readInt(document, ProxyKeys.port) ?? defaultProxyPort;
  return ProxyProfile(
    mode: ProxyMode.parse(document[ProxyKeys.mode]),
    port: port >= 1 && port <= 65535 ? port : defaultProxyPort,
    user: readString(document, ProxyKeys.user) ?? '',
    password: readString(document, ProxyKeys.password) ?? '',
    // Absent means on: older documents describe sessions whose rules acted.
    rulesApply: document[ProxyKeys.rules] != false,
  );
}

/// Null means a tunnel session to both native sides. An incomplete profile is
/// refused before it gets here.
Map<String, Object?>? proxyConfigBlock(ProxyProfile profile) {
  if (!profile.enabled) return null;
  return <String, Object?>{
    ProxyKeys.mode: profile.mode.wire,
    ProxyKeys.port: profile.port,
    ProxyKeys.user: profile.user,
    ProxyKeys.password: profile.password,
    ProxyKeys.rules: profile.rulesApply,
  };
}

/// Each network as `{address, transport}`, anything else is skipped.
List<ProxyAddress> decodeProxyAddresses(Object? value) => [
  if (value case final List<Object?> networks)
    for (final network in networks)
      if (network case {
        'address': final String address,
        'transport': final String transport,
      })
        proxyAddressOf(address, transport),
];

/// [transport] by its wire name, one this side does not know is `other`.
ProxyAddress proxyAddressOf(String address, String transport) => ProxyAddress(
  address: address,
  transport: NetworkTransport.values.firstWhere(
    (candidate) => candidate.name == transport,
    orElse: () => NetworkTransport.other,
  ),
);

ProxySession decodeProxySession(Object? value) {
  if (value is! Map) return ProxySession.none;
  final document = <String, Object?>{
    for (final field in value.entries)
      if (field.key case final String key) key: field.value,
  };
  final listening = readString(document, 'listening') ?? '';
  if (listening.isEmpty) return ProxySession.none;
  return ProxySession(
    listening: listening,
    shared: document['shared'] == true,
    reachable: readString(document, 'reachable') ?? '',
    addresses: decodeProxyAddresses(document['addresses']),
    clients: switch (document['clients']) {
      final int count when count >= 0 => count,
      _ => null,
    },
    guests: switch (document['guests']) {
      final List<Object?> guests => [
        for (final guest in guests)
          if (guest case {'id': final String id})
            ProxyGuest(
              id: id,
              until: switch (guest['untilMillis']) {
                final int millis when millis > 0 =>
                  DateTime.fromMillisecondsSinceEpoch(millis),
                _ => null,
              },
              localNetwork: guest['localNetwork'] == true,
            ),
      ],
      _ => null,
    },
  );
}
