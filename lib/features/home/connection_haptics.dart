import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/platform/haptics.dart';
import '../../domain/connection/connection_state.dart';
import '../settings/settings_providers.dart';
import 'connection_providers.dart';

/// Above the router: a session also rises and ends from the tile, the widget,
/// a hotkey and other applications.
class ConnectionHaptics extends ConsumerWidget {
  const ConnectionHaptics({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final haptics = ref.read(hapticsControllerProvider.notifier);
    ref.listen<ConnectionStatus>(connectionStateControllerProvider, (
      previous,
      next,
    ) {
      if (previous == next) return;
      final haptic = switch (next) {
        ConnectionStatus.connected => AppHaptic.connected,
        ConnectionStatus.failed => AppHaptic.failed,
        _ => null,
      };
      if (haptic == null) return;
      haptics.play(haptic);
    });
    ref.listen<PauseEnd?>(pausedUntilControllerProvider, (previous, next) {
      if (previous != null || next == null) return;
      haptics.play(AppHaptic.paused);
    });
    return child;
  }
}
