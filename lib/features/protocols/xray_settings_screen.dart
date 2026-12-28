import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/saved_xray_sets.dart';
import '../../data/config/xray_fingerprint.dart';
import '../../data/config/xray_settings.dart';
import '../../data/install/container_defaults.dart';
import '../../data/share/share_providers.dart';
import '../../data/tunnel/readable_tunnel_config.dart';
import '../../data/tunnel/tunnel_config_codec.dart';
import '../../domain/connection/connection_variant.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/text_panel.dart';
import '../home/connection_providers.dart';
import '../servers/server_labels.dart';
import '../servers/server_maintenance_providers.dart';
import '../servers/servers_providers.dart';
import '../settings/privacy_providers.dart';
import '../setup/setup_providers.dart';
import 'xdrive_grant_sheet.dart';
import 'xray_entrance_cards.dart';
import 'xray_settings_form.dart';
import 'xray_sets_sheet.dart';

/// Server-side: applying rewrites `server.json` and restarts the container.
/// The port is fixed at container creation.
class XraySettingsScreen extends ConsumerStatefulWidget {
  const XraySettingsScreen({
    required this.serverId,
    required this.containerName,
    super.key,
  });

  final String serverId;
  final String containerName;

  @override
  ConsumerState<XraySettingsScreen> createState() => _XraySettingsScreenState();
}

class _XraySettingsScreenState extends ConsumerState<XraySettingsScreen> {
  Map<String, Object?>? _edited;
  bool _applying = false;
  bool _publishing = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final held = ref.watch(
      tunnelContainerProvider(widget.serverId, widget.containerName),
    );
    final server = held?.server;
    final container = held?.container;

    if (server == null || container == null) {
      return AppScreen(
        title: protocolName(VpnProtocol.xray, l10n),
        child: AppEmptyState(
          icon: AppIcons.protocol,
          title: protocolName(VpnProtocol.xray, l10n),
          message: l10n.protocolNoServer,
        ),
      );
    }

    final stored = container.protocolConfig.server;
    final settings = _edited ??= Map<String, Object?>.of(stored);
    final readOnly = _isThirdParty(container) || server.credentials == null;
    final issued = switch (container.protocolConfig) {
      XrayProtocolConfig(:final clientConfig?) => clientConfig,
      _ => null,
    };
    final spacing = context.spacing;
    final reinstall = reinstallRequired(stored, settings);
    final changed = !xraySettingsAlike(stored, settings);
    final addressField = xrayRealityAddressField(settings);
    final siteProblem = xrayOwnSiteProblem(settings);

