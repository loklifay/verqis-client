import 'dart:io';

import 'package:meta/meta.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/settings/preference_writes.dart';
import '../../data/traffic/service_availability.dart';
import '../../data/traffic/service_mark.dart';
import '../../data/traffic/tunnel_service_check.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../home/connection_providers.dart';
import '../settings/route_check_providers.dart';
import '../traffic/traffic_providers.dart';
import 'servers_providers.dart';

part 'service_mark_providers.g.dart';

const AppLogger _logger = AppLogger('services');

const String _serviceMarksKey = 'servers.serviceMarks';

/// Answers of the outside world, not settings: a reset leaves them.
const Set<String> serviceMarkPreferenceKeys = <String>{_serviceMarksKey};

/// The last answers of the services by server id, kept on this device.
@Riverpod(keepAlive: true)
class ServiceMarks extends _$ServiceMarks {
  @override
  Map<String, ServiceMark> build() => decodeServiceMarks(
    ref.watch(sharedPreferencesProvider).getString(_serviceMarksKey),
  );

  /// Marks of servers gone from the list go with this write.
  Future<void> record(String serverId, List<ServiceAnswer> answers) async {
    final servers = ref.read(serversControllerProvider).value?.servers;
    state = {
      for (final MapEntry(:key, :value) in state.entries)
        if (servers?.withId(key) != null) key: value,
      serverId: ServiceMark(at: DateTime.now(), answers: answers),
    };
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_serviceMarksKey, encodeServiceMarks(state));
  }
}

enum TunnelCheckRefusal {
  noSession,

  /// The session is a local port, and this application's traffic is not in it.
  proxyMode,

  /// The application list leaves this application outside the tunnel.
  appPastTunnel,

  /// The engine cannot say where a site goes, so an answer proves nothing.
  routeUnknown,

  sessionChanged,
}

@immutable
final class TunnelServiceCheck {
  const TunnelServiceCheck({this.running = false, this.refusal});

  final bool running;
  final TunnelCheckRefusal? refusal;
}

@Riverpod(keepAlive: true)
ServiceAsker serviceAsker(Ref ref) => askService;

/// Asks the services through the live tunnel, only when pressed. The answers
/// go to [ServiceMarks], under the server the session is on.
@Riverpod(keepAlive: true)
class TunnelServiceCheckController extends _$TunnelServiceCheckController {
  @override
  TunnelServiceCheck build() => const TunnelServiceCheck();

  Future<void> run() async {
    if (state.running) return;
    final server = ref.read(activeServerProvider);
    final refusal = _refusalFor(server);
    if (refusal != null || server == null) {
      state = TunnelServiceCheck(
        refusal: refusal ?? TunnelCheckRefusal.noSession,
      );
      return;
    }
    state = const TunnelServiceCheck(running: true);
    TunnelCheckRefusal? outcome = TunnelCheckRefusal.routeUnknown;
    try {
      outcome = await _check(server);
    } on AppFailure catch (failure) {
      _logger.failure('The session did not say where the sites go', failure);
    } finally {
      if (ref.mounted) state = TunnelServiceCheck(refusal: outcome);
    }
  }

  /// The session is watched throughout: one that left the server and came back
  /// may have answered from elsewhere.
  Future<TunnelCheckRefusal?> _check(Server server) async {
    var stayed = true;
    void look() => stayed = stayed && _isOn(server);
    final watched = [
      ref.container.listen(connectionStateControllerProvider, (_, _) => look()),
      ref.container.listen(runningSessionControllerProvider, (_, _) => look()),
      ref.container.listen(sessionMovingControllerProvider, (_, _) => look()),
    ];
    final List<ServiceAnswer>? answers;
    try {
      final explainer = ref.read(routeExplainerProvider);
      answers = await checkServicesThroughTunnel(
        directionsOf: (host) async {
          final explanation = await explainer.ask((name: host, address: null));
          return explanation == null
              ? null
              : {for (final verdict in explanation.verdicts) verdict.direction};
        },
        ask: ref.read(serviceAskerProvider),
      );
    } finally {
      for (final subscription in watched) {
        subscription.close();
      }
    }
    if (!ref.mounted || !stayed) return TunnelCheckRefusal.sessionChanged;
    if (answers == null) return TunnelCheckRefusal.routeUnknown;
    await ref.read(serviceMarksProvider.notifier).record(server.id, answers);
    return null;
  }

  bool _isOn(Server server) =>
      ref.read(connectionStateControllerProvider) ==
          ConnectionStatus.connected &&
      !ref.read(sessionMovingControllerProvider) &&
      ref
          .read(connectionStateControllerProvider.notifier)
          .isCarrying(server.id);

  TunnelCheckRefusal? _refusalFor(Server? server) {
    if (server == null || server.isLocalSession) {
      return TunnelCheckRefusal.noSession;
    }
    if (ref.read(sessionMovingControllerProvider)) {
      return TunnelCheckRefusal.sessionChanged;
    }
    if (!_isOn(server)) return TunnelCheckRefusal.noSession;
    if (ref.read(proxySessionControllerProvider).running) {
      return TunnelCheckRefusal.proxyMode;
    }
    final desktop = ref.read(onDesktopHostProvider);
    // Android keeps the application in its own tunnel whatever the list says.
    final inTunnel =
        !desktop ||
        ref
            .read(effectiveTrafficPolicyProvider)
            .sendsAppThroughTunnel(
              Platform.resolvedExecutable,
              onDesktop: true,
            );
    return inTunnel ? null : TunnelCheckRefusal.appPastTunnel;
  }
}
