import 'package:intl/intl.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../features/settings/privacy_providers.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'app_card.dart';
import 'app_fill_bar.dart';
import 'app_glyph_button.dart';
import 'app_pressable.dart';
import 'app_reveal.dart';
import 'app_even_row.dart';
import 'app_selection.dart';
import 'message_kind.dart';
import 'private_text.dart';
import 'text_measure.dart';

enum AppStatusTone { neutral, good, warning, danger }

extension AppStatusToneColor on AppStatusTone {
  Color color(AppColors colors) => switch (this) {
    AppStatusTone.neutral => colors.textSecondary,
    AppStatusTone.good => colors.success,
    AppStatusTone.warning => colors.warning,
    AppStatusTone.danger => colors.danger,
  };
}

extension AppMessageKindTone on AppMessageKind {
  AppStatusTone get tone => switch (this) {
    AppMessageKind.success => AppStatusTone.good,
    AppMessageKind.warning || AppMessageKind.important => AppStatusTone.warning,
    AppMessageKind.error => AppStatusTone.danger,
    AppMessageKind.info || AppMessageKind.tip => AppStatusTone.neutral,
  };
}

/// The top of a section with a live state: its name, how it stands, the switch
/// that runs it, and below, what is in force drawn as [AppStageWell]s, each
/// leading to its own setting. A null [child] folds the bottom away.
class AppStage extends StatelessWidget {
  const AppStage({
    required this.title,
    this.status,
    this.tone = AppStatusTone.neutral,
    this.onStatusTap,
    this.statusTapHint,
    this.value,
    this.onChanged,
    this.trailing,
    this.child,
    super.key,
  }) : assert(
         value == null || trailing == null,
         'The switch is the trailing widget',
       );

  final String title;
  final String? status;

  /// The colour of the dot before [status].
  final AppStatusTone tone;

  /// Makes [status] lead to what sets it, apart from the header's switch.
  final VoidCallback? onStatusTap;
  final String? statusTapHint;

  /// The main switch, turned by the whole header.
  final bool? value;
  final ValueChanged<bool>? onChanged;

  /// In place of the switch.
  final Widget? trailing;

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final radii = context.radii;
    final on = value;
    final callback = onChanged;
    final body = child;

    final header = Padding(
      padding: EdgeInsets.all(spacing.lg),
      child: Row(
        children: [
          Expanded(
            child: _StageHeadline(
              title: title,
              status: status,
              tone: tone,
              onStatusTap: onStatusTap,
              statusTapHint: statusTapHint,
            ),
          ),
          if (on != null) ...[
            SizedBox(width: spacing.md),
            AppSwitch(value: on, onChanged: callback, label: null),
          ] else if (trailing case final widget?) ...[
            SizedBox(width: spacing.md),
            widget,
          ],
        ],
      ),
    );

    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (on == null)
            header
          else
            Semantics(
              toggled: on,
              enabled: callback != null,
              child: AppPressable(
                borderRadius: radii.lgAll,
                onTap: callback == null ? null : () => callback(!on),
                child: header,
              ),
            ),
          AppReveal(
            child: body == null
                ? null
                : Padding(
                    padding: EdgeInsets.fromLTRB(
                      spacing.lg,
                      0,
                      spacing.lg,
                      spacing.lg,
                    ),
                    child: SizedBox(width: double.infinity, child: body),
                  ),
          ),
        ],
      ),
    );
  }
}

class _StageHeadline extends StatelessWidget {
  const _StageHeadline({
    required this.title,
    required this.status,
    required this.tone,
    required this.onStatusTap,
    required this.statusTapHint,
  });

  final String title;
  final String? status;
  final AppStatusTone tone;
  final VoidCallback? onStatusTap;
  final String? statusTapHint;

  @override
  Widget build(BuildContext context) {
    final line = status;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: context.typography.subtitle.copyWith(
            color: context.colors.textPrimary,
          ),
        ),
        if (line != null) ...[
          SizedBox(height: context.spacing.xs),
          AppStatusLine(
            text: line,
            tone: tone,
            onTap: onStatusTap,
            tapHint: statusTapHint,
          ),
        ],
      ],
    );
  }
}