    return AppScreen(
      title: protocolName(VpnProtocol.xray, l10n),
      wide: true,
      child: AppSectionColumns(
        blocks: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (readOnly) ...[
                AppHint(title: l10n.xrayReadOnly),
                SizedBox(height: spacing.sm),
              ],
              XraySettingsForm(
                settings: settings,
                readOnly: readOnly,
                errors: readOnly
                    ? const <String, String>{}
                    : <String, String>{
                        ?addressField: l10n.xrayRealityNameIsAddress,
                        if (siteProblem == XrayOwnSiteProblem.domain &&
                            settings.containsKey(XraySettingKeys.ownSiteDomain))
                          XraySettingKeys.ownSiteDomain:
                              l10n.xrayOwnSiteDomainInvalid,
                      },
                ownSite: readOnly
                    ? null
                    : (
                        state: ref.watch(
                          xrayOwnSiteControllerProvider.select(
                            (sites) => sites[server.id],
                          ),
                        ),
                        busy: _publishing,
                        onChoosePages: () => unawaited(_choosePages(server)),
                        onClearPages: () => unawaited(
                          _changePages(
                            l10n.xrayOwnSiteCleared,
                            (sites) => sites.clearPages(server),
                          ),
                        ),
                      ),
                fingerprint: issued == null
                    ? null
                    : (
                        value:
                            xrayFingerprintOf(issued.nativeConfig) ??
                            XrayDefaults.fingerprint,
                        onChanged: (value) => unawaited(
                          _chooseFingerprint(server, container, value),
                        ),
                      ),
                onChanged: (key, value) => setState(() {
                  if (isClearedSetting(key, value)) {
                    settings.remove(key);
                  } else {
                    settings[key] = value;
                  }
                }),
              ),
            ],
          ),
          if (!_isThirdParty(container))
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppSection(
                  label: l10n.xrayEntrancesGroup,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      XrayMasqueCard(
                        settings: settings,
                        readOnly: readOnly,
                        onChanged: (on) => setState(
                          () => settings[XraySettingKeys.masque] = on,
                        ),
                        onPortChanged: (port) => setState(
                          () => settings[XraySettingKeys.masquePort] = port,
                        ),
                      ),
                      SizedBox(height: spacing.md),
                      XrayXdriveCard(
                        settings: settings,
                        readOnly: readOnly,
                        onChanged: (on) => setState(
                          () => settings[XraySettingKeys.xdrive] = on,
                        ),
                        onConnect: () => unawaited(_connectXdrive(settings)),
                      ),
                    ],
                  ),
                ),
                if (issued != null && issued.entrances.isNotEmpty) ...[
                  SizedBox(height: spacing.lg),
                  XrayEntranceChoice(
                    client: issued,
                    onChanged: (entrance) => unawaited(
                      _chooseFirstEntrance(server, container, entrance),
                    ),
                  ),
                ],
              ],
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!readOnly)
                      AppNavigationTile(
                        icon: AppIcons.file,
                        title: l10n.xraySetsTitle,
                        onTap: () => unawaited(_chooseSet(settings)),
                      ),
                    AppNavigationTile(
                      icon: AppIcons.textKey,
                      title: l10n.xrayShowJson,
                      onTap: () => unawaited(_showJson(server, container)),
                    ),
                  ],
                ),
              ),
              if (!readOnly) ...[
                SizedBox(height: spacing.lg),
                AppHoldButton(
                  label: reinstall ? l10n.xrayReinstallConfirm : l10n.xrayApply,
                  icon: AppIcons.restart,
                  tone: reinstall ? context.colors.danger : null,
                  confirmTitle: reinstall
                      ? l10n.xrayReinstallTitle
                      : l10n.xrayApplyTitle,
                  confirmMessage: reinstall
                      ? l10n.xrayReinstallMessage
                      : l10n.xrayApplyMessage,
                  loading: _applying,
                  onConfirmed:
                      changed &&
                          addressField == null &&
                          siteProblem == null &&
                          !_applying
                      ? () => unawaited(_apply(server, container, settings))
                      : null,
                ),
                SizedBox(height: spacing.xs),
                AppHint(
                  title: reinstall
                      ? l10n.xrayReinstallHint
                      : l10n.xrayApplyHint,
                  text: reinstall
                      ? l10n.xrayReinstallMessage
                      : l10n.xrayApplyMessage,
                ),
                AppHint(title: l10n.xrayPortLocked),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// Only fills the form: the server is written by «Apply», as for a hand edit.
  Future<void> _chooseSet(Map<String, Object?> settings) async {
    final set = await showXraySetsSheet(context, settings: settings);
    if (set == null || !mounted) return;
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final changes = xraySetChanges(settings, set);
    if (changes.isEmpty) {
      toasts.info(l10n.xraySetSame, description: set.name);
      return;
    }
    setState(() => _edited = withXraySet(settings, set));
    toasts.undoable(
      l10n.xraySetFilled,
      description: l10n.xraySetChanges(changes.length),
      undoLabel: l10n.commonUndo,
      onUndo: () {
        if (mounted) setState(() => _edited = settings);
      },
    );
  }

  bool _isThirdParty(ContainerConfig container) =>
      container.protocolConfig.server['isThirdPartyConfig'] == true;

  /// Built the way a connection builds it, with the access hidden.
  Future<void> _showJson(Server server, ContainerConfig container) {
    final l10n = AppLocalizations.of(context);
    final built = ref.read(
      variantTunnelConfigProvider(
        ConnectionVariant(
          serverId: server.id,
          containerName: container.containerName,
        ),
      ),
    );
    final written = switch (built) {
      Success(:final value) => readableTunnelConfigText(
        value,
        path: [VpnProtocol.xray.configDataKey, ConfigKeys.config],
      ),
      _ => Future<ReadableText?>.value(),
    };

    return showAppSheet<void>(
      context: context,
      title: l10n.xrayJsonTitle,
      scrolls: false,
      builder: (context) => Padding(
        padding: EdgeInsets.symmetric(horizontal: context.spacing.lg),
        child: FutureBuilder(
          future: written,
          builder: (context, snapshot) {
            final document = snapshot.data;
            return TextPanel(
              text: document?.text,
              jsonLines: document?.lines,
              placeholder: switch (built) {
                Failure(:final failure) => failure.localized(l10n),
                null => l10n.homeNoServer,
                Success() => switch (snapshot) {
                  AsyncSnapshot(hasError: true) => l10n.failureConfigMalformed,
                  AsyncSnapshot(connectionState: ConnectionState.done) =>
                    document == null ? l10n.failureConfigMissing : null,
                  _ => l10n.loggingReading,
                },
              },
              privacy: PrivacyCategory.links,
              topAction: PanelAction(
                icon: AppIcons.copy,
                tooltip: l10n.commonCopy,
                onPressed: document == null
                    ? null
                    : () => unawaited(copyText(ref, l10n, document.text)),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Saved at once and only here: no container restart for what the server
  /// never reads.
  Future<void> _chooseFingerprint(
    Server server,
    ContainerConfig container,
    String fingerprint,
  ) async {
    final config = container.protocolConfig;
    if (config is! XrayProtocolConfig) return;
    final chosen = xrayConfigWithFingerprint(config, fingerprint);
    if (chosen == null) return;
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await ref
        .read(serversControllerProvider.notifier)
        .replace(
          server.withContainer(container.copyWith(protocolConfig: chosen)),
        );
    if (!mounted) return;
    switch (result) {
      case Success():
        if (chosen.server.containsKey(XraySettingKeys.fingerprint)) {
          setState(() => _edited?[XraySettingKeys.fingerprint] = fingerprint);
        }
        toasts.success(l10n.protocolSaved);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  /// The pages are the server's at once: the core does not read them.
  Future<void> _choosePages(Server server) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    switch (await ref.read(fileExchangeProvider).readFiles()) {
      case Success(value: null):
        return;
      case Success(:final value?):
        if (!mounted) return;
        await _changePages(
          l10n.xrayOwnSitePublished,
          (sites) => sites.publish(server, value),
        );
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  Future<void> _changePages(
    String done,
    Future<Result<void>> Function(XrayOwnSiteController sites) change,
  ) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _publishing = true);
    final result = await change(
      ref.read(xrayOwnSiteControllerProvider.notifier),
    );
    if (mounted) setState(() => _publishing = false);
    switch (result) {
      case Success():
        toasts.success(done);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  /// Fills the form only: the server takes the grant at «Apply».
  Future<void> _connectXdrive(Map<String, Object?> settings) async {
    final grant = await showXdriveGrantSheet(
      context,
      replacing: xrayXdriveGrant(settings),
    );
    if (grant == null || !mounted) return;
    setState(() {
      settings[XraySettingKeys.xdrive] = true;
      for (final MapEntry(:key, :value) in xrayXdriveGrantSettings(
        grant,
      ).entries) {
        if (value == null) {
          settings.remove(key);
        } else {
          settings[key] = value;
        }
      }
    });
  }

  Future<void> _chooseFirstEntrance(
    Server server,
    ContainerConfig container,
    XrayEntrance first,
  ) async {
    final config = container.protocolConfig;
    if (config is! XrayProtocolConfig) return;
    final chosen = xrayConfigWithFirstEntrance(config, first);
    if (chosen == null) return;
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await ref
        .read(serversControllerProvider.notifier)
        .replace(
          server.withContainer(container.copyWith(protocolConfig: chosen)),
        );
    if (!mounted) return;
    switch (result) {
      case Success():
        toasts.success(l10n.protocolSaved);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  Future<void> _apply(
    Server server,
    ContainerConfig container,
    Map<String, Object?> settings,
  ) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final containerName = container.container;
    if (containerName == null) return;

    if (reinstallRequired(container.protocolConfig.server, settings)) {
      await _reinstall(server, containerName, settings);
      return;
    }

    setState(() => _applying = true);
    final result = await ref
        .read(installControllerProvider.notifier)
        .reconfigure(server, containerName, settings);
    if (!mounted) return;
    setState(() => _applying = false);

    switch (result) {
      case Success():
        toasts.success(l10n.xrayApplied);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  /// The port lives in `docker run`, so changing it rebuilds the container and
  /// breaks every access issued for the old one.
  Future<void> _reinstall(
    Server server,
    DockerContainer container,
    Map<String, Object?> settings,
  ) async {
    ref
        .read(setupControllerProvider.notifier)
        .startReinstall(server, container, settings);
    await context.push(AppRoutes.setupInstalling);
  }
}
