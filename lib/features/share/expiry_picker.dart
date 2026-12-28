import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_date_picker.dart';
import '../../shared/widgets/app_sheet.dart';

/// One list for both places a deadline is chosen, so the two cannot drift.
enum _ExpiryChoice {
  /// The deadline already given, so the sheet shows what is chosen now.
  keep,
  never,
  day,
  week,
  month,
  pick;

  /// Whole seconds, the unit the server sweeps in, so it reads back as set.
  DateTime? after(DateTime now) => switch (this) {
    _ExpiryChoice.day => _whole(now.add(const Duration(days: 1))),
    _ExpiryChoice.week => _whole(now.add(const Duration(days: 7))),
    _ExpiryChoice.month => _whole(now.add(const Duration(days: 30))),
    _ExpiryChoice.never || _ExpiryChoice.keep || _ExpiryChoice.pick => null,
  };

  static DateTime _whole(DateTime at) => DateTime.fromMillisecondsSinceEpoch(
    at.millisecondsSinceEpoch ~/ 1000 * 1000,
    isUtc: true,
  );
}

/// Null when nothing changed. A null [Deadline.at] means «lives forever».
typedef Deadline = ({DateTime? at});

Future<Deadline?> showDeadlineSheet(
  BuildContext context,
  DateTime? current,
) async {
  final l10n = AppLocalizations.of(context);

  final choice = await showAppSheet<_ExpiryChoice>(
    context: context,
    title: l10n.clientsExpiry,
    builder: (context) => AppChoiceList<_ExpiryChoice>(
      flush: true,
      choices: [
        if (current != null)
          AppChoice(
            value: _ExpiryChoice.keep,
            title: formatDeadline(context, current),
          ),
        AppChoice(value: _ExpiryChoice.never, title: l10n.clientsExpiryNever),
        AppChoice(value: _ExpiryChoice.day, title: l10n.clientsExpiryDay),
        AppChoice(value: _ExpiryChoice.week, title: l10n.clientsExpiryWeek),
        AppChoice(value: _ExpiryChoice.month, title: l10n.clientsExpiryMonth),
        AppChoice(value: _ExpiryChoice.pick, title: l10n.clientsExpiryPick),
      ],
      value: current == null ? _ExpiryChoice.never : _ExpiryChoice.keep,
      onChanged: (value) => Navigator.of(context).pop(value),
    ),
  );
  if (choice == null || choice == _ExpiryChoice.keep) return null;
  if (choice != _ExpiryChoice.pick) {
    return (at: choice.after(DateTime.now().toUtc()));
  }

  if (!context.mounted) return null;
  final picked = await _pickDeadline(context, current);
  return picked == null ? null : (at: picked);
}

/// The last minute of the chosen day in the picker's zone: «until the third»
/// means the third is still good.
Future<DateTime?> _pickDeadline(BuildContext context, DateTime? current) async {
  final today = DateTime.now();
  final initial = current != null && current.toLocal().isAfter(today)
      ? current.toLocal()
      : today.add(const Duration(days: 7));

  final picked = await showAppDatePicker(
    context: context,
    title: AppLocalizations.of(context).clientsExpiry,
    initialDate: initial,
    firstDate: today,
    lastDate: DateTime(today.year + 5, today.month, today.day),
  );
  return picked == null
      ? null
      : DateTime(picked.year, picked.month, picked.day, 23, 59).toUtc();
}

/// No hour: the sweep runs on a tick, so a minute would be a false promise.
String formatDeadline(BuildContext context, DateTime deadline) =>
    MaterialLocalizations.of(context).formatMediumDate(deadline.toLocal());