/// How something stands: a dot in its tone before the words, held at the first
/// line when they wrap. With [onTap] it leads somewhere, with [details] a tap
/// unfolds them in place. The dot column is as wide as an `AppHint`'s icon.
class AppStatusLine extends StatelessWidget {
  const AppStatusLine({
    required this.text,
    this.tone = AppStatusTone.neutral,
    this.onTap,
    this.tapHint,
    this.details,
    super.key,
  }) : assert(onTap == null || details == null, 'A tap unfolds the details');

  final String text;
  final AppStatusTone tone;
  final VoidCallback? onTap;

  /// What a tap does, for a screen reader: the chevron says it to the eye.
  final String? tapHint;

  /// Why it stands so, folded until asked for.
  final String? details;

  static const double _dot = 8;

  @override
  Widget build(BuildContext context) {
    if (details case final String paragraph) {
      return _UnfoldingStatusLine(text: text, tone: tone, details: paragraph);
    }
    final tap = onTap;
    final line = _StatusRow(
      text: text,
      tone: tone,
      end: tap == null ? null : AppIcons.forwardOf(Directionality.of(context)),
    );
    if (tap == null) return line;
    return Semantics(
      button: true,
      hint: tapHint,
      child: _PressableRow(onTap: tap, child: line),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.text, required this.tone, required this.end});

  final String text;
  final AppStatusTone tone;
  final IconData? end;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final style = _statusStyle(context);
    final glyph = end;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: AppIconSize.sm,
          height: lineHeightOf(context, style),
          child: Center(
            child: ExcludeSemantics(
              child: Container(
                width: AppStatusLine._dot,
                height: AppStatusLine._dot,
                decoration: BoxDecoration(
                  color: tone.color(colors),
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ),
        SizedBox(width: spacing.sm),
        Expanded(child: Text(text, style: style)),
        if (glyph != null) ...[
          SizedBox(width: spacing.sm),
          Icon(glyph, size: AppIconSize.sm, color: colors.textMuted),
        ],
      ],
    );
  }
}

TextStyle _statusStyle(BuildContext context) =>
    context.typography.label.copyWith(color: context.colors.textSecondary);

class _PressableRow extends StatelessWidget {
  const _PressableRow({required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => AppPressable(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        heightFactor: 1,
        child: child,
      ),
    ),
  );
}

class _UnfoldingStatusLine extends StatefulWidget {
  const _UnfoldingStatusLine({
    required this.text,
    required this.tone,
    required this.details,
  });

  final String text;
  final AppStatusTone tone;
  final String details;

  @override
  State<_UnfoldingStatusLine> createState() => _UnfoldingStatusLineState();
}

class _UnfoldingStatusLineState extends State<_UnfoldingStatusLine> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          child: _PressableRow(
            onTap: () => setState(() => _open = !_open),
            child: _StatusRow(
              text: widget.text,
              tone: widget.tone,
              end: _open ? AppIcons.collapse : AppIcons.expand,
            ),
          ),
        ),
        AppReveal(
          child: _open
              ? Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: AppIconSize.sm + spacing.sm,
                    bottom: spacing.sm,
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: Text(widget.details, style: _statusStyle(context)),
                  ),
                )
              : null,
        ),
      ],
    );
  }
}

/// What a tap on a well does when it leads nowhere: the glyph stands where
/// the chevron would, and [hint] tells a screen reader.
typedef AppWellAction = ({IconData glyph, String hint});

/// What is in force, drawn on the stage: a title with a detail and an icon in
/// their tone, or a picture of its own. With [onTap] it leads to its setting.
/// Several sit side by side in an `AppEvenRow`.
class AppStageWell extends StatelessWidget {
  const AppStageWell({
    this.icon,
    this.leading,
    required String this.title,
    this.detail,
    this.tone = AppStatusTone.neutral,
    this.monospace = false,
    this.fill,
    this.titlePrivacy,
    this.detailPrivacy,
    this.onTap,
    this.leads = true,
    this.action,
    this.sealed = false,
    super.key,
  }) : assert(fill == null || (fill >= 0 && fill <= 1), 'A share, 0 to 1'),
       assert(action == null || onTap != null, 'The action is the tap'),
       assert(icon == null || leading == null, 'One mark'),
       picture = null,
       inset = true;

