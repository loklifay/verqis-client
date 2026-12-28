import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/install/dns_configurator.dart';
import '../../data/install/install_step.dart';
import '../../domain/service/service_container.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_screen.dart';
import '../settings/dns_providers.dart';
import '../setup/install_labels.dart';
import '../setup/installing_view.dart';
import '../setup/setup_providers.dart';
import '../traffic/traffic_providers.dart';
import 'service_draft.dart';
import 'service_labels.dart';

class ServiceInstallingScreen extends ConsumerWidget {
  const ServiceInstallingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final draft = ref.watch(serviceDraftControllerProvider);
    // The job, not the draft: the screen is reopened from the shell mark.
    final job = ref.watch(
      installControllerProvider.select((activity) => activity.job),
    );
    final service = switch (job?.target) {
      ServiceInstall(:final service) => service,
      _ => draft?.service,
    };

    if (service == null) {
      return AppScreen(title: l10n.screenServices, child: const SizedBox());
    }

    return InstallingView(
      title: serviceName(service, l10n),
      doneLabel: l10n.serviceInstalled,
      start: (ref) => draft == null
          ? Future<void>.value()
          : ref
                .read(installControllerProvider.notifier)
                .installService(
                  draft.server,
                  draft.service,
                  draft.settings,
                  installNoticeFor(ServiceInstall(draft.service), l10n),
                ),
      onSucceeded: (context, ref, server) {
        if (service == ServiceContainer.amneziaDns) {
          final toasts = ref.read(toastQueueProvider.notifier);
          if (usesAmneziaDns(
            server,
            ref.read(serverTrafficPolicyProvider(server.id)),
          )) {
            toasts.success(
              l10n.dnsInstalledTitle,
              description: l10n.dnsInstalledInUseMessage,
            );
          } else {
            toasts.success(
              l10n.dnsInstalledTitle,
              description: l10n.dnsInstalledMessage,
              actionLabel: l10n.dnsUseOwn,
              onAction: () => unawaited(
                ref
                    .read(dnsControllerProvider.notifier)
                    .useAmneziaDnsOf(server.id),
              ),
            );
          }
        }
        GoRouter.of(context).pop();
      },
    );
  }
}
