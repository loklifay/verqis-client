import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/haptics.dart';
import '../../features/settings/settings_providers.dart';
import '../../l10n/app_localizations.dart';
import 'app_button.dart';
import 'app_sheet.dart';

/// Null is the sheet dismissed.
Future<Duration?> showAppDurationPicker({
  required BuildContext context,
  required String title,
  required String confirmLabel,
  required Duration initial,
}) => showAppSheet<Duration>(
  context: context,
  title: title,
  builder: (context) =>
      _DurationPicker(initial: initial, confirmLabel: confirmLabel),
);

class _DurationPicker extends StatefulWidget {
  const _DurationPicker({required this.initial, required this.confirmLabel});

  final Duration initial;
  final String confirmLabel;

  @override
  State<_DurationPicker> createState() => _DurationPickerState();
}

class _DurationPickerState extends State<_DurationPicker> {
  late final FixedExtentScrollController _hours = FixedExtentScrollController(
    initialItem: widget.initial.inHours,
  );
  late final FixedExtentScrollController _minutes = FixedExtentScrollController(
    initialItem: widget.initial.inMinutes % 60,
  );
  late final FixedExtentScrollController _seconds = FixedExtentScrollController(
    initialItem: widget.initial.inSeconds % 60,
  );

  late Duration _chosen = widget.initial;

  @override
  void dispose() {
    _hours.dispose();
    _minutes.dispose();
    _seconds.dispose();
    super.dispose();
  }

  void _set({int? hours, int? minutes, int? seconds}) => setState(() {
    _chosen = Duration(
      hours: hours ?? _chosen.inHours,
      minutes: minutes ?? _chosen.inMinutes % 60,
      seconds: seconds ?? _chosen.inSeconds % 60,
    );
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _WheelRow(
          units: [
            _Unit(
              caption: l10n.pausePickerHours,
              controller: _hours,
              count: 24,
              value: _chosen.inHours,
              onChanged: (value) => _set(hours: value),
            ),
            _Unit(
              caption: l10n.pausePickerMinutes,
              controller: _minutes,
              count: 60,
              value: _chosen.inMinutes % 60,
              onChanged: (value) => _set(minutes: value),
            ),
            _Unit(
              caption: l10n.pausePickerSeconds,
              controller: _seconds,
              count: 60,
              value: _chosen.inSeconds % 60,
              onChanged: (value) => _set(seconds: value),
            ),
          ],
        ),
        SizedBox(height: spacing.lg),
        AppButton(
          label: widget.confirmLabel,
          expand: true,
          onPressed: _chosen == Duration.zero
              ? null
              : () => Navigator.of(context).pop(_chosen),
        ),
      ],
    );
  }
}

class _Unit {
  const _Unit({
    required this.caption,
    required this.controller,
    required this.count,
    required this.value,
    required this.onChanged,
  });

  final String caption;
  final FixedExtentScrollController controller;
  final int count;
  final int value;
  final ValueChanged<int> onChanged;
}

/// One band across all three wheels: the answer is read across.
class _WheelRow extends StatelessWidget {
  const _WheelRow({required this.units});

  static const double itemExtent = 44;
  static const int visibleItems = 5;

  final List<_Unit> units;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final captionStyle = context.typography.label.copyWith(
      color: context.colors.textMuted,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final unit in units)
              Expanded(
                child: Text(
                  unit.caption,
                  style: captionStyle,
                  textAlign: TextAlign.center,
                ),
              ),
          ],
        ),
        SizedBox(height: spacing.sm),
        SizedBox(
          height: itemExtent * visibleItems,
          child: Stack(
            children: [
              Center(
                child: Container(
                  height: itemExtent,
                  decoration: BoxDecoration(
                    color: context.colors.surfaceRaised,
                    borderRadius: context.radii.mdAll,
                  ),
                ),
              ),
              Row(
                children: [
                  for (final unit in units) Expanded(child: _Wheel(unit: unit)),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Wheel extends ConsumerWidget {
  const _Wheel({required this.unit});

  final _Unit unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final style = context.typography.title.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return ListWheelScrollView.useDelegate(
      controller: unit.controller,
      itemExtent: _WheelRow.itemExtent,
      physics: const FixedExtentScrollPhysics(),
      diameterRatio: 1.6,
      perspective: 0.003,
      overAndUnderCenterOpacity: 0.4,
      onSelectedItemChanged: (index) {
        ref.read(hapticsControllerProvider.notifier).play(AppHaptic.selection);
        // The wheel loops, so the index it reports runs past both ends.
        unit.onChanged(index % unit.count);
      },
      childDelegate: ListWheelChildLoopingListDelegate(
        children: [
          for (var item = 0; item < unit.count; item++)
            Center(
              child: Text(
                item.toString().padLeft(2, '0'),
                style: style.copyWith(
                  color: item == unit.value
                      ? colors.accentText
                      : colors.textPrimary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