  /// A picture of what is in force rather than an icon and a title.
  const AppStageWell.picture({
    required Widget this.picture,
    this.onTap,
    this.leads = true,
    this.inset = true,
    super.key,
  }) : icon = null,
       leading = null,
       title = null,
       detail = null,
       tone = AppStatusTone.neutral,
       monospace = false,
       fill = null,
       titlePrivacy = null,
       detailPrivacy = null,
       action = null,
       sealed = false;

  final IconData? icon;

  /// Takes the place of [icon] when the mark is a picture, drawn in the well's
  /// tone through its [IconTheme].
  final Widget? leading;

  final String? title;
  final String? detail;
  final AppStatusTone tone;

  /// For a [title] that is an address.
  final bool monospace;

  /// How full what the well counts is, 0 to 1: a thin bar under the words.
  final double? fill;

  /// Null means the text says nothing worth covering.
  final PrivacyCategory? titlePrivacy;
  final PrivacyCategory? detailPrivacy;

  final Widget? picture;
  final VoidCallback? onTap;

  /// A muted chevron at the end says that [onTap] leads somewhere. A chain has
  /// its own arrows between the wells.
  final bool leads;

  /// In place of the chevron, for a tap that acts rather than leads.
  final AppWellAction? action;

  /// A secret: the [title] stands as dots whatever the streamer mode says, and
  /// an eye beside it shows it until the screen is left. A well with [onTap]
  /// gets the same eye while the streamer mode covers its [titlePrivacy].
  final bool sealed;

  /// False where the picture is made of pressable rows of its own, which
  /// carry their own insets.
  final bool inset;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final radius = context.radii.mdAll;

    final content = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
      child: Padding(
        padding: switch ((picture, inset)) {
          (null, _) => EdgeInsets.symmetric(
            horizontal: spacing.md,
            vertical: spacing.sm,
          ),
          (_, true) => EdgeInsets.all(spacing.md),
          (_, false) => EdgeInsets.zero,
        },
        child: _Leading(
          glyph: switch (action) {
            (:final glyph, hint: _) => glyph,
            null when onTap != null && leads => AppIcons.forwardOf(
              Directionality.of(context),
            ),
            null => null,
          },
          child: switch ((picture, title)) {
            (final Widget drawn?, _) => drawn,
            (null, final String text?)
                when sealed || (onTap != null && titlePrivacy != null) =>
              _Sealed(
                always: sealed,
                category: titlePrivacy,
                builder: (shown) => _WellLabel(
                  icon: icon,
                  leading: leading,
                  title: text,
                  detail: detail,
                  tone: tone,
                  monospace: monospace,
                  fill: fill,
                  titlePrivacy: titlePrivacy,
                  detailPrivacy: detailPrivacy,
                  revealable: onTap == null,
                  titleShown: shown,
                ),
              ),
            (null, final String text?) => _WellLabel(
              icon: icon,
              leading: leading,
              title: text,
              detail: detail,
              tone: tone,
              monospace: monospace,
              fill: fill,
              titlePrivacy: titlePrivacy,
              detailPrivacy: detailPrivacy,
              revealable: onTap == null,
            ),
            (null, null) => const SizedBox.shrink(),
          },
        ),
      ),
    );
    final tap = onTap;

    return Semantics(
      button: tap != null,
      hint: action?.hint,
      child: Material(
        color: colors.surfaceSunken,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: tap == null
            ? content
            : AppPressable(borderRadius: radius, onTap: tap, child: content),
      ),
    );
  }
}

/// [child] and, with [glyph], the chevron or the action at the end of the well.
class _Leading extends StatelessWidget {
  const _Leading({required this.glyph, required this.child});

  final IconData? glyph;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final end = glyph;
    if (end == null) return child;
    return Row(
      children: [
        Expanded(child: child),
        SizedBox(width: context.spacing.sm),
        Icon(end, size: AppIconSize.sm, color: context.colors.textMuted),
      ],
    );
  }
}

/// The eye of a sealed well beside what [builder] draws, there while the title
/// is covered. What it showed is forgotten once its route is covered or left,
/// its tab is out of sight, or the streamer mode stops covering it.
class _Sealed extends ConsumerStatefulWidget {
  const _Sealed({
    required this.always,
    required this.category,
    required this.builder,
  });

