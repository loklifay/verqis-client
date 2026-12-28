import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/network/trusted_networks_repository.dart';
import '../../data/platform/host_capabilities.dart' as capabilities;
import '../../data/platform/platform_providers.dart';
import '../../data/storage/storage_providers.dart';
import '../../domain/network/trusted_network.dart';

part 'trusted_networks_providers.g.dart';

@Riverpod(keepAlive: true)
bool trustedNetworksSupported(Ref ref) =>
    Platform.isAndroid || capabilities.hasDesktopService;

/// True where the side acting on the rules outlives the application (the
/// desktop service). On Android [AutoConnect] carries half of the decision.
@Riverpod(keepAlive: true)
bool networkRulesInService(Ref ref) => capabilities.networkRulesInService;

/// The document both controllers below show a part of. Whoever writes it past
/// them invalidates this one.
@Riverpod(keepAlive: true)
class NetworkRulesController extends _$NetworkRulesController {
  @override
  Future<NetworkRules> build() async {
    const NetworkRules none = (trusted: [], servers: []);
    if (!ref.watch(trustedNetworksSupportedProvider)) return none;
    final repository = await ref.watch(
      trustedNetworksRepositoryProvider.future,
    );
    return switch (await repository.loadAll()) {
      Success(:final value) => value,
      Failure() => none,
    };
  }

  Future<Result<void>> change(
    NetworkRules Function(NetworkRules rules) change,
  ) async {
    final repository = await ref.read(trustedNetworksRepositoryProvider.future);
    switch (await repository.change(change)) {
      case Success(:final value):
        if (ref.mounted) state = AsyncData(value);
        return const Result.success(null);
      case Failure(:final failure):
        return Result.failure(failure);
    }
  }
}

/// Membership is the mark: a network in the list is trusted.
@Riverpod(keepAlive: true)
class TrustedNetworksController extends _$TrustedNetworksController {
  @override
  Future<List<TrustedNetwork>> build() async =>
      (await ref.watch(networkRulesControllerProvider.future)).trusted;

  bool _covers(TrustedNetwork network, ObservedNetwork current) => network
      .covers(current, routersRead: ref.read(networkRulesInServiceProvider));

  Future<Result<void>> trust(ObservedNetwork current) => _mutate(
    (networks) => [
      for (final network in networks)
        if (!_covers(network, current)) network,
      TrustedNetwork(
        fingerprint: current.fingerprint,
        name: current.name,
        routerMac: current.routerMac,
      ),
    ],
  );

  /// For an entry saved before routers were told apart.
  Future<Result<void>> bindToRouter(ObservedNetwork current) => _mutate(
    (networks) => [
      for (final network in networks)
        if (network.routerMac == null && _covers(network, current))
          network.copyWith(routerMac: current.routerMac)
        else
          network,
    ],
  );

  Future<Result<void>> forget(TrustedNetwork gone) => _mutate(
    (networks) => [
      for (final network in networks)
        if (network.place != gone.place) network,
    ],
  );

  /// One write, so a failure cannot leave a half-forgotten list.
  Future<Result<void>> forgetAll() => _mutate((networks) => const []);

  /// Puts [gone] back where they stood in [before], in one write. A network
  /// trusted since keeps its own entry, one forgotten since stays out.
  Future<Result<void>> restore(
    List<TrustedNetwork> gone, {
    required List<TrustedNetwork> before,
  }) => _mutate((networks) {
    final returning = {for (final network in gone) network.place};
    final now = {for (final network in networks) network.place: network};
    final placed = {for (final network in before) network.place};
    return [
      for (final network in before)
        if (now[network.place] case final kept?)
          kept
        else if (returning.contains(network.place))
          network,
      for (final network in networks)
        if (!placed.contains(network.place)) network,
    ];
  });

  /// An empty [label] drops the caption.
  Future<Result<void>> rename(TrustedNetwork renamed, String? label) => _mutate(
    (networks) => [
      for (final network in networks)
        if (network.place == renamed.place)
          TrustedNetwork(
            fingerprint: network.fingerprint,
            label: (label ?? '').trim().isEmpty ? null : label!.trim(),
            name: network.name,
            routerMac: network.routerMac,
          )
        else
          network,
    ],
  );

