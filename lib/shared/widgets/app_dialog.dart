import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/modal_look.dart';
import '../../features/settings/privacy_providers.dart';
import '../icons/app_icons.dart';
import 'app_answers.dart';
import 'app_modal.dart';
import 'breakpoints.dart';
import 'private_text.dart';

export 'app_answers.dart' show AppAnswer;

/// The only confirm dialog, so every irreversible action asks the same way.
Future<bool> showAppConfirm({
  required BuildContext context,
  required String title,
  required String confirmLabel,
  String? message,
  String? cancelLabel,
  PrivacyCategory? titlePrivacy,
  IconData? icon,
  String? subject,
  PrivacyCategory? subjectPrivacy,
  bool danger = false,
}) async =>
    await showAppDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: title,
        titlePrivacy: titlePrivacy,
        message: message,
        icon: icon ?? (danger ? AppIcons.warning : null),
        subject: subject,
        subjectPrivacy: subjectPrivacy,
        danger: danger,
        answers: [
          AppAnswer.dismiss(
            label:
                cancelLabel ??
                MaterialLocalizations.of(context).cancelButtonLabel,
            onPressed: () => Navigator.of(context).pop(false),
          ),
          AppAnswer(
            label: confirmLabel,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    ) ??
    false;

/// A dialog in the chosen modal skin, opened through `showAppDialog`, which
/// owns the scrim and the placing.
class AppDialog extends StatelessWidget {
  const AppDialog({
    required this.title,
    required this.answers,
    this.message,
    this.content,
    this.titlePrivacy,
    this.icon,
    this.subject,
    this.subjectPrivacy,
    this.danger = false,
    super.key,
  });

  final String title;
  final List<AppAnswer> answers;
  final String? message;
  final Widget? content;

  /// Set when the title carries a value the screen underneath already covers.
  final PrivacyCategory? titlePrivacy;

  final IconData? icon;

  /// What the dialog is about, such as the server's name, shown under the
  /// title where the skin has room for it.
  final String? subject;

  final PrivacyCategory? subjectPrivacy;

  /// Tints the dialog red whatever the tone setting says.
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final look = context.modals;
    final anchor = look.skin == ModalSkin.row
        ? ModalAnchorScope.of(context)
        : null;
    final skin = look.skin == ModalSkin.row && anchor == null
        ? ModalSkin.dock
        : look.skin;
    return _KeyboardFollow(
      child: _DialogBody(dialog: this, skin: skin),
      builder: (context, keyboard, body) =>
          _place(context, keyboard, skin, anchor, body),
    );
  }

  /// [keyboard] is the keyboard's height as the dialog follows it, smoothed
  /// and held still while the dialog leaves. [body] is built once, so a frame
  /// of that motion does not rebuild it.
  Widget _place(
    BuildContext context,
    double keyboard,
    ModalSkin skin,
    Rect? anchor,
    Widget body,
  ) {
    final look = context.modals;
    final spacing = context.spacing;
    final radii = context.radii;
    final compact = AppLayout.of(context) == AppLayout.compact;
    final padding = MediaQuery.paddingOf(context);
    final bottom = math.max(keyboard, padding.bottom);

    Widget card(BorderRadiusGeometry radius, EdgeInsetsGeometry inner) =>
        Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: title,
          child: ModalSurface(
            borderRadius: radius,
            danger: danger,
            child: Padding(padding: inner, child: body),
          ),
        );

    final Widget placed = switch (skin) {
      ModalSkin.dock when !compact => Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            spacing.lg,
            padding.top + spacing.lg,
            spacing.lg,
            bottom + spacing.lg,
          ),
          child: SizedBox(
            width: 400,
            child: card(
              radii.xlAll,
              EdgeInsets.fromLTRB(
                spacing.xl,
                spacing.sm,
                spacing.xl,
                spacing.xl,
              ),
            ),
          ),
        ),
      ),
      ModalSkin.dock => Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            look.dockFullWidth ? 0 : spacing.sm,
            padding.top + spacing.xxxl,
            look.dockFullWidth ? 0 : spacing.sm,
            look.dockToBottom ? keyboard : bottom + spacing.sm,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: look.dockFullWidth ? double.infinity : 560,
            ),
            child: card(
              look.dockToBottom
                  ? BorderRadius.vertical(top: Radius.circular(radii.xl))
                  : radii.xlAll,
              EdgeInsets.fromLTRB(
                spacing.lg,
                0,
                spacing.lg,
                spacing.lg +
                    (look.dockToBottom && keyboard == 0 ? padding.bottom : 0),
              ),
            ),
          ),
        ),
      ),
      ModalSkin.row => CustomSingleChildLayout(
        delegate: _UnderRow(
          row: anchor ?? Rect.zero,
          gap: spacing.sm,
          margin: spacing.lg,
          top: padding.top,
          bottom: bottom,
          sideBottom: padding.bottom,
        ),
        child: card(radii.lgAll, EdgeInsets.all(spacing.lg)),
      ),
      ModalSkin.glass || ModalSkin.halo => Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            spacing.lg,
            padding.top + spacing.lg,
            spacing.lg,
            bottom + spacing.lg,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: card(radii.xlAll, EdgeInsets.all(spacing.xl)),
          ),
        ),
      ),
    };

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ModalBackdrop(
            hole: skin == ModalSkin.row && look.rowLift ? anchor : null,
            blurred: skin == ModalSkin.glass,
          ),
          placed,
        ],
      ),
    );
  }
}

