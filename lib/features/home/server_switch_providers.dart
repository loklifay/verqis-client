import 'dart:async';

import 'package:meta/meta.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/connection_variant.dart';
import '../../data/tunnel/probe_result.dart';
import '../../data/tunnel/probe_target.dart';
import '../servers/liveness_providers.dart';
import '../servers/servers_providers.dart';
import 'connection_fallback_providers.dart';
import 'connection_providers.dart';

part 'server_switch_providers.g.dart';

const AppLogger _logger = AppLogger('connection');

/// A switch taken while up that [silent] did not answer, so the session went
/// back to [back].
@immutable
final class SwitchRolledBack {
  const SwitchRolledBack({required this.silent, required this.back});

  final String silent;
  final String back;
}

/// How long a server switched to has to answer: the handshake threshold.
@Riverpod(keepAlive: true)
Duration serverSwitchWindow(Ref ref) =>
    ref.watch(handshakeThresholdControllerProvider).value;

/// Watches the server a live switch moved to: silence within the handshake
/// threshold returns the session to the previous one. Counters run on across
/// the switch, so they are read against their value at the switch.
@Riverpod(keepAlive: true)
class ServerSwitchWatch extends _$ServerSwitchWatch {
  Timer? _timer;

  /// The server a rollback goes back to. Its own switch is not watched.
  String? _returningTo;

  @override
  SwitchRolledBack? build() {
    ref.onDispose(() => _timer?.cancel());
    return null;
  }

  /// Whether the switch onto [serverId] is the rollback itself.
  bool takeReturn(String? serverId) {
    final returning = serverId != null && serverId == _returningTo;
    if (returning) _returningTo = null;
    return returning;
  }

  void watch({
    required String from,
    required String to,
    required TunnelStatistics before,
  }) {
    forget();
    _decides(open: true);
    final at = DateTime.now();
    _timer = Timer(
      ref.read(serverSwitchWindowProvider),
      () => unawaited(_judge(from: from, to: to, before: before, at: at)),
    );
  }

  void forget() {
    _timer?.cancel();
    _timer = null;
    _decides(open: false);
  }

  void _decides({required bool open}) => ref
      .read(countedDecisionsProvider.notifier)
      .report(CountedDecision.serverSwitch, open: open);

  Future<void> _judge({
    required String from,
    required String to,
    required TunnelStatistics before,
    required DateTime at,
  }) async {
    final now = ref.read(tunnelStatisticsControllerProvider);
    forget();
    if (!_carries(to)) return;
    if (!_switchAsked(before, now) || _switchAnswered(before, now, at)) return;
    if (_since(before.selectorReceivedBytes, now.selectorReceivedBytes) > 0) {
      if (!await ownServerSilent(ref)) return;
      if (!ref.mounted || _timer != null || !_carries(to)) return;
    }

    _logger.info('The server switched to answered nothing; going back');
    _returningTo = from;
    final result = await ref
        .read(serversControllerProvider.notifier)
        .activate(from);
    if (!ref.mounted) return;
    if (result case Failure(:final failure)) {
      _returningTo = null;
      _logger.failure('The server switched from was not taken back', failure);
      return;
    }
    state = SwitchRolledBack(silent: to, back: from);
  }

  bool _carries(String serverId) =>
      ref.read(connectionStateControllerProvider) ==
          ConnectionStatus.connected &&
      ref.read(connectionStateControllerProvider.notifier).carries(serverId);
}

/// A reading below the one before is a counter that began again.
int _since(int before, int now) => now < before ? now : now - before;

/// Whether anything went to the new server since the switch.
bool _switchAsked(TunnelStatistics before, TunnelStatistics now) =>
    _since(before.ownSentBytes, now.ownSentBytes) > 0;

/// Whether the new server answered since [at]: bytes back, or a handshake.
bool _switchAnswered(
  TunnelStatistics before,
  TunnelStatistics now,
  DateTime at,
) =>
    _since(before.ownReceivedBytes, now.ownReceivedBytes) > 0 ||
    (now.lastHandshake?.isAfter(at) ?? false);

/// The longest a switch waits for the probe, a slow storage entrance included.
/// A probe cut short says nothing, so the switch goes on.
const Duration _switchProbeLimit = Duration(seconds: 12);

/// A live switch whose server [silent] did not answer the probe before it, so
/// the session stayed on [stayed].
@immutable
final class SwitchHeldBack {
  const SwitchHeldBack({required this.silent, required this.stayed});

  final String silent;
  final String stayed;
}

/// Asks an XRay server past the tunnel before a live switch onto it. Other
/// protocols cannot be asked around a running tunnel and pass unasked, as does
/// a server the person chose to switch to anyway.
@Riverpod(keepAlive: true)
class ServerSwitchProbe extends _$ServerSwitchProbe {
  String? _anyway;

  Completer<void>? _asking;

  @override
  SwitchHeldBack? build() => null;

  /// The next switch onto [serverId] is not asked.
  void switchAnyway(String serverId) => _anyway = serverId;

  /// The server asked about is no longer the one chosen.
  void drop() {
    if (_asking case final asking? when !asking.isCompleted) asking.complete();
  }

  /// False only once the way into [target] a switch takes stayed silent. The
  /// other ways are not asked: a slow one would outlast [_switchProbeLimit].
  Future<bool> answers(String target) async {
    if (_anyway == target) {
      _anyway = null;
      return true;
    }
    final server = ref.read(serverByIdProvider(target));
    final way = server == null ? null : chosenWayOf(server);
    final asked = server == null || way == null
        ? null
        : probeTargetFor(server, way);
    if (asked is! XrayTarget) return true;
    drop();
    final asking = _asking = Completer<void>();
    try {
      final answers = await ref
          .read(xrayProbeRunnerProvider)(
            asked.documents,
            aroundTunnel: true,
            until: asking.future,
          )
          .timeout(_switchProbeLimit);
      return bestProbeResult(answers) is! ProbeSilence;
    } on TimeoutException {
      _logger.info('The server switched to took too long to be asked');
      return true;
    } finally {
      if (!asking.isCompleted) asking.complete();
    }
  }

  /// Takes the choice back to [stayed], which the session still carries.
  Future<void> holdBack({
    required String silent,
    required String stayed,
  }) async {
    _logger.info('The server switched to did not answer; staying');
    final back = await ref
        .read(serversControllerProvider.notifier)
        .activate(stayed);
    if (!ref.mounted) return;
    if (back case Failure(:final failure)) {
      _logger.failure('The server switched from was not chosen again', failure);
      return;
    }
    state = SwitchHeldBack(silent: silent, stayed: stayed);
  }
}
