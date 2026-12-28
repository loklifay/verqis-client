import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../domain/server/access_limit.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/l10n/limit_text.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/app_modal.dart';
import '../../shared/icons/app_icons.dart';

const List<int> _quotaPresets = <int>[5, 20, 50, 100, 500];
const List<int> _ratePresets = <int>[1, 5, 10, 20, 50, 100];

/// Null when nothing changed. A null field means «no ceiling».
typedef Quota = ({int? bytes});
typedef Rate = ({int? kbits});

/// The period gets a sheet of its own: one question per sheet.
Future<Quota?> showQuotaSheet(BuildContext context, int? current) async {
  final l10n = AppLocalizations.of(context);
  final chosen = await _showLimitSheet(
    context,
    current: current,
    unit: bytesInGigabyte,
    presets: _quotaPresets,
    title: l10n.clientsQuota,
    none: l10n.clientsQuotaNone,
    preset: l10n.unitGigabytes,
    custom: l10n.clientsQuotaCustom,
    customTitle: l10n.clientsQuotaCustomTitle,
  );
  return chosen == null ? null : (bytes: chosen.amount);
}

Future<Rate?> showRateSheet(BuildContext context, int? current) async {
  final l10n = AppLocalizations.of(context);
  final chosen = await _showLimitSheet(
    context,
    current: current,
    unit: kbitsInMbit,
    presets: _ratePresets,
    title: l10n.clientsRate,
    none: l10n.clientsRateNone,
    preset: l10n.unitMbitPerSecond,
    custom: l10n.clientsRateCustom,
    customTitle: l10n.clientsRateCustomTitle,
  );
  return chosen == null ? null : (kbits: chosen.amount);
}

/// [current] and the answer are in the stored unit, the presets and the typed
/// number in [unit]s of it.
Future<({int? amount})?> _showLimitSheet(
  BuildContext context, {
  required int? current,
  required int unit,
  required List<int> presets,
  required String title,
  required String none,
  required String Function(String) preset,
  required String custom,
  required String customTitle,
}) async {
  final chosen = await showAppSheet<int>(
    context: context,
    title: title,
    builder: (context) => AppChoiceList<int>(
      flush: true,
      choices: [
        AppChoice(value: _none, title: none),
        for (final amount in presets)
          AppChoice(value: amount * unit, title: preset('$amount')),
        AppChoice(value: _custom, title: custom),
      ],
      value: _presetOf(current, unit, presets),
      onChanged: (value) => Navigator.of(context).pop(value),
    ),
  );
  if (chosen == null) return null;
  if (chosen == _none) return (amount: null);
  if (chosen != _custom) return (amount: chosen);

  if (!context.mounted) return null;
  final typed = await _askForNumber(
    context,
    title: customTitle,
    current: current == null ? null : current ~/ unit,
  );
  return typed == null ? null : (amount: typed * unit);
}

Future<QuotaPeriod?> showPeriodSheet(
  BuildContext context,
  QuotaPeriod current,
) => showAppSheet<QuotaPeriod>(
  context: context,
  title: AppLocalizations.of(context).clientsQuotaPeriod,
  builder: (context) {
    final l10n = AppLocalizations.of(context);
    return AppChoiceList<QuotaPeriod>(
      flush: true,
      choices: [
        AppChoice(
          value: QuotaPeriod.month,
          title: l10n.clientsQuotaPeriodMonth,
        ),
        AppChoice(value: QuotaPeriod.day, title: l10n.clientsQuotaPeriodDay),
      ],
      value: current,
      onChanged: (value) => Navigator.of(context).pop(value),
    );
  },
);

/// Negative, so no choosable amount collides with them.
const int _none = -2;
const int _custom = -3;

int _presetOf(int? current, int unit, List<int> presets) {
  if (current == null) return _none;
  return presets.contains(current ~/ unit) && current % unit == 0
      ? current
      : _custom;
}

/// Null both when nothing usable was typed and on cancel: the limit stays.
Future<int?> _askForNumber(
  BuildContext context, {
  required String title,
  required int? current,
}) => showAppDialog<int>(
  context: context,
  builder: (context) => _NumberDialog(title: title, current: current),
);

class _NumberDialog extends StatefulWidget {
  const _NumberDialog({required this.title, required this.current});

  /// Carries the unit, so the field needs no header.
  final String title;

  final int? current;

  @override
  State<_NumberDialog> createState() => _NumberDialogState();
}

class _NumberDialogState extends State<_NumberDialog> {
  late final TextEditingController _amount = TextEditingController(
    text: widget.current == null ? '' : '${widget.current}',
  );

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppDialog(
      icon: AppIcons.quota,
      title: widget.title,
      content: AppTextField(
        controller: _amount,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        autofocus: true,
        onSubmitted: (_) => _apply(),
      ),
      answers: [
        AppAnswer.dismiss(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer(label: l10n.commonApply, onPressed: _apply),
      ],
    );
  }

  void _apply() {
    final amount = int.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) return;
    Navigator.of(context).pop(amount);
  }
}