/// The keyboard's height, eased between the steps a device reports and held
/// while the route leaves, so the dialog does not flicker as the keyboard drops.
class _KeyboardFollow extends StatefulWidget {
  const _KeyboardFollow({required this.builder, required this.child});

  final Widget Function(BuildContext context, double keyboard, Widget child)
  builder;
  final Widget child;

  @override
  State<_KeyboardFollow> createState() => _KeyboardFollowState();
}

class _KeyboardFollowState extends State<_KeyboardFollow> {
  Animation<double>? _route;
  double? _held;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context)?.animation;
    if (route == _route) return;
    _route?.removeStatusListener(_onStatus);
    _route = route;
    route?.addStatusListener(_onStatus);
  }

  void _onStatus(AnimationStatus status) {
    if (status != AnimationStatus.reverse || _held != null || !mounted) return;
    setState(() => _held = MediaQuery.viewInsetsOf(context).bottom);
  }

  @override
  void dispose() {
    _route?.removeStatusListener(_onStatus);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = context.motion;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(
        end: _held ?? MediaQuery.viewInsetsOf(context).bottom,
      ),
      duration: motion.sheet,
      curve: motion.decelerate,
      child: widget.child,
      builder: (context, keyboard, child) =>
          widget.builder(context, keyboard, child ?? widget.child),
    );
  }
}

class _DialogBody extends StatelessWidget {
  const _DialogBody({required this.dialog, required this.skin});

  final AppDialog dialog;
  final ModalSkin skin;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final look = context.modals;
    final tone = modalToneOf(context, danger: dialog.danger);
    final glyph = look.titleIcon ? dialog.icon : null;
    final centred = skin == ModalSkin.halo;
    final body = dialog.message;
    final extra = dialog.content;
    final subject = dialog.subject;

    final titleStyle =
        (skin == ModalSkin.glass || skin == ModalSkin.halo
                ? typography.title
                : typography.subtitle)
            .copyWith(color: colors.textPrimary);
    final title = switch (dialog.titlePrivacy) {
      final PrivacyCategory category => PrivateText(
        dialog.title,
        category: category,
        style: titleStyle,
        textAlign: centred ? TextAlign.center : null,
      ),
      null => Text(
        dialog.title,
        style: titleStyle,
        textAlign: centred ? TextAlign.center : null,
      ),
    };

