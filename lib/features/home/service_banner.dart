import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/desktop/desktop_providers.dart';
import '../../data/desktop/service_client.dart';
import '../../data/desktop/elevation.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/desktop/service_registration.dart';
import '../../data/platform/link_opener.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/message_kind.dart';
import '../settings/update_providers.dart';

class ServiceBanner extends ConsumerStatefulWidget {
  const ServiceBanner({super.key});

  @override
  ConsumerState<ServiceBanner> createState() => _ServiceBannerState();
}

class _ServiceBannerState extends ConsumerState<ServiceBanner> {
  /// A second press during the wait would raise a second UAC prompt and a
  /// second install, so the wait lasts as long as the helper does.
  bool _installing = false;

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(desktopServiceStatusProvider).value;
    final l10n = AppLocalizations.of(context);
    if (status == ServiceStatus.newer) {
      // Restarted from the same file it would come back the same.
      if (ref.watch(executableReplacedProvider).value == false) {
        final releases = ref.watch(releasesPageProvider);
        return AppBanner(
          kind: AppMessageKind.warning,
          title: l10n.serviceNewerStaleTitle,
          message: l10n.serviceNewerStaleMessage,
          action: releases == null
              ? null
              : AppButton(
                  label: l10n.retractedReleasesPage,
                  variant: AppButtonVariant.tonal,
                  onPressed: () =>
                      unawaited(ref.read(linkOpenerProvider)(releases)),
                ),
        );
      }
      return AppBanner(
        kind: AppMessageKind.warning,
        title: l10n.serviceNewerTitle,
        message: l10n.serviceNewerMessage,
        action: AppButton(
          label: l10n.serviceNewerAction,
          variant: AppButtonVariant.tonal,
          onPressed: () =>
              ref.read(restartRequestControllerProvider.notifier).request(),
        ),
      );
    }
    // The pipe cannot tell a stopped service from a missing one.
    final stopped = ref.watch(desktopServiceStoppedProvider).value;
    final refusal = stopped?.refusal;

    return AppBanner(
      kind: AppMessageKind.warning,
      title: switch (status) {
        ServiceStatus.outdated => l10n.serviceOutdatedTitle,
        _ => switch (stopped) {
          null => l10n.serviceMissingTitle,
          _ => switch (refusal) {
            ServiceStartRefusal.folderExposed => l10n.serviceExposedTitle,
            ServiceStartRefusal.pipeUnavailable => l10n.servicePipeTakenTitle,
            ServiceStartRefusal.startFailed || null => l10n.serviceStoppedTitle,
          },
        },
      },
      message: switch (status) {
        ServiceStatus.outdated => l10n.serviceOutdatedMessage,
        _ => switch (stopped) {
          null => l10n.serviceMissingMessage,
          _ => switch (refusal) {
            ServiceStartRefusal.folderExposed => l10n.serviceExposedMessage,
            ServiceStartRefusal.pipeUnavailable => l10n.servicePipeTakenMessage,
            ServiceStartRefusal.startFailed => l10n.serviceStartFailedMessage,
            null => l10n.serviceStoppedMessage,
          },
        },
      },
      // Starting again cannot get past an open folder or a taken pipe.
      action: switch (refusal) {
        ServiceStartRefusal.folderExposed ||
        ServiceStartRefusal.pipeUnavailable => null,
        ServiceStartRefusal.startFailed || null => AppButton(
          // Registering starts the service, and registering it again updates it.
          label: stopped != null
              ? l10n.serviceStoppedAction
              : l10n.serviceMissingAction,
          variant: AppButtonVariant.tonal,
          loading: _installing,
          onPressed: _installing ? null : () => unawaited(_install()),
        ),
      },
    );
  }

  Future<ElevationOutcome> _elevate() async {
    setState(() => _installing = true);
    try {
      return await ref.read(elevatorProvider).run(const [
        'install',
      ], untilEnded: true);
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  Future<void> _install() async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final service = ref.read(serviceClientProvider);
    switch (await _elevate()) {
      case ElevationOutcome.succeeded:
        await service.probe();
      case ElevationOutcome.declined:
        break;
      case ElevationOutcome.missing:
        toasts.error(l10n.serviceInstallMissing);
      case ElevationOutcome.refused:
        toasts.error(l10n.serviceInstallRefused);
      case ElevationOutcome.failed:
        toasts.error(l10n.serviceInstallFailed);
      // No «install anyway»: the service will not start from there.
      case ElevationOutcome.exposed:
        toasts.error(l10n.serviceInstallExposed);
      // Not answered to a wait that lasts until the helper ends.
      case ElevationOutcome.pending:
        break;
    }
  }
}
