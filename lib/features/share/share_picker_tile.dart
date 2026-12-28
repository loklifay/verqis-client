import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_stage.dart';

/// A single option shows no affordance to change it.
class SharePickerWell<T> extends StatelessWidget {
  const SharePickerWell({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
    this.icon,
    super.key,
  });

  final String title;
  final T value;
  final List<AppChoice<T>> options;
  final ValueChanged<T> onChanged;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final selected = options.firstWhere(
      (option) => option.value == value,
      orElse: () => options.first,
    );

    return AppStageWell(
      icon: icon,
      title: selected.title,
      detail: title,
      onTap: options.length < 2 ? null : () => _pick(context),
    );
  }

  Future<void> _pick(BuildContext context) async {
    final picked = await showAppSheet<T>(
      context: context,
      title: title,
      builder: (context) => AppChoiceList<T>(
        flush: true,
        choices: options,
        value: value,
        onChanged: (option) => Navigator.of(context).pop(option),
      ),
    );
    if (picked != null) onChanged(picked);
  }
}
