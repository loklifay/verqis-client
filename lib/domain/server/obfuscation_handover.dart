import 'package:meta/meta.dart';

/// Where a key's container answers the obfuscation set its owner prepared:
/// the AmneziaWG interface's own address inside the tunnel and a port it never
/// publishes.
@immutable
final class ObfuscationSource {
  const ObfuscationSource({required this.address, required this.port});

  final String address;
  final int port;

  Uri uriOf(String containerName) => Uri(
    scheme: 'http',
    host: address,
    port: port,
    path: '/obfuscation/$containerName',
  );

  @override
  bool operator ==(Object other) =>
      other is ObfuscationSource &&
      other.address == address &&
      other.port == port;

  @override
  int get hashCode => Object.hash(address, port);
}

/// The set a container holds beside the one its config carries: one its server
/// [prepared], or the one it carried before the fallback switched them. Only a
/// prepared one goes when the server withdraws it.
@immutable
final class SecondObfuscation {
  const SecondObfuscation({required this.settings, required this.prepared});

  final Map<String, String> settings;
  final bool prepared;

  bool sameSetAs(Map<String, String> other) =>
      settings.length == other.length &&
      settings.entries.every((entry) => other[entry.key] == entry.value);

  @override
  bool operator ==(Object other) =>
      other is SecondObfuscation &&
      other.prepared == prepared &&
      sameSetAs(other.settings);

  @override
  int get hashCode => Object.hash(
    prepared,
    Object.hashAllUnordered(
      settings.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
  );
}
