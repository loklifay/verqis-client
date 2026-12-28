import 'package:meta/meta.dart';

/// A local network behind a router on one of the device's own networks: the
/// desktop service lays its route through [gateway] on the interface whose
/// subnet holds it, rather than through the default gateway.
@immutable
final class LocalNetworkRoute {
  const LocalNetworkRoute({required this.network, required this.gateway});

  final String network;
  final String gateway;

  @override
  bool operator ==(Object other) =>
      other is LocalNetworkRoute &&
      other.network == network &&
      other.gateway == gateway;

  @override
  int get hashCode => Object.hash(network, gateway);
}
