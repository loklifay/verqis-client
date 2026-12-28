import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../data/install/install_step.dart';
import '../../data/install/server_installer.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/message_kind.dart';
import '../servers/server_labels.dart';
import '../services/service_labels.dart';
import 'install_labels.dart';
import 'installing_view.dart';
import 'setup_providers.dart';

class SetupAddingScreen extends ConsumerWidget {
  const SetupAddingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final found = ref.watch(
      setupControllerProvider.select((draft) => draft.found),
    );

    return InstallingView(
      title: l10n.screenSetupAdding,
      doneLabel: l10n.serverAdded,
      lead: found.isEmpty ? null : _Found(found: found),
      start: (ref) => ref
          .read(installControllerProvider.notifier)
          .adopt(
            ref.read(setupControllerProvider),
            installNoticeFor(const ServerAdoption(), l10n),
          ),
      onSucceeded: (context, ref, server) =>
          GoRouter.of(context).go(AppRoutes.home),
    );
  }
}

/// One per line: a joined list would need a separator for every language.
class _Found extends StatelessWidget {
  const _Found({required this.found});

  final ServerFindings found;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppBanner(
      kind: AppMessageKind.info,
      title: l10n.setupAddingFound,
      message: [
        for (final container in found.protocols)
          container == DockerContainer.awgAlt
              ? '${protocolName(container.protocol, l10n)} · '
                    '${l10n.serverEntranceSpare}'
              : protocolName(container.protocol, l10n),
        for (final service in found.services) serviceName(service, l10n),
      ].join('\n'),
    );
  }
}
