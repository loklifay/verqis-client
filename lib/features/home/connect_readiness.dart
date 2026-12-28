import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/desktop/service_client.dart';
import '../../data/desktop/service_providers.dart';
import '../../domain/server/server.dart';
import '../../domain/server/subscription.dart';
import '../servers/servers_providers.dart';

part 'connect_readiness.g.dart';

/// Why the tunnel cannot be raised right now, null when it can.
enum ConnectBlock {
  noServer,

  /// An admin config: the client half is generated on the server by the wizard.
  needsInstall,

  /// XRay on a build without it, OpenVPN, or a container newer than this app.
  unsupportedProtocol,

  /// No tunnel container at all — cleared, or set up with services only.
  noProtocol,

  /// The desktop service is missing or outdated, and its banner says so.
  serviceUnavailable,
}

@Riverpod(keepAlive: true)
ConnectBlock? connectBlock(Ref ref) {
  final service = ref.watch(desktopServiceStatusProvider).value;
  if (service != null && service != ServiceStatus.ready) {
    return ConnectBlock.serviceUnavailable;
  }

  final server = ref.watch(activeServerProvider);
  if (server == null) return ConnectBlock.noServer;
  // A Premium country gets its config as it is connected.
  final catalog = ref.watch(serversControllerProvider).value?.catalog;
  if (catalog?.groupOf(server.id)?.source is PremiumSource) return null;

  return switch (server.defaultContainer?.readiness) {
    ContainerReadiness.ready => null,
    ContainerReadiness.needsInstall => ConnectBlock.needsInstall,
    ContainerReadiness.unsupportedProtocol => ConnectBlock.unsupportedProtocol,
    ContainerReadiness.service || null => ConnectBlock.noProtocol,
  };
}