    final Widget header = switch (skin) {
      ModalSkin.halo => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (glyph != null) ...[
            Center(
              child: ModalBadge(
                icon: glyph,
                ink: look.haloBadge == HaloBadge.accent
                    ? colors.accentText
                    : tone.ink,
              ),
            ),
            SizedBox(height: spacing.md),
          ],
          title,
        ],
      ),
      ModalSkin.dock => Padding(
        padding: EdgeInsets.only(top: spacing.lg),
        child: Row(
          children: [
            if (glyph != null) ...[
              ModalIconTile(icon: glyph, ink: tone.ink),
              SizedBox(width: spacing.md),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title,
                  if (subject != null && look.dockSubject)
                    PrivateText(
                      subject,
                      category: dialog.subjectPrivacy,
                      style: typography.label.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      ModalSkin.glass || ModalSkin.row => Row(
        children: [
          if (glyph != null) ...[
            Icon(
              glyph,
              color: tone.ink,
              size: skin == ModalSkin.glass ? AppIconSize.lg : AppIconSize.md,
            ),
            SizedBox(width: spacing.md),
          ],
          Expanded(child: title),
        ],
      ),
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        if (body != null) ...[
          SizedBox(height: skin == ModalSkin.row ? spacing.xs : spacing.md),
          Text(
            body,
            textAlign: centred ? TextAlign.center : null,
            style: (skin == ModalSkin.row ? typography.label : typography.body)
                .copyWith(color: colors.textSecondary),
          ),
        ],
        if (extra != null) ...[SizedBox(height: spacing.lg), extra],
        SizedBox(height: skin == ModalSkin.row ? spacing.lg : spacing.xl),
        ModalAnswers(
          answers: dialog.answers,
          danger: dialog.danger,
          icon: dialog.icon,
        ),
      ],
    );
  }
}

/// Under the row where the dialog fits, over it where it fits only there, on
/// the roomier side where it fits neither. Always clear of the keyboard, which
/// [bottom] counts, even if that covers the row.
class _UnderRow extends SingleChildLayoutDelegate {
  const _UnderRow({
    required this.row,
    required this.gap,
    required this.margin,
    required this.top,
    required this.bottom,
    required this.sideBottom,
  });

  final Rect row;
  final double gap;
  final double margin;
  final double top;
  final double bottom;

  /// The bottom inset the side is chosen by: without the keyboard, so the
  /// dialog does not leap across the row as the keyboard rises.
  final double sideBottom;

  static const double _minWidth = 300;
  static const double _maxWidth = 480;

  double _roomBelow(Size size) =>
      size.height - sideBottom - margin - row.bottom - gap;

  double _roomAbove() => row.top - gap - top - margin;

  double _roomAll(Size size) => size.height - bottom - top - 2 * margin;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final size = constraints.biggest;
    final width = math
        .min(
          row.width.clamp(_minWidth, _maxWidth),
          math.max(size.width - 2 * margin, 0.0),
        )
        .toDouble();
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: math.max(_roomAll(size), 0),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final x = row.left
        .clamp(margin, math.max(margin, size.width - margin - childSize.width))
        .toDouble();
    final below = _roomBelow(size);
    final above = _roomAbove();
    final under = row.bottom + gap;
    final over = row.top - gap - childSize.height;
    final y = childSize.height <= below
        ? under
        : childSize.height <= above
        ? over
        : below >= above
        ? under
        : over;
    final lowest = size.height - bottom - margin - childSize.height;
    final highest = top + margin;
    return Offset(x, y.clamp(highest, math.max(highest, lowest)).toDouble());
  }

  @override
  bool shouldRelayout(_UnderRow oldDelegate) =>
      row != oldDelegate.row ||
      gap != oldDelegate.gap ||
      margin != oldDelegate.margin ||
      top != oldDelegate.top ||
      bottom != oldDelegate.bottom ||
      sideBottom != oldDelegate.sideBottom;
}