  final bool always;
  final PrivacyCategory? category;
  final Widget Function(bool? shown) builder;

  @override
  ConsumerState<_Sealed> createState() => _SealedState();
}

class _SealedState extends ConsumerState<_Sealed> {
  bool _shown = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inSight =
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    if (!inSight) _shown = false;
  }

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final covered =
        widget.always ||
        (category != null && ref.watch(privacyHidesProvider(category)));
    if (!covered) {
      _shown = false;
      return widget.builder(null);
    }
    final l10n = AppLocalizations.of(context);
    return Row(
      children: [
        Expanded(child: widget.builder(_shown)),
        SizedBox(width: context.spacing.xs),
        Semantics(
          container: true,
          child: AppGlyphButton(
            icon: _shown ? AppIcons.hide : AppIcons.reveal,
            color: context.colors.textMuted,
            size: AppIconSize.sm,
            tooltip: _shown ? l10n.commonHide : l10n.commonReveal,
            onPressed: () => setState(() => _shown = !_shown),
          ),
        ),
      ],
    );
  }
}

class _WellLabel extends StatelessWidget {
  const _WellLabel({
    required this.icon,
    required this.leading,
    required this.title,
    required this.detail,
    required this.tone,
    required this.monospace,
    required this.fill,
    required this.titlePrivacy,
    required this.detailPrivacy,
    required this.revealable,
    this.titleShown,
  });

  final IconData? icon;
  final Widget? leading;
  final String title;
  final String? detail;
  final AppStatusTone tone;
  final bool monospace;
  final double? fill;
  final PrivacyCategory? titlePrivacy;
  final PrivacyCategory? detailPrivacy;
  final bool revealable;

  /// Null leaves the title to its category. False covers it and hides it from
  /// a screen reader, true shows it whatever the category says.
  final bool? titleShown;

  /// Narrower than this, an icon beside the words leaves them a word a line.
  static const double _stackBelow = 200;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final typography = context.typography;
    final tint = tone.color(colors);
    final note = detail;
    final titleStyle = (monospace ? typography.mono : typography.body).copyWith(
      color: colors.textPrimary,
    );
    final words = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        switch (titleShown) {
          null => PrivateText(
            title,
            category: titlePrivacy,
            revealable: revealable,
            style: titleStyle,
          ),
          false => ExcludeSemantics(
            child: Text(PrivateText.dotsFor(title), style: titleStyle),
          ),
          true => Text(title, style: titleStyle),
        },
        if (note != null)
          PrivateText(
            note,
            category: detailPrivacy,
            revealable: revealable,
            style: typography.label.copyWith(color: tint),
          ),
      ],
    );
    final Widget? mark = switch ((icon, leading)) {
      (final IconData glyph?, _) => Icon(
        glyph,
        size: AppIconSize.md,
        color: tint,
      ),
      (null, final Widget picture?) => IconTheme.merge(
        data: IconThemeData(color: tint, size: AppIconSize.md),
        child: picture,
      ),
      (null, null) => null,
    };
    final Widget label = switch (mark) {
      null => words,
      final Widget drawn
          when (AppEvenRow.cellWidthOf(context) ?? double.infinity) <
              _stackBelow =>
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            drawn,
            SizedBox(height: spacing.xs),
            words,
          ],
        ),
      final Widget drawn => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          drawn,
          SizedBox(width: spacing.sm),
          Flexible(child: words),
        ],
      ),
    };
    final share = fill;
    if (share == null) return label;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(alignment: AlignmentDirectional.centerStart, child: label),
        SizedBox(height: spacing.sm),
        _SpokenFill(share: share, tint: tint),
      ],
    );
  }
}

/// The bar of a well, read out as its percentage.
class _SpokenFill extends StatelessWidget {
  const _SpokenFill({required this.share, required this.tint});

  final double share;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    final percent = NumberFormat.percentPattern(
      Localizations.localeOf(context).toString(),
    ).format(share);
    return Semantics(
      value: percent,
      child: AppFillBar(share: share, tint: tint, thickness: 4),
    );
  }
}
