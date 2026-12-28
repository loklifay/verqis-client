import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/install/install_step.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/toast_queue.dart';
import '../servers/server_switch.dart';
import '../servers/servers_providers.dart';
import 'install_labels.dart';
import 'setup_providers.dart';

/// Announces a finished installation above the router: the screen that ran it
/// may be gone, and a new server is told once, with the way onto it.
class InstallOutcomeListener extends ConsumerWidget {
  const InstallOutcomeListener({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<InstallActivity>(installControllerProvider, (previous, next) {
      final job = next.job;
      if (job == null) return;
      if (next.progress case InstallSucceeded(:final server)) {
        final l10n = AppLocalizations.of(context);
        final title = switch (job.target) {
          ProtocolInstall() => l10n.serverInstalled,
          ServiceInstall() => l10n.serviceInstalled,
          ServerAdoption() => l10n.serverAdded,
        };
        final stored = ref
            .read(serversControllerProvider)
            .value
            ?.servers
            .withId(job.serverId ?? server.id);
        final name = installTargetName(job.target, l10n);
        switch (job.target) {
          case _ when stored != null && job.addsServer:
            announceAddedServer(context, ref, stored, title: title);
          case ProtocolInstall(:final container)
              when stored != null && job.serverId != null:
            announceAddedProtocol(
              context,
              ref,
              stored,
              container,
              title: title,
              name: name,
            );
          case _:
            ref
                .read(toastQueueProvider.notifier)
                .success(title, description: name);
        }
        ref.read(installControllerProvider.notifier).dismiss();
      }
    });
    return child;
  }
}
