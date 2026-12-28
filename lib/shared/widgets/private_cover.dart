import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../features/settings/privacy_providers.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';

/// For what dots cannot stand in for, such as a QR code. Held down, the child
/// shows only while held. A double tap reveals it, interactive, until a second
/// double tap or the screen is left.
class PrivateCover extends ConsumerStatefulWidget {
  const PrivateCover({
    required this.category,
    required this.child,
    this.onTap,
    super.key,
  });

  final PrivacyCategory category;
  final Widget child;

  /// The cover takes every touch, so an interactive child needs a way back.
  final VoidCallback? onTap;

  /// The covered child stays built, so this is how it learns it is unseen.
  static bool showsChildOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Shown>()?.shown ?? true;

  @override
  ConsumerState<PrivateCover> createState() => _PrivateCoverState();
}

class _PrivateCoverState extends ConsumerState<PrivateCover> {
  bool _held = false;

  /// Kept apart from [_held]: a peek lasts the press, this lasts the screen.
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    final covers = ref.watch(privacyHidesProvider(widget.category));

    // Revealed by a double tap until a second one re-covers it.
    if (covers && _revealed) {
      return GestureDetector(
        onDoubleTap: () => setState(() => _revealed = false),
        child: _Shown(shown: true, child: widget.child),
      );
    }

    final hidden = covers && !_held;
    final colors = context.colors;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onDoubleTap: covers ? () => setState(() => _revealed = true) : null,
      // Nothing is covered, so a hold would be a nameless press to a reader.
      onLongPressStart: covers ? (_) => setState(() => _held = true) : null,
      onLongPressEnd: covers ? (_) => setState(() => _held = false) : null,
      onLongPressCancel: covers ? () => setState(() => _held = false) : null,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Kept in the tree so the cover is exactly its size.
          Opacity(
            opacity: hidden ? 0 : 1,
            child: _Shown(shown: !hidden, child: widget.child),
          ),
          if (hidden)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceRaised,
                  borderRadius: context.radii.mdAll,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      AppIcons.privacy,
                      size: AppIconSize.lg,
                      color: colors.textMuted,
                    ),
                    SizedBox(height: context.spacing.sm),
                    Text(
                      AppLocalizations.of(context).privacyHoldToShow,
                      style: context.typography.label.copyWith(
                        color: colors.textMuted,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Shown extends InheritedWidget {
  const _Shown({required this.shown, required super.child});

  final bool shown;

  @override
  bool updateShouldNotify(_Shown oldWidget) => shown != oldWidget.shown;
}
