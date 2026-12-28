import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/service_settings.dart';
import '../../domain/server/server.dart';
import '../../domain/service/service_container.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/qr_codes_view.dart';
import '../settings/privacy_providers.dart';
import '../servers/missing_server_screen.dart';
import '../servers/server_maintenance_providers.dart';
import '../servers/servers_providers.dart';
import 'amnezia_dns_on_server.dart';
import 'service_draft.dart';
import 'service_form.dart';
import 'service_labels.dart';
import 'telegram_proxy_diagnostics.dart';
import 'telegram_proxy_providers.dart';

/// A form of groups. An installed service first hands over what it is used
/// with. Applying settings to an existing container means installing again.
class ServiceSettingsScreen extends ConsumerStatefulWidget {
  const ServiceSettingsScreen({
    required this.serverId,
    required this.service,
    super.key,
  });

  final String serverId;
  final ServiceContainer service;

  @override
  ConsumerState<ServiceSettingsScreen> createState() =>
      _ServiceSettingsScreenState();
}

class _ServiceSettingsScreenState extends ConsumerState<ServiceSettingsScreen> {
  Map<String, Object?>? _edited;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final title = serviceName(widget.service, l10n);
    final server = ref.watch(
      serversControllerProvider.select(
        (state) => state.value?.servers.withId(widget.serverId),
      ),
    );

    if (server == null) {
      return MissingServerScreen(
        title: title,
        icon: serviceIcon(widget.service),
      );
    }

    final container = _containerOf(server);
    final stored = container?.serviceSettings ?? const <String, Object?>{};
    final settings = _edited ??= Map<String, Object?>.of(stored);
    final readOnly = server.credentials == null;
    final installed = container != null;
    final removing = ref.watch(serviceRemovalControllerProvider).isLoading;

    return AppScreen(
      title: title,
      wide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (readOnly) ...[
            AppBanner(
              kind: AppMessageKind.info,
              message: l10n.servicesNeedAccess,
              action: AppButton(
                label: l10n.screenServerAccess,
                variant: AppButtonVariant.tonal,
                onPressed: () =>
                    context.push('${AppRoutes.serverAccess}?id=${server.id}'),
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
                  AppHint(title: serviceDescription(widget.service, l10n)),
                  if (installed)
                    _Usage(
                      server: server,
                      service: widget.service,
                      stored: stored,
                    ),
                ],
              ),
              ServiceForm(
                service: widget.service,
                settings: settings,
                readOnly: readOnly,
                onChanged: (key, value) => setState(() {
                  if (value == null || (value is String && value.isEmpty)) {
                    settings.remove(key);
                  } else {
                    settings[key] = value;
                  }
                }),
              ),
              if (widget.service == ServiceContainer.amneziaDns &&
                  installed &&
                  !readOnly)
                AmneziaDnsOnServer(serverId: server.id),
              if (_reportsTelegram && installed && !readOnly)
                TelegramProxyDiagnostics(
                  serverId: server.id,
                  hostName: server.hostName,
                  service: widget.service,
                  port: telegramProxyPortOf(stored),
                ),
              if (!readOnly)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppButton(
                      label: installed
                          ? l10n.serviceReinstall
                          : l10n.serviceInstall,
                      icon: AppIcons.install,
                      expand: true,
                      onPressed:
                          !removing &&
                              canInstallService(widget.service, settings)
                          ? () => _install(server, settings)
                          : null,
                    ),
                    SizedBox(height: context.spacing.xs),
                    AppHint(
                      title: installed
                          ? l10n.serviceReinstallHint
                          : l10n.serviceInstallHint,
                    ),
                  ],
                ),
              if (!readOnly && installed)
                AppSection(
                  label: l10n.serverDanger,
                  child: AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppHoldButton(
                          label: l10n.serviceRemove,
                          icon: AppIcons.delete,
                          confirmTitle: l10n.serviceRemoveTitle,
                          confirmMessage: l10n.serviceRemoveMessage,
                          loading: removing,
                          onConfirmed: removing
                              ? null
                              : () => unawaited(_remove(server, l10n)),
                        ),
                        SizedBox(height: context.spacing.xs),
                        AppHint(title: l10n.serviceRemoveMessage),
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

  bool get _reportsTelegram =>
      widget.service == ServiceContainer.mtProxy ||
      widget.service == ServiceContainer.telemt;

  ContainerConfig? _containerOf(Server server) {
    for (final container in server.serviceContainers) {
      if (container.containerName == widget.service.wireName) return container;
    }
    return null;
  }

  void _install(Server server, Map<String, Object?> settings) {
    ref
        .read(serviceDraftControllerProvider.notifier)
        .start(
          server: server,
          service: widget.service,
          settings: Map<String, Object?>.of(settings),
        );
    context.push(AppRoutes.serviceInstalling);
  }

  Future<void> _remove(Server server, AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await ref
        .read(serviceRemovalControllerProvider.notifier)
        .remove(server, widget.service);
    switch (result) {
      case Success():
        if (mounted) setState(() => _edited = null);
        toasts.success(l10n.serviceRemoved);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}

/// What the installed service is used with, each copied by a tap. A line
/// carrying a password or a secret stands sealed until the eye shows it.
class _Usage extends ConsumerWidget {
  const _Usage({
    required this.server,
    required this.service,
    required this.stored,
  });

  final Server server;
  final ServiceContainer service;
  final Map<String, Object?> stored;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final links = telegramLinksOf(service, stored);
    final site = service == ServiceContainer.torWebsite
        ? serviceSetting(stored, ServiceSettingKeys.site)
        : '';
    final wells = <Widget>[
      if (_sftpConnection() case final String line)
        AppStageWell(
          title: line,
          detail: l10n.serviceSftpConnection,
          monospace: true,
          sealed: true,
          onTap: () => unawaited(copyText(ref, l10n, line)),
          action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
        ),
      for (final (label, link) in links)
        AppStageWell(
          title: link,
          detail: label,
          monospace: true,
          sealed: true,
          onTap: () => unawaited(copyText(ref, l10n, link)),
          action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
        ),
      if (site.isNotEmpty)
        AppStageWell(
          title: site,
          detail: l10n.serviceFieldOnion,
          monospace: true,
          titlePrivacy: PrivacyCategory.names,
          onTap: () => unawaited(copyText(ref, l10n, site)),
          action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
        ),
    ];
    if (wells.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: EdgeInsets.only(top: spacing.lg),
      child: AppSection(
        label: l10n.serviceUsage,
        footnote: switch ((links.isNotEmpty, service)) {
          (true, _) => AppHint(title: l10n.serviceLinkQrHint),
          (false, ServiceContainer.sftp) => AppHint(
            title: l10n.serviceSftpConnectionHint,
          ),
          _ => null,
        },
        child: AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (index, well) in wells.indexed) ...[
                if (index > 0) SizedBox(height: spacing.sm),
                well,
              ],
              // `telegram.me`, since `tg://` resolves only where Telegram is.
              if (links.isNotEmpty) ...[
                SizedBox(height: spacing.md),
                Center(child: QrCodesView(codes: [links.last.$2])),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// A line for any file manager. Mounting is not offered, since Windows would
  /// need SSHFS-Win installed separately.
  String? _sftpConnection() {
    if (service != ServiceContainer.sftp || stored.isEmpty) return null;
    final user = serviceSetting(stored, ConfigKeys.userName);
    final password = serviceSetting(stored, ConfigKeys.password);
    if (user.isEmpty || password.isEmpty) return null;
    final port = servicePort(stored, ServiceDefaults.sftpPort);
    return 'sftp://$user:$password@${server.hostName}:$port';
  }
}
