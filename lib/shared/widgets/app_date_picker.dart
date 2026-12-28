import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'app_dialog.dart';
import 'app_glyph_button.dart';
import 'app_modal.dart';
import 'focus_ring.dart';
import 'nudge_keys.dart';

/// A day between [firstDate] and [lastDate], both included, as a local date
/// with no time, or null when the dialog is dismissed.
Future<DateTime?> showAppDatePicker({
  required BuildContext context,
  required DateTime initialDate,
  required DateTime firstDate,
  required DateTime lastDate,
  String? title,
  IconData icon = AppIcons.deadline,
}) {
  final first = DateUtils.dateOnly(firstDate);
  final last = DateUtils.dateOnly(lastDate);
  final initial = DateUtils.dateOnly(initialDate);
  return showAppDialog<DateTime>(
    context: context,
    builder: (context) => _DatePickerDialog(
      title: title ?? MaterialLocalizations.of(context).datePickerHelpText,
      icon: icon,
      initial: initial.isBefore(first)
          ? first
          : initial.isAfter(last)
          ? last
          : initial,
      first: first,
      last: last,
    ),
  );
}

class _DatePickerDialog extends StatefulWidget {
  const _DatePickerDialog({
    required this.title,
    required this.icon,
    required this.initial,
    required this.first,
    required this.last,
  });

  final String title;
  final IconData icon;
  final DateTime initial;
  final DateTime first;
  final DateTime last;

  @override
  State<_DatePickerDialog> createState() => _DatePickerDialogState();
}

class _DatePickerDialogState extends State<_DatePickerDialog> {
  late DateTime _chosen = widget.initial;
  late DateTime _month = DateTime(widget.initial.year, widget.initial.month);

  bool _within(DateTime day) =>
      !day.isBefore(widget.first) && !day.isAfter(widget.last);

  void _choose(DateTime day) => setState(() {
    _chosen = day;
    _month = DateTime(day.year, day.month);
  });

  void _turn(int months) =>
      setState(() => _month = DateUtils.addMonthsToMonthDate(_month, months));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final firstMonth = DateTime(widget.first.year, widget.first.month);
    final lastMonth = DateTime(widget.last.year, widget.last.month);

    return AppDialog(
      title: widget.title,
      icon: widget.icon,
      // A direct child of the dialog's column, so six weeks scroll.
      content: Flexible(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _MonthHeader(
                month: _month,
                onPrevious: _month.isAfter(firstMonth) ? () => _turn(-1) : null,
                onNext: _month.isBefore(lastMonth) ? () => _turn(1) : null,
              ),
              const _WeekdayRow(),
              _DayGrid(
                month: _month,
                chosen: _chosen,
                within: _within,
                onChosen: _choose,
                onPicked: () => Navigator.of(context).pop(_chosen),
              ),
            ],
          ),
        ),
      ),
      answers: [
        AppAnswer.dismiss(
          label: l10n.commonCancel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer(
          label: l10n.commonDone,
          onPressed: () => Navigator.of(context).pop(_chosen),
        ),
      ],
    );
  }
}

class _MonthHeader extends StatelessWidget {
  const _MonthHeader({
    required this.month,
    required this.onPrevious,
    required this.onNext,
  });

  final DateTime month;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final localizations = MaterialLocalizations.of(context);
    final direction = Directionality.of(context);

    Color ink(VoidCallback? onPressed) =>
        onPressed == null ? colors.textMuted : colors.textPrimary;

    return Row(
      children: [
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(
              localizations.formatMonthYear(month),
              style: context.typography.subtitle.copyWith(
                color: colors.textPrimary,
              ),
            ),
          ),
        ),
        AppGlyphButton(
          icon: AppIcons.previousOf(direction),
          color: ink(onPrevious),
          onPressed: onPrevious,
          tooltip: localizations.previousMonthTooltip,
        ),
        AppGlyphButton(
          icon: AppIcons.forwardOf(direction),
          color: ink(onNext),
          onPressed: onNext,
          tooltip: localizations.nextMonthTooltip,
        ),
      ],
    );
  }
}

