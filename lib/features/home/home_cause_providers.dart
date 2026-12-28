import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../data/desktop/service_client.dart';
import '../../data/desktop/service_providers.dart';
import '../../domain/connection/connection_state.dart';
import 'connection_fallback_providers.dart';
import 'connection_providers.dart';
import '../settings/proxy_providers.dart';
import 'start_guard_providers.dart';
import 'system_proxy_providers.dart';
import 'tunnel_silence_providers.dart';

part 'home_cause_providers.g.dart';

/// Everything the home screen may warn about, most fundamental first: when
/// several hold at once, the first one that is shown is the one on screen.
enum HomeWarning {
  /// The network answers only with a sign-in page.
  portal,

  /// Nothing outside the network answers.
  offline,

  service,

  /// The kill switch mode is on and the machine is open.
  killSwitchFailed,

  foreignTunnel,

  /// Windows sends browsers to a loopback proxy nothing listens on.
  deadProxy,

  /// A tunnel that is up and carrying nothing back.
  silence,

  /// A tunnel that is up and never heard back from the far end.
  unanswered,

  /// An XRay tunnel whose server answers too little of what it is asked.
  starved,

  /// The automatic connection holds back from the active server.
  startGuard,

  /// Browsers reach the tunnel through another program's proxy, if at all.
  proxyInUse,

  /// The service holds a setting its next boot would not know.
  unsaved;

  /// What, while it holds, makes this one a consequence rather than a cause.
  Set<HomeWarning> get dependsOn => switch (this) {
    portal || offline || service || deadProxy || proxyInUse => const {},
    killSwitchFailed ||
    foreignTunnel ||
    startGuard ||
    unsaved => const {service},
    silence || unanswered || starved => const {portal, offline, foreignTunnel},
  };

  /// A changing network is briefly unvalidated every time, which is not news.
  Duration get visibleAfter => switch (this) {
    portal || offline => const Duration(seconds: 5),
    _ => Duration.zero,
  };

  /// Named in the line under the ring instead of a banner.
  bool get inRing => switch (this) {
    portal || offline || silence || unanswered || starved => true,
    service ||
    killSwitchFailed ||
    foreignTunnel ||
    deadProxy ||
    startGuard ||
    proxyInUse ||
    unsaved => false,
  };
}

/// Two sets: a warning waits out [HomeWarning.visibleAfter] from when it holds,
/// not from when it matters.
@immutable
final class HomeWarnings {
  const HomeWarnings({required this.held, required this.relevant});

  static const HomeWarnings none = HomeWarnings(held: {}, relevant: {});

  final Set<HomeWarning> held;
  final Set<HomeWarning> relevant;

  @override
  bool operator ==(Object other) =>
      other is HomeWarnings &&
      setEquals(other.held, held) &&
      setEquals(other.relevant, relevant);

  @override
  int get hashCode => Object.hash(
    Object.hashAllUnordered(held),
    Object.hashAllUnordered(relevant),
  );
}

/// The one warning to show: the first that holds, is due, has something to
/// explain, and does not follow from another that holds.
HomeWarning? visibleCause(
  HomeWarnings warnings, {
  required Set<HomeWarning> due,
}) {
  for (final warning in HomeWarning.values) {
    if (!warnings.held.contains(warning) ||
        !warnings.relevant.contains(warning) ||
        !due.contains(warning) ||
        warning.dependsOn.any(warnings.held.contains)) {
      continue;
    }
    return warning;
  }
  return null;
}

@Riverpod(keepAlive: true)
HomeWarnings homeWarnings(Ref ref) {
  final status = ref.watch(displayedConnectionStatusProvider);
  final network = ref.watch(networkReachabilityControllerProvider);
  final service = ref.watch(desktopServiceStatusProvider).value;
  final connected = status == ConnectionStatus.connected;
  final silent = connected && ref.watch(tunnelSilenceProvider);
  final unanswered = connected && ref.watch(unansweredSessionProvider);
  final starved = ref.watch(starvedSessionControllerProvider);
  final proxy = ref.watch(systemProxyProvider).value;
  final ownProxy = ref.watch(activeProxyProfileProvider);
  final attempting = switch (status) {
    ConnectionStatus.connecting || ConnectionStatus.failed => true,
    ConnectionStatus.connected => silent || unanswered || starved,
    ConnectionStatus.disconnected || ConnectionStatus.disconnecting => false,
  };

  final held = {
    if (network == NetworkReachability.portal) HomeWarning.portal,
    if (network == NetworkReachability.unvalidated) HomeWarning.offline,
    if (service != null && service != ServiceStatus.ready) HomeWarning.service,
    if (ref.watch(killSwitchStateControllerProvider)
        case KillSwitchState.failed || KillSwitchState.switchedOff)
      HomeWarning.killSwitchFailed,
    if (ref.watch(foreignTunnelsControllerProvider).isNotEmpty)
      HomeWarning.foreignTunnel,
    if (silent) HomeWarning.silence,
    if (unanswered) HomeWarning.unanswered,
    if (starved) HomeWarning.starved,
    if (ref.watch(automaticConnectionHeldBackProvider)) HomeWarning.startGuard,
    if (proxy is DeadSystemProxy) HomeWarning.deadProxy,
    if (proxy case final SystemProxyInUse inUse
        when !(ownProxy.enabled && inUse.isOnly(ownProxy.port)))
      HomeWarning.proxyInUse,
    if (ref.watch(unsavedSettingsControllerProvider)) HomeWarning.unsaved,
  };
  return HomeWarnings(
    held: held,
    relevant: {
      for (final warning in held)
        if (!_quiet(warning, attempting: attempting, status: status)) warning,
    },
  );
}

/// A network with no way out while nothing of ours is trying is an ordinary
/// state of a device, and so is another VPN or proxy beside an idle button.
bool _quiet(
  HomeWarning warning, {
  required bool attempting,
  required ConnectionStatus status,
}) => switch (warning) {
  HomeWarning.portal || HomeWarning.offline => !attempting,
  HomeWarning.foreignTunnel || HomeWarning.proxyInUse =>
    status == ConnectionStatus.disconnected ||
        status == ConnectionStatus.disconnecting,
  _ => false,
};

/// A listener rather than a watch: a rebuild would cancel the waiting timers.
@Riverpod(keepAlive: true)
class HomeCauseController extends _$HomeCauseController {
  final Map<HomeWarning, Timer> _waiting = {};
  final Set<HomeWarning> _waited = {};
  HomeWarnings _warnings = HomeWarnings.none;

  @override
  HomeWarning? build() {
    ref.onDispose(() {
      for (final timer in _waiting.values) {
        timer.cancel();
      }
      _waiting.clear();
    });
    ref.listen(homeWarningsProvider, (_, warnings) {
      _warnings = warnings;
      state = _settle();
    });
    _warnings = ref.read(homeWarningsProvider);
    return _settle();
  }

  HomeWarning? _settle() {
    final held = _warnings.held;
    _waited.retainAll(held);
    _waiting.removeWhere((warning, timer) {
      if (held.contains(warning)) return false;
      timer.cancel();
      return true;
    });
    for (final warning in held) {
      if (warning.visibleAfter == Duration.zero ||
          _waited.contains(warning) ||
          _waiting.containsKey(warning)) {
        continue;
      }
      _waiting[warning] = Timer(warning.visibleAfter, () {
        _waiting.remove(warning);
        _waited.add(warning);
        state = _settle();
      });
    }
    return visibleCause(
      _warnings,
      due: {
        ..._waited,
        for (final warning in held)
          if (warning.visibleAfter == Duration.zero) warning,
      },
    );
  }
}
