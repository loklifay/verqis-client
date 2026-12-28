import 'package:meta/meta.dart';

/// Where the owner of a server answers the rule set for the keys it issued:
/// the server's own address inside the tunnel and a port it never publishes.
@immutable
final class ManagedRulesSource {
  const ManagedRulesSource({required this.address, required this.port});

  final String address;
  final int port;

  Uri get uri => Uri(scheme: 'http', host: address, port: port, path: '/rules');

  @override
  bool operator ==(Object other) =>
      other is ManagedRulesSource &&
      other.address == address &&
      other.port == port;

  @override
  int get hashCode => Object.hash(address, port);
}