class _WeekdayRow extends StatelessWidget {
  const _WeekdayRow();

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final style = context.typography.label.copyWith(
      color: context.colors.textMuted,
    );
    return ExcludeSemantics(
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: context.spacing.sm),
        child: Row(
          children: [
            for (var column = 0; column < DateTime.daysPerWeek; column++)
              Expanded(
                child: Text(
                  localizations.narrowWeekdays[(localizations
                              .firstDayOfWeekIndex +
                          column) %
                      DateTime.daysPerWeek],
                  style: style,
                  textAlign: TextAlign.center,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One focusable for the whole month: arrows move the chosen day, and a step
/// past the range is left to traversal, so a remote can still leave the grid.
class _DayGrid extends StatefulWidget {
  const _DayGrid({
    required this.month,
    required this.chosen,
    required this.within,
    required this.onChosen,
    required this.onPicked,
  });

  /// Six weeks whatever the month, so the dialog keeps its height.
  static const int weeks = 6;

  final DateTime month;
  final DateTime chosen;
  final bool Function(DateTime day) within;
  final ValueChanged<DateTime> onChosen;
  final VoidCallback onPicked;

  @override
  State<_DayGrid> createState() => _DayGridState();
}

class _DayGridState extends State<_DayGrid> {
  bool _ringed = false;

  DateTime _stepped(NudgeIntent intent) {
    final across = Directionality.of(context) == TextDirection.rtl
        ? -intent.dx
        : intent.dx;
    final chosen = widget.chosen;
    return DateTime(
      chosen.year,
      chosen.month,
      chosen.day + across + intent.dy * DateTime.daysPerWeek,
    );
  }

  @override
  Widget build(BuildContext context) {
    final localizations = MaterialLocalizations.of(context);
    final month = widget.month;
    final offset = DateUtils.firstDayOffset(
      month.year,
      month.month,
      localizations,
    );
    final today = DateUtils.dateOnly(DateTime.now());

    return FocusableActionDetector(
      autofocus: true,
      shortcuts: nudgeKeys,
      actions: {
        NudgeIntent: _StepAction(
          isAllowed: (intent) => widget.within(_stepped(intent)),
          onStep: (intent) => widget.onChosen(_stepped(intent)),
        ),
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onPicked();
            return null;
          },
        ),
      },
      onShowFocusHighlight: (shown) => setState(() => _ringed = shown),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var week = 0; week < _DayGrid.weeks; week++)
            Row(
              children: [
                for (var column = 0; column < DateTime.daysPerWeek; column++)
                  Expanded(
                    child: switch (DateTime(
                      month.year,
                      month.month,
                      week * DateTime.daysPerWeek + column - offset + 1,
                    )) {
                      final day when DateUtils.isSameMonth(day, month) => _Day(
                        day: day,
                        chosen: DateUtils.isSameDay(day, widget.chosen),
                        today: DateUtils.isSameDay(day, today),
                        ringed: _ringed,
                        onTap: widget.within(day) ? widget.onChosen : null,
                      ),
                      _ => const SizedBox(height: kMinInteractiveDimension),
                    },
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _StepAction extends Action<NudgeIntent> {
  _StepAction({required this.isAllowed, required this.onStep});

  final bool Function(NudgeIntent intent) isAllowed;
  final ValueChanged<NudgeIntent> onStep;

  @override
  bool isEnabled(NudgeIntent intent) => isAllowed(intent);

  @override
  void invoke(NudgeIntent intent) => onStep(intent);
}

class _Day extends StatelessWidget {
  const _Day({
    required this.day,
    required this.chosen,
    required this.today,
    required this.ringed,
    required this.onTap,
  });

  static const double _disc = 40;

  final DateTime day;
  final bool chosen;
  final bool today;

  /// The grid holds keyboard focus, which the chosen day shows.
  final bool ringed;

  final ValueChanged<DateTime>? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final localizations = MaterialLocalizations.of(context);
    final onTap = this.onTap;
    final enabled = onTap != null;

    final ink = chosen
        ? colors.onAccent
        : !enabled
        ? colors.textMuted
        : today
        ? colors.accentText
        : colors.textPrimary;
    final style = context.typography.body.copyWith(
      color: ink,
      fontWeight: chosen || today ? FontWeight.w600 : null,
      fontVariations: chosen || today
          ? const [FontVariation('wght', 600)]
          : null,
    );

    return Semantics(
      button: true,
      selected: chosen,
      enabled: enabled,
      label: localizations.formatFullDate(day),
      onTap: enabled ? () => onTap(day) : null,
      excludeSemantics: true,
      child: InkWell(
        onTap: enabled ? () => onTap(day) : null,
        canRequestFocus: false,
        customBorder: const CircleBorder(),
        hoverColor: colors.hover,
        child: SizedBox(
          height: kMinInteractiveDimension,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: _disc,
                maxHeight: _disc,
              ),
              child: AspectRatio(
                aspectRatio: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: chosen ? colors.accent : null,
                    border: chosen && ringed
                        ? Border.all(
                            color: colors.accentText,
                            width: FocusRing.width,
                            strokeAlign: BorderSide.strokeAlignOutside,
                          )
                        : today && !chosen
                        ? Border.all(color: colors.accentText)
                        : null,
                  ),
                  child: Center(
                    child: Text(
                      localizations.formatDecimal(day.day),
                      style: style,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
