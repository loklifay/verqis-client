import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../platform/host_capabilities.dart';
import 'service_client.dart';
import 'service_registration.dart';

part 'service_providers.g.dart';

@Riverpod(keepAlive: true)
ServiceClient serviceClient(Ref ref) {
  final client = ServiceClient();
  ref.onDispose(() => unawaited(client.dispose()));
  return client;
}

/// Never emits where there is no service, so a watching widget draws nothing.
@Riverpod(keepAlive: true)
Stream<ServiceStatus> desktopServiceStatus(Ref ref) async* {
  if (!hasDesktopService) return;
  yield* ref.watch(serviceClientProvider).statuses;
}

/// What the service says of itself, read again on every change of its state. One
/// that has not answered yet is taken for one that can, as nothing runs under it.
bool serviceCan(Ref ref, bool Function(ServiceClient client) able) {
  final ready =
      ref.watch(desktopServiceStatusProvider).value == ServiceStatus.ready;
  final client = ref.watch(serviceClientProvider);
  return !ready || !client.answered || able(client);
}

/// The engines of a phone come with the application, so they always can.
@Riverpod(keepAlive: true)
bool serviceMatchesCategories(Ref ref) =>
    !hasDesktopService || serviceCan(ref, (client) => client.matchesCategories);

@Riverpod(keepAlive: true)
bool serviceAsksNetworkResolver(Ref ref) =>
    !hasDesktopService ||
    serviceCan(ref, (client) => client.asksNetworkResolver);

/// Never emits where there is no service.
@Riverpod(keepAlive: true)
Stream<int> serviceCallConnection(Ref ref) async* {
  if (!hasDesktopService) return;
  yield* ref.watch(serviceClientProvider).callConnections;
}

@Riverpod(keepAlive: true)
ServiceRegistrationProbe serviceRegistrationProbe(Ref ref) =>
    serviceIsRegistered;

/// Non-null when the service is installed but not answering, re-asked on every
/// status change.
@Riverpod(keepAlive: true)
Future<ServiceRegistered?> desktopServiceStopped(Ref ref) async {
  final status = await ref.watch(desktopServiceStatusProvider.future);
  if (status != ServiceStatus.unavailable) return null;
  return ref.watch(serviceRegistrationProbeProvider)();
}

/// Null where there is no service or it has not been reached.
@Riverpod(keepAlive: true)
String? desktopServiceRelease(Ref ref) {
  // Rebuilds when the connection brings the release.
  ref.watch(desktopServiceStatusProvider);
  return ref.watch(serviceClientProvider).release;
}
