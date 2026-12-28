import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/glass_look.dart';
import '../../domain/settings/modal_look.dart';
import 'app_glass.dart';
import 'app_surface.dart';
import 'raised_ground.dart';

/// The row a modal may open under, told by the row itself when pressed: the
/// callers pass the context of a whole screen as often as that of a row.
abstract final class ModalAnchors {
  static WeakReference<BuildContext>? _row;
  static DateTime? _at;

  /// A menu can stay open a while before its item opens a modal.
  static const Duration _fresh = Duration(seconds: 10);

  static void note(BuildContext row) {
    _row = WeakReference(row);
    _at = DateTime.now();
  }

  /// Drops the row, so a modal opened from elsewhere does not take it.
  static void forget() {
    _row = null;
    _at = null;
  }

  /// Where the last pressed row stands in [overlay], when it was pressed a
  /// moment ago and is on the route in front. Consumed either way.
  static Rect? take(RenderBox overlay) {
    final row = _row?.target;
    final at = _at;
    forget();
    if (row == null || at == null || !row.mounted) return null;
    if (DateTime.now().difference(at) > _fresh) return null;
    if (!(ModalRoute.of(row)?.isCurrent ?? true)) return null;
    final box = row.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final rect = box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
    return (Offset.zero & overlay.size).contains(rect.center) ? rect : null;
  }
}

/// The row a dialog was asked from, for the row skin.
class ModalAnchorScope extends InheritedWidget {
  const ModalAnchorScope({required this.rect, required super.child, super.key});

  final Rect? rect;

  static Rect? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ModalAnchorScope>()?.rect;

  @override
  bool updateShouldNotify(ModalAnchorScope oldWidget) => rect != oldWidget.rect;
}

/// The only way a dialog opens, so every one wears the chosen skin. The
/// dialog draws its own scrim: the row skin leaves a hole in it.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlay = navigator.overlay?.context.findRenderObject();
  final look = context.modals;
  final anchor = look.skin == ModalSkin.row && overlay is RenderBox
      ? ModalAnchors.take(overlay)
      : null;
  if (look.skin != ModalSkin.row) ModalAnchors.forget();
  final motion = context.motion;
  final rises = switch (look.skin) {
    ModalSkin.dock => true,
    ModalSkin.row => anchor == null,
    ModalSkin.glass || ModalSkin.halo => false,
  };

  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: motion.sheet,
    pageBuilder: (context, animation, secondaryAnimation) => ModalAnchorScope(
      rect: anchor,
      child: Builder(builder: builder),
    ),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: motion.decelerate,
      );
      return FadeTransition(
        opacity: curved,
        child: rises
            ? SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.08),
                  end: Offset.zero,
                ).animate(curved),
                child: child,
              )
            : ScaleTransition(
                scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
                child: child,
              ),
      );
    },
  );
}

Color modalScrimOf(BuildContext context) {
  final scrim = context.colors.scrim;
  final share = switch (context.modals.scrim) {
    ModalScrim.light => 0.55,
    ModalScrim.normal => 1.0,
    ModalScrim.strong => 1.5,
  };
  return scrim.withValues(alpha: (scrim.a * share).clamp(0, 0.9));
}

/// What a modal's tone is drawn in: the fill and its text.
({Color wash, Color ink}) modalToneOf(
  BuildContext context, {
  required bool danger,
}) {
  final colors = context.colors;
  if (danger) return (wash: colors.danger, ink: colors.danger);
  return switch (context.modals.toneSource) {
    ModalToneSource.accent => (wash: colors.accent, ink: colors.accentText),
    ModalToneSource.meaning => (wash: colors.info, ink: colors.info),
  };
}

/// Dims the screen under a modal, blurred for glass, with the row a modal
/// opened from left lit.
class ModalBackdrop extends StatelessWidget {
  const ModalBackdrop({this.hole, this.blurred = false, super.key});

  final Rect? hole;
  final bool blurred;

  @override
  Widget build(BuildContext context) {
    final look = context.modals;
    final tint = CustomPaint(
      painter: _ScrimPainter(
        color: modalScrimOf(context),
        hole: hole,
        radius: context.radii.md,
      ),
      child: const SizedBox.expand(),
    );
    final sigma = glassSigmaOf(look.glassBlur);
    return IgnorePointer(
      child: blurred && context.blurs
          ? BackdropFilter(
              filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
              child: tint,
            )
          : tint,
    );
  }
}

class _ScrimPainter extends CustomPainter {
  const _ScrimPainter({
    required this.color,
    required this.hole,
    required this.radius,
  });

