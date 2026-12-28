import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';

class SetupPaths extends StatelessWidget {
  const SetupPaths({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppButton(
          label: l10n.setupSourceDeployTitle,
          icon: AppIcons.install,
          expand: true,
          onPressed: () => context.push(AppRoutes.setupCredentials),
        ),
        SizedBox(height: context.spacing.sm),
        AppButton(
          label: l10n.homeWelcomeImport,
          icon: AppIcons.textKey,
          variant: AppButtonVariant.tonal,
          expand: true,
          onPressed: () => context.push(AppRoutes.setupSource),
        ),
      ],
    );
  }
}