  Future<Result<void>> observed(ObservedNetwork current) {
    final name = current.name;
    if (name == null) return Future.value(const Result.success(null));
    final known = state.value
        ?.where((network) => _covers(network, current))
        .firstOrNull;
    if (known == null || known.name == name) {
      return Future.value(const Result.success(null));
    }
    return _mutate(
      (networks) => [
        for (final network in networks)
          if (_covers(network, current))
            network.copyWith(name: name)
          else
            network,
      ],
    );
  }

  Future<Result<void>> _mutate(
    List<TrustedNetwork> Function(List<TrustedNetwork> networks) change,
  ) async {
    final changed = await ref
        .read(networkRulesControllerProvider.notifier)
        .change(
          (rules) => (trusted: change(rules.trusted), servers: rules.servers),
        );
    if (ref.mounted) await future;
    return changed;
  }
}

/// The server chosen for a kind of network or for one network. The rest go to
/// the active server.
@Riverpod(keepAlive: true)
class NetworkServersController extends _$NetworkServersController {
  @override
  Future<List<NetworkServerRule>> build() async =>
      (await ref.watch(networkRulesControllerProvider.future)).servers;

  /// A null [serverId] hands the place back to the active server, a null
  /// [container] leaves the way in to the server's own choice.
  Future<Result<void>> choose(
    NetworkTransport transport, {
    NetworkFingerprint? fingerprint,
    String? serverId,
    String? container,
  }) async {
    final place = NetworkServerRule(
      transport: transport,
      fingerprint: fingerprint,
      serverId: serverId ?? '',
      container: container,
    );
    final changed = await ref
        .read(networkRulesControllerProvider.notifier)
        .change(
          (rules) => (
            trusted: rules.trusted,
            servers: [
              for (final rule in rules.servers)
                if (!rule.samePlace(place)) rule,
              if (serverId != null) place,
            ],
          ),
        );
    if (ref.mounted) await future;
    return changed;
  }
}

/// Its own leaf, so a screen watching it does not rebuild on every counter.
@Riverpod(keepAlive: true)
class ServiceNetworkController extends _$ServiceNetworkController {
  @override
  ObservedNetwork? build() => null;

  void report(ObservedNetwork? network) => state = network;
}

/// On the desktop taken from the service status, since asking again here could
/// name a network the service made no decision about. Kept alive: the server
/// measurement reads it from an app-long provider, every reader invalidates it first.
@Riverpod(keepAlive: true)
Future<ObservedNetwork?> currentNetwork(Ref ref) async {
  if (!ref.watch(trustedNetworksSupportedProvider)) return null;
  if (ref.watch(networkRulesInServiceProvider)) {
    return ref.watch(serviceNetworkControllerProvider);
  }
  return ref.watch(systemChannelProvider).currentNetwork();
}

const AppLogger _logger = AppLogger('networks');

Future<NetworkFingerprint?> freshNetworkFingerprint(Ref ref) async =>
    (await freshNetwork(ref))?.fingerprint;

/// The network the device stands on, asked afresh. Null where it cannot say.
Future<ObservedNetwork?> freshNetwork(Ref ref) async {
  ref.invalidate(currentNetworkProvider);
  try {
    return await ref.read(currentNetworkProvider.future);
  } on Object catch (error) {
    _logger.debug('The network could not be read: $error');
    return null;
  }
}

/// Always true on the desktop, where the service reads the SSID. Elsewhere
/// re-asked on resume, since the permission can be given in system settings.
@riverpod
Future<bool> networkNamesGranted(Ref ref) async {
  if (!ref.watch(trustedNetworksSupportedProvider)) return false;
  if (ref.watch(networkRulesInServiceProvider)) return true;
  final lifecycle = AppLifecycleListener(onShow: ref.invalidateSelf);
  ref.onDispose(lifecycle.dispose);
  return ref.watch(systemChannelProvider).networkNamesGranted();
}

/// Whether a name can be obtained here at all. True on the desktop, where the
/// service reads it regardless. False from Android 13, where no permission this
/// build asks for yields one.
@riverpod
Future<bool> networkNamesSupported(Ref ref) async {
  if (!ref.watch(trustedNetworksSupportedProvider)) return false;
  if (ref.watch(networkRulesInServiceProvider)) return true;
  return ref.watch(systemChannelProvider).networkNamesSupported();
}
