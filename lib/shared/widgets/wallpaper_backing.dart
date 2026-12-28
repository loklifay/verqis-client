import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../app/theme/wallpaper_contrast.dart';
import '../../app/theme/wallpaper_providers.dart';

/// A plate of the theme's background under [child] while a picture is the
/// wallpaper, as opaque as [text] needs to read over any picture. Without a
/// picture, or when the fade alone is enough, [child] stands as it is.
class WallpaperBacking extends ConsumerWidget {
  const WallpaperBacking({required this.text, required this.child, super.key});

  /// The colour [child] is written in.
  final Color text;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(shownWallpaperProvider) == null) return child;

    final background = context.colors.background;
    final opacity = wallpaperBackingOpacity(
      background: background,
      text: text,
      fadePercent: ref.watch(wallpaperFadeControllerProvider),
    );
    if (opacity == 0) return child;

    final spacing = context.spacing;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background.withValues(alpha: opacity),
        borderRadius: context.radii.mdAll,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: spacing.md,
          vertical: spacing.xs,
        ),
        child: child,
      ),
    );
  }
}
