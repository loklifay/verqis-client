import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../domain/connection/connection_state.dart';
import 'connection_providers.dart';

part 'next_attempt_providers.g.dart';

/// When a tunnel that is down is raised again by itself, and how long the
/// whole wait was.
final class NextAttempt {
  NextAttempt(Duration left, {required this.wait}) : _end = PauseEnd(left);

  final PauseEnd _end;
  final Duration wait;

  Duration get left => _end.left;

  /// [left] as a countdown shows it: the last second reads 1, not 0.
  Duration get secondsLeft =>
      Duration(seconds: (left.inMilliseconds / 1000).ceil());

  /// What is left of the wait, 1 to 0.
  double get share => wait <= Duration.zero
      ? 0
      : (left.inMilliseconds / wait.inMilliseconds).clamp(0, 1);

  static bool moved(NextAttempt? previous, NextAttempt? next) =>
      PauseEnd.moved(previous?._end, next?._end);

  static NextAttempt? sooner(NextAttempt? one, NextAttempt? other) =>
      one == null || (other != null && other.left < one.left) ? other : one;
}

/// The try the desktop service owes a session that broke, or a start that
/// failed on the network it had waited for. Kept through a failure.
@Riverpod(keepAlive: true)
class ServiceAttemptController extends _$ServiceAttemptController {
  @override
  NextAttempt? build() => null;

  void report(Duration? left, {Duration? wait}) => state = left == null
      ? null
      : NextAttempt(left, wait: wait == null || wait < left ? left : wait);

  @override
  bool updateShouldNotify(NextAttempt? previous, NextAttempt? next) =>
      NextAttempt.moved(previous, next);
}

/// The next step of this window's own walk over the ways in.
@Riverpod(keepAlive: true)
class WalkAttemptController extends _$WalkAttemptController {
  @override
  NextAttempt? build() => null;

  void report(Duration? wait) =>
      state = wait == null ? null : NextAttempt(wait, wait: wait);
}

/// The sooner of the two, null while a tunnel is up or on its way and in a
/// pause. A start the service waits with is not on its way.
@riverpod
NextAttempt? nextAttempt(Ref ref) {
  final status = ref.watch(connectionStateControllerProvider);
  final waits =
      status == ConnectionStatus.connecting &&
      ref.watch(connectingStageControllerProvider) ==
          ConnectingStage.waitingForNetwork;
  if (!status.isDown && !waits) return null;
  if (ref.watch(pausedUntilControllerProvider) != null) return null;
  return NextAttempt.sooner(
    ref.watch(serviceAttemptControllerProvider),
    ref.watch(walkAttemptControllerProvider),
  );
}

/// Ticks only for the leaf that draws it, as [PauseCountdownController] does.
@riverpod
class NextAttemptCountdown extends _$NextAttemptCountdown {
  @override
  Duration build() {
    final next = ref.watch(nextAttemptProvider);
    if (next == null) return Duration.zero;
    tickWhileShown(ref, onTick: () => state = next.secondsLeft);
    return next.secondsLeft;
  }
}

/// Whether a stop is what opens the network: the soft kill switch closed it
/// after a session that broke, and nothing is up or coming.
@riverpod
bool networkOpensByStop(Ref ref) =>
    ref.watch(networkHeldControllerProvider) &&
    ref.watch(
      connectionStateControllerProvider.select((status) => status.isDown),
    ) &&
    ref.watch(pausedUntilControllerProvider) == null;
