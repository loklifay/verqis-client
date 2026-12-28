import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../l10n/app_localizations.dart';
import '../../data/install/install_step.dart';
import 'install_labels.dart';
import 'installing_view.dart';
import 'setup_providers.dart';

class SetupInstallingScreen extends ConsumerWidget {
  const SetupInstallingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => InstallingView(
    title: AppLocalizations.of(context).screenSetupInstalling,
    doneLabel: AppLocalizations.of(context).serverInstalled,
    start: (ref) {
      final draft = ref.read(setupControllerProvider);
      return ref
          .read(installControllerProvider.notifier)
          .install(
            draft,
            installNoticeFor(
              ProtocolInstall(draft.container),
              AppLocalizations.of(context),
            ),
          );
    },
    onSucceeded: (context, ref, server) =>
        GoRouter.of(context).go(AppRoutes.home),
  );
}
