import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/wallpaper_providers.dart';
import '../../domain/connection/connection_state.dart';
import 'connection_providers.dart';

/// Above the router, as the haptics are: the haze flares when a session comes
/// up or goes down, whoever raised or ended it.
class BackdropFlares extends ConsumerWidget {
  const BackdropFlares({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<ConnectionStatus>(connectionStateControllerProvider, (
      previous,
      next,
    ) {
      final rose = next == ConnectionStatus.connected;
      final fell =
          previous == ConnectionStatus.connected &&
          next == ConnectionStatus.disconnected;
      if (previous == next || !(rose || fell)) return;
      ref.read(backdropFlashControllerProvider.notifier).flash();
    });
    return child;
  }
}
