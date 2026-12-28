import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/config/service_settings.dart';
import '../../domain/server/server.dart';
import '../../domain/service/service_container.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../settings/privacy_providers.dart';
import '../servers/missing_server_screen.dart';
import '../servers/servers_providers.dart';
import 'service_labels.dart';

/// What the server runs besides the tunnel, and with SSH what it could. Without
/// SSH only the installed ones, since nothing else can be acted on.
class ServicesScreen extends ConsumerWidget {
  const ServicesScreen({required this.serverId, super.key});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final server = ref.watch(
      serversControllerProvider.select(
        (state) => state.value?.servers.withId(serverId),
      ),
    );

    if (server == null) {
      return MissingServerScreen(
        title: l10n.screenServices,
        icon: AppIcons.install,
      );
    }

    final installed = <ServiceContainer, ContainerConfig>{};
    for (final container in server.serviceContainers) {
      if (container.service case final ServiceContainer service) {
        installed[service] = container;
      }
    }
    final available = [
      if (server.credentials != null)
        for (final service in ServiceContainer.values)
          if (!installed.containsKey(service)) service,
    ];

    return AppScreen(
      title: l10n.screenServices,
      wide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (server.credentials == null) ...[
            AppBanner(
              kind: AppMessageKind.info,
              message: l10n.servicesNeedAccess,
              action: AppButton(
                label: l10n.screenServerAccess,
                variant: AppButtonVariant.tonal,
                onPressed: () =>
                    context.push('${AppRoutes.serverAccess}?id=$serverId'),
              ),
            ),
            SizedBox(height: context.spacing.lg),
          ],
          AppSectionColumns(
            blocks: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Stage(serverId: serverId, installed: installed),
                  SizedBox(height: context.spacing.sm),
                  AppHint(title: l10n.servicesHint),
                ],
              ),
              if (available.isNotEmpty)
                AppSection(
                  label: l10n.servicesAvailable,
                  child: AppCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (final service in available)
                          AppNavigationTile(
                            icon: serviceIcon(service),
                            title: serviceName(service, l10n),
                            subtitle: serviceDescription(service, l10n),
                            onTap: () => _open(context, serverId, service),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

void _open(BuildContext context, String serverId, ServiceContainer service) =>
    context.push(
      '${AppRoutes.services}/settings'
      '?id=$serverId&service=${service.name}',
    );

class _Stage extends StatelessWidget {
  const _Stage({required this.serverId, required this.installed});

  final String serverId;
  final Map<ServiceContainer, ContainerConfig> installed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return AppStage(
      title: l10n.servicesStage,
      status: installed.isEmpty
          ? l10n.servicesNoneInstalled
          : l10n.servicesInstalledCount(installed.length),
      tone: installed.isEmpty ? AppStatusTone.neutral : AppStatusTone.good,
      child: installed.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, MapEntry(key: service, value: container))
                    in installed.entries.indexed) ...[
                  if (index > 0) SizedBox(height: spacing.sm),
                  _ServiceWell(
                    service: service,
                    container: container,
                    onTap: () => _open(context, serverId, service),
                  ),
                ],
              ],
            ),
    );
  }
}

/// The detail is where the service answers: the onion address of the site,
/// the port of the rest.
class _ServiceWell extends StatelessWidget {
  const _ServiceWell({
    required this.service,
    required this.container,
    required this.onTap,
  });

  final ServiceContainer service;
  final ContainerConfig container;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final settings = container.serviceSettings;
    final site = service == ServiceContainer.torWebsite
        ? serviceSetting(settings, ServiceSettingKeys.site)
        : '';
    final port = service == ServiceContainer.torWebsite
        ? null
        : readString(settings, ConfigKeys.port);

    return AppStageWell(
      icon: serviceIcon(service),
      title: serviceName(service, l10n),
      detail: switch (port) {
        final String port => l10n.servicePortDetail(port),
        null when site.isNotEmpty => site,
        null => null,
      },
      detailPrivacy: switch (port) {
        String() => PrivacyCategory.addresses,
        null => PrivacyCategory.names,
      },
      onTap: onTap,
    );
  }
}
