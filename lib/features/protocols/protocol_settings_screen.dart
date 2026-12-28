import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/config/awg_generator.dart';
import '../../data/config/config_import.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/config/protocol_codec.dart';
import '../../data/config/wireguard_conf.dart';
import '../../domain/protocol/keepalive.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_text_field.dart';
import '../servers/server_labels.dart';
import '../servers/servers_providers.dart';

/// Only the client half is editable: the server half means reinstalling.
class ProtocolSettingsScreen extends ConsumerStatefulWidget {
  const ProtocolSettingsScreen({
    required this.protocol,
    required this.serverId,
    required this.containerName,
    super.key,
  });

  final VpnProtocol protocol;
  final String serverId;
  final String containerName;

  @override
  ConsumerState<ProtocolSettingsScreen> createState() =>
      _ProtocolSettingsScreenState();
}

class _ProtocolSettingsScreenState
    extends ConsumerState<ProtocolSettingsScreen> {
  final TextEditingController _keepAlive = TextEditingController();

  bool _loaded = false;
  bool _saving = false;
  String? _keepAliveError;

  @override
  void dispose() {
    _keepAlive.dispose();
    super.dispose();
  }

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
        title: protocolName(widget.protocol, l10n),
        child: AppEmptyState(
          icon: AppIcons.protocol,
          title: protocolName(widget.protocol, l10n),
          message: l10n.protocolNoServer,
        ),
      );
    }

    final client = container.protocolConfig.client;
    if (!_loaded) {
      _loaded = true;
      _keepAlive.text =
          readString(client, ConfigKeys.persistentKeepAlive) ??
          ProtocolDefaults.persistentKeepAlive;
    }

    final spacing = context.spacing;
    final conf = importedConfOf(container) != null;
    final awg = widget.protocol == VpnProtocol.awg;

    return AppScreen(
      title: protocolName(widget.protocol, l10n),
      wide: true,
      child: AppSectionColumns(
        blocks: [
          AppSection(
            label: l10n.protocolSettingsClient,
            footnote: awg ? AppHint(title: l10n.protocolGeneratorHint) : null,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.all(spacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        AppTextField(
                          controller: _keepAlive,
                          header: l10n.protocolKeepAlive,
                          errorText: _keepAliveError,
                          monospace: true,
                          onChanged: (_) =>
                              setState(() => _keepAliveError = null),
                        ),
                        SizedBox(height: spacing.md),
                        AppButton(
                          label: l10n.commonApply,
                          expand: true,
                          loading: _saving,
                          onPressed: _saving
                              ? null
                              : () => _save(server, container),
                        ),
                      ],
                    ),
                  ),
                  if (conf)
                    AppNavigationTile(
                      icon: AppIcons.file,
                      title: l10n.protocolEditConf,
                      onTap: () => unawaited(
                        context.push(
                          '${awg ? AppRoutes.awgConf : AppRoutes.wireGuardConf}'
                          '?id=${server.id}&container=${container.containerName}',
                        ),
                      ),
                    ),
                  if (awg)
                    AppNavigationTile(
                      icon: AppIcons.protocol,
                      title: l10n.screenAwgGenerator,
                      onTap: () => unawaited(_openGenerator(container)),
                    ),
                ],
              ),
            ),
          ),
          AppSection(
            label: l10n.protocolSettingsServer,
            footnote: AppHint(title: l10n.protocolServerHint),
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final entry in _serverFields(container.protocolConfig))
                    AppListTile(
                      title: entry.$1,
                      subtitle: entry.$2,
                      subtitlePrivacy: PrivacyCategory.addresses,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<(String, String)> _serverFields(ProtocolConfig config) => [
    for (final key in [
      ConfigKeys.port,
      ConfigKeys.transportProto,
      ConfigKeys.subnetAddress,
      ConfigKeys.subnetCidr,
    ])
      if (readString(config.server, key) case final String value) (key, value),
    if (awgVersionOfConfig(config) case final version?)
      (ConfigKeys.protocolVersion, version.wireName),
  ];

  Future<void> _openGenerator(ContainerConfig container) async {
    final docker = container.container;
    await context.push<Map<String, Object?>>(
      docker == null
          ? AppRoutes.awgGenerator
          : '${AppRoutes.awgGenerator}?container=${docker.wireName}',
    );
  }

  Future<void> _save(Server server, ContainerConfig container) async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final keepAlive = _keepAlive.text.trim();
    if (!isKeepalive(keepAlive)) {
      setState(() => _keepAliveError = l10n.protocolKeepAliveInvalid);
      return;
    }

    setState(() => _saving = true);
    final updated = server.withContainer(
      container.copyWith(
        protocolConfig: _withKeepAlive(container.protocolConfig, keepAlive),
      ),
    );

    final result = await ref
        .read(serversControllerProvider.notifier)
        .replace(updated);
    if (!mounted) return;
    setState(() => _saving = false);

    switch (result) {
      case Success():
        toasts.success(l10n.protocolSaved);
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }
}

ProtocolConfig _withKeepAlive(ProtocolConfig config, String keepAlive) {
  final conf = readString(config.client, ConfigKeys.config);
  final client = <String, Object?>{
    ...config.client,
    ConfigKeys.persistentKeepAlive: keepAlive,
    if (conf != null) ConfigKeys.config: withConfKeepalive(conf, keepAlive),
  };
  return switch (config) {
    AwgProtocolConfig() => AwgProtocolConfig(
      server: config.server,
      client: client,
      clientConfig: decodeWireGuardClient(client),
    ),
    _ => WireGuardProtocolConfig(
      server: config.server,
      client: client,
      clientConfig: decodeWireGuardClient(client),
    ),
  };
}
