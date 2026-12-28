import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/connection/connection_state.dart';
import '../../domain/network/trusted_network.dart';
import '../networks/trusted_networks_providers.dart';
import '../servers/servers_providers.dart';
import '../settings/settings_providers.dart';
import 'connection_fallback_providers.dart';
import 'connection_providers.dart';
import 'start_guard_providers.dart';

/// Raises the tunnel once at start and, with trusted networks, on every return
/// to the screen — never in the network it went down in, which is what tells
/// «stopped by hand» from «stopped elsewhere».
class AutoConnect extends ConsumerStatefulWidget {
  const AutoConnect({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<AutoConnect> createState() => _AutoConnectState();
}

class _AutoConnectState extends ConsumerState<AutoConnect> {
  AppLifecycleListener? _lifecycle;

  NetworkFingerprint? _downIn;

  /// The first frame counts as a return to view, so start and return race.
  bool _deciding = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onShow: () => unawaited(_onShow()));
    unawaited(_start());
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  bool get _rulesAreTheServices =>
      ref.read(networkRulesInServiceProvider) && _trusted.isNotEmpty;

  List<TrustedNetwork> get _trusted =>
      ref.read(trustedNetworksControllerProvider).value ?? const [];

  /// From the list rather than a network provider: an auto-disposed one read
  /// across an `await` is loading again and says «not trusted».
  bool _isTrusted(ObservedNetwork current) {
    final routersRead = ref.read(networkRulesInServiceProvider);
    return _trusted.any(
      (network) => network.covers(current, routersRead: routersRead),
    );
  }

  bool get _wanted =>
      ref.read(autoConnectControllerProvider) &&
      !ref.read(obfuscationTuningActiveProvider);

  Future<void> _start() async {
    if (_deciding || !_wanted) return;
    _deciding = true;
    try {
      // A tunnel left up by the copy before this one reads as down until then.
      await ref.read(connectionStateControllerProvider.notifier).whenKnown();
      if (!mounted || !_wanted) return;
      // At a cold start a list still being read would pass for an empty one.
      await ref.read(trustedNetworksControllerProvider.future);
      if (!mounted || _rulesAreTheServices) return;
      final servers = await ref.read(serversControllerProvider.future);
      final active = servers.activeServer;
      if (!mounted || active == null) return;
      await ref.read(startGuardControllerProvider.notifier).recover();
      if (!mounted) return;
      if (ref.read(connectionStateControllerProvider) !=
          ConnectionStatus.disconnected) {
        return;
      }
      if (ref.read(pausedUntilControllerProvider) != null) return;
      if (await _standingInATrustedNetwork()) return;
      if (!mounted) return;
      await _raise(active.id);
    } finally {
      _deciding = false;
    }
  }

  Future<void> _onShow() async {
    if (_deciding || !_wanted) return;
    if (ref.read(networkRulesInServiceProvider)) return;
    if (_trusted.isEmpty) return;
    if (ref.read(connectionStateControllerProvider) !=
        ConnectionStatus.disconnected) {
      return;
    }
    if (ref.read(pausedUntilControllerProvider) != null) return;

    _deciding = true;
    try {
      final current = await _observeNetwork();
      if (current == null || !mounted) return;
      if (current.fingerprint == _downIn) return;
      if (_isTrusted(current)) return;
      final active = ref.read(activeServerProvider);
      if (active == null) return;

      await _raise(active.id);
    } finally {
      _deciding = false;
    }
  }

  /// The return to the screen can get here first at launch, so it recovers too.
  Future<void> _raise(String serverId) async {
    final guard = ref.read(startGuardControllerProvider.notifier);
    await guard.recover();
    if (!mounted || guard.holdsBack(serverId)) return;
    await guard.raising(serverId);
    if (!mounted) return;
    await ref.read(connectionFallbackControllerProvider.notifier).connect();
    guard.raised();
  }

  Future<bool> _standingInATrustedNetwork() async {
    if (_trusted.isEmpty) return false;
    final current = await _observeNetwork();
    return mounted && current != null && _isTrusted(current);
  }

  /// Also records the system name of the network: nothing else fills it in once
  /// the permission is granted.
  Future<ObservedNetwork?> _observeNetwork() async {
    ref.invalidate(currentNetworkProvider);
    final current = await ref.read(currentNetworkProvider.future);
    if (current == null || !mounted) return null;
    await ref
        .read(trustedNetworksControllerProvider.notifier)
        .observed(current);
    return current;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ConnectionStatus>(connectionStateControllerProvider, (
      previous,
      next,
    ) {
      if (next != ConnectionStatus.disconnected) return;
      unawaited(_rememberWhereItWentDown());
    });
    return widget.child;
  }

  Future<void> _rememberWhereItWentDown() async {
    if (ref.read(obfuscationTuningActiveProvider)) return;
    if (ref.read(networkRulesInServiceProvider)) return;
    if (_trusted.isEmpty) return;
    ref.invalidate(currentNetworkProvider);
    _downIn = (await ref.read(currentNetworkProvider.future))?.fingerprint;
  }
}
