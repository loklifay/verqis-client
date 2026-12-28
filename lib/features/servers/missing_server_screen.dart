import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_screen.dart';

/// A back stack, a link or a tray panel can outlive the server a route names.
class MissingServerScreen extends StatelessWidget {
  const MissingServerScreen({
    required this.title,
    required this.icon,
    super.key,
  });

  final String title;
  final IconData icon;

  @override
  Widget build(BuildContext context) => AppScreen(
    title: title,
    child: AppEmptyState(
      icon: icon,
      title: title,
      message: AppLocalizations.of(context).serverDetailsMissing,
    ),
  );
}