  final Color color;
  final Rect? hole;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final whole = Offset.zero & size;
    final cut = hole;
    if (cut == null) {
      canvas.drawRect(whole, paint);
      return;
    }
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(whole),
        Path()..addRRect(RRect.fromRectAndRadius(cut, Radius.circular(radius))),
      ),
      paint,
    );
  }

  @override
  bool shouldRepaint(_ScrimPainter oldDelegate) =>
      color != oldDelegate.color ||
      hole != oldDelegate.hole ||
      radius != oldDelegate.radius;
}

/// The body of a modal in the chosen skin: its tone at the top, the halo's
/// glow, glass see-through. What is set into it knows it stands on a raised
/// ground.
class ModalSurface extends StatelessWidget {
  const ModalSurface({
    required this.borderRadius,
    required this.danger,
    required this.child,
    this.blursBehind = false,
    this.base,
    super.key,
  });

  final BorderRadiusGeometry borderRadius;
  final bool danger;
  final Widget child;

  /// For a sheet, which has no scrim of its own to blur the screen.
  final bool blursBehind;

  /// The skin's own tone when null.
  final Color? base;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final look = context.modals;
    final tone = modalToneOf(context, danger: danger);
    final raised = colors.surfaceRaised;
    final glass = look.skin == ModalSkin.glass;
    final blurs = context.blurs;
    final fill =
        base ??
        (glass
            ? raised.withValues(
                alpha: !blurs
                    ? 0.96
                    : switch (look.glassSurface) {
                        GlassSurface.frosted => 0.84,
                        GlassSurface.clear => 0.64,
                      },
              )
            : raised);

    final Widget body;
    if (look.skin == ModalSkin.halo) {
      body = DecoratedBox(
        decoration: BoxDecoration(color: fill),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment.topCenter,
              radius: 1.1,
              colors: [
                colors.accent.withValues(
                  alpha: switch (look.haloGlow) {
                    HaloGlow.quiet => 0.14,
                    HaloGlow.bright => 0.28,
                  },
                ),
                colors.accent.withValues(alpha: 0),
              ],
            ),
          ),
          child: _Toned(tone: tone.wash, on: look.toneOnTop, child: child),
        ),
      );
    } else {
      body = DecoratedBox(
        decoration: BoxDecoration(color: fill),
        child: _Toned(tone: tone.wash, on: look.toneOnTop, child: child),
      );
    }

    // Any skin but glass under a glass theme is a pane of the theme's glass.
    if (!glass && context.glass != null) {
      return RaisedGround(
        child: AppSurface(
          color: Colors.transparent,
          borderRadius: borderRadius,
          floating: true,
          part: GlassPart.overlays,
          child: body,
        ),
      );
    }
    final sigma = glassSigmaOf(look.glassBlur);
    return RaisedGround(
      child: AppGlass(
        borderRadius: borderRadius,
        sigma: glass && blursBehind && blurs ? sigma : null,
        child: body,
      ),
    );
  }
}

class _Toned extends StatelessWidget {
  const _Toned({required this.tone, required this.on, required this.child});

  final Color tone;
  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) => on
      ? DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0, 0.5],
              colors: [tone.withValues(alpha: 0.18), tone.withValues(alpha: 0)],
            ),
          ),
          child: child,
        )
      : child;
}

/// The grip a bottom card wears. Decorative, the card closes by the scrim.
class ModalHandle extends StatelessWidget {
  const ModalHandle({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Center(
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: context.spacing.sm),
        child: Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: context.colors.textMuted.withValues(alpha: 0.5),
            borderRadius: context.radii.pillAll,
          ),
        ),
      ),
    ),
  );
}

/// The round badge the halo sets above its title.
class ModalBadge extends StatelessWidget {
  const ModalBadge({
    required this.icon,
    required this.ink,
    this.size = 56,
    super.key,
  });

  final IconData icon;
  final Color ink;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: Color.alphaBlend(
        ink.withValues(alpha: 0.16),
        context.colors.surfaceRaised,
      ),
    ),
    child: Icon(icon, color: ink, size: size * 0.42),
  );
}

/// The square tile the dock sets before its title.
class ModalIconTile extends StatelessWidget {
  const ModalIconTile({required this.icon, required this.ink, super.key});

  final IconData icon;
  final Color ink;

  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    height: 44,
    decoration: BoxDecoration(
      color: context.colors.inset,
      borderRadius: context.radii.mdAll,
    ),
    child: Icon(icon, color: ink),
  );
}
