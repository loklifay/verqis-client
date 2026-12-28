import 'package:material_ui/material_ui.dart';

import '../../app/desktop/window_title_bar.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/modal_look.dart';
import '../../domain/settings/privacy.dart';
import '../icons/app_icons.dart';
import 'app_modal.dart';
import 'app_screen.dart';
import 'breakpoints.dart';
import 'private_text.dart';

/// A bottom sheet below the desktop breakpoint, a right-hand panel above it.
/// With [scrolls] the body scrolls inside the inset and a flush row is not
/// clipped. Without it the body gets the full width, for a lazy list.
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
  PrivacyCategory? titlePrivacy,
  IconData? icon,
  bool scrolls = true,
}) {
  final motion = context.motion;
  final look = context.modals;
  // A sheet opens from wherever it is asked, not from the row skin's anchor.
  ModalAnchors.forget();

  // A sideways phone has no height for a bottom sheet.
  if (AppLayout.of(context) == AppLayout.compact) {
    return showModalBottomSheet<T>(
      context: context,
      // Above the shell's navigation bar, or a strip of it shows under the sheet.
      useRootNavigator: true,
      isScrollControlled: true,
      // Without it the route strips the top inset from an inner `SafeArea`.
      useSafeArea: true,
      barrierColor: modalScrimOf(context),
      backgroundColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(),
      // Nothing else lifts a bottom sheet off the keyboard.
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: _BottomCard(
          title: title,
          titlePrivacy: titlePrivacy,
          icon: icon,
          scrolls: scrolls,
          child: builder(context),
        ),
      ),
    );
  }

  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: modalScrimOf(context),
    transitionDuration: motion.sheet,
    pageBuilder: (context, animation, secondaryAnimation) {
      // Clears the caption only where the window buttons stand over it.
      final caption = WindowCaptionScope.maybeOf(context);
      final clearsCaption =
          caption != null &&
          !caption.buttonsAtStart(Directionality.of(context));
      final frame = SafeArea(
        child: _SheetFrame(
          title: title,
          titlePrivacy: titlePrivacy,
          icon: icon,
          scrolls: scrolls,
          handle: false,
          child: builder(context),
        ),
      );

      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Padding(
          padding: EdgeInsets.only(
            top: clearsCaption ? WindowTitleBar.height : 0,
          ),
          child: SizedBox(
            width: 380,
            height: double.infinity,
            child: Material(
              type: MaterialType.transparency,
              child: ModalSurface(
                borderRadius: clearsCaption
                    ? BorderRadiusDirectional.only(
                        topStart: Radius.circular(context.radii.lg),
                      )
                    : BorderRadius.zero,
                danger: false,
                blursBehind: true,
                base: look.skin == ModalSkin.row
                    ? context.colors.surface
                    : null,
                child: clearsCaption
                    ? WindowCaptionScope.removeFrom(
                        context: context,
                        child: frame,
                      )
                    : frame,
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: motion.decelerate,
      );
      final fromEnd = Directionality.of(context) == TextDirection.ltr
          ? 1.0
          : -1.0;
      return SlideTransition(
        position: Tween<Offset>(
          begin: Offset(fromEnd, 0),
          end: Offset.zero,
        ).animate(curved),
        child: FadeTransition(opacity: curved, child: child),
      );
    },
  );
}

class _BottomCard extends StatelessWidget {
  const _BottomCard({
    required this.title,
    required this.titlePrivacy,
    required this.icon,
    required this.scrolls,
    required this.child,
  });

  final String title;
  final PrivacyCategory? titlePrivacy;
  final IconData? icon;
  final bool scrolls;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final asItWas = context.modals.skin == ModalSkin.row;
    return ModalSurface(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(context.radii.xl),
      ),
      danger: false,
      blursBehind: true,
      base: asItWas ? context.colors.surface : null,
      child: SafeArea(
        top: false,
        child: _SheetFrame(
          title: title,
          titlePrivacy: titlePrivacy,
          icon: icon,
          scrolls: scrolls,
          handle: !asItWas,
          child: child,
        ),
      ),
    );
  }
}

class _SheetFrame extends StatelessWidget {
  const _SheetFrame({
    required this.title,
    required this.titlePrivacy,
    required this.icon,
    required this.scrolls,
    required this.handle,
    required this.child,
  });

  final String title;
  final PrivacyCategory? titlePrivacy;
  final IconData? icon;
  final bool scrolls;
  final bool handle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final glyph = context.modals.titleIcon ? icon : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (handle) const ModalHandle(),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            spacing.lg,
            handle ? 0 : spacing.lg,
            spacing.sm,
            0,
          ),
          child: Row(
            children: [
              if (glyph != null) ...[
                Icon(
                  glyph,
                  size: AppIconSize.md,
                  color: modalToneOf(context, danger: false).ink,
                ),
                SizedBox(width: spacing.md),
              ],
              Expanded(
                child: PrivateText(
                  title,
                  category: titlePrivacy,
                  style: context.typography.subtitle.copyWith(
                    color: context.colors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              AppIconButton(
                icon: AppIcons.close,
                onPressed: () => Navigator.of(context).pop(),
                tooltip: MaterialLocalizations.of(context)
                    .modalBarrierDismissLabel,
              ),
            ],
          ),
        ),
        Flexible(
          child: Padding(
            padding: EdgeInsets.fromLTRB(0, spacing.sm, 0, spacing.lg),
            child: scrolls
                ? SingleChildScrollView(
                    padding: EdgeInsets.symmetric(horizontal: spacing.lg),
                    child: child,
                  )
                : child,
          ),
        ),
      ],
    );
  }
}
