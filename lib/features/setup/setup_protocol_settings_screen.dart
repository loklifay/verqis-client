import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/ip/subnet.dart';
import '../../data/config/awg_settings.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/xray_settings.dart';
import '../../data/install/second_entrance.dart';
import '../../data/install/server_patch.dart';
import '../../data/ssh/container_runtime.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../data/config/json_read.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/message_kind.dart';
import '../protocols/awg_parameters_card.dart';
import '../protocols/awg_settings_form.dart';
import '../servers/patch_labels.dart';
import '../servers/servers_providers.dart';
import '../protocols/xray_settings_form.dart';
import 'setup_providers.dart';

/// The obfuscation is random by design, so it is regenerated, not typed.
class SetupProtocolSettingsScreen extends ConsumerStatefulWidget {
  const SetupProtocolSettingsScreen({super.key});

  @override
  ConsumerState<SetupProtocolSettingsScreen> createState() =>
      _SetupProtocolSettingsScreenState();
}

class _SetupProtocolSettingsScreenState
    extends ConsumerState<SetupProtocolSettingsScreen> {
  late final TextEditingController _port;
  late final TextEditingController _subnet;
  String? _portError;
  String? _subnetError;
  Map<String, String> _xrayErrors = const <String, String>{};
  Map<String, AwgSettingProblem> _awgProblems =
      const <String, AwgSettingProblem>{};
  Map<String, AwgSettingWarning> _awgWarnings =
      const <String, AwgSettingWarning>{};
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _port = TextEditingController(text: _parameter(ConfigKeys.port));
    _subnet = TextEditingController(text: _parameter(ConfigKeys.subnetAddress));
  }

  @override
  void dispose() {
    _port.dispose();
    _subnet.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final draft = ref.watch(setupControllerProvider);
    final protocol = draft.container.protocol;
    final isAwg = protocol == VpnProtocol.awg;
    final isXray = protocol == VpnProtocol.xray;

    final patches = _togglePatchesFor(draft.container);

    return AppScreen(
      title: l10n.screenSetupProtocolSettings,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Two AmneziaWG doors are more than the original client can manage.
          if (draft.container == DockerContainer.awgAlt) ...[
            AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.serverSecondEntranceWarning,
            ),
            SizedBox(height: spacing.lg),
          ],
          AppSection(
            label: l10n.setupSettingsEntrance,
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppTextField(
                    controller: _port,
                    header: l10n.setupSettingsPort,
                    errorText: _portError,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() => _portError = null),
                  ),
                  if (!isXray) ...[
                    SizedBox(height: spacing.lg),
                    AppTextField(
                      controller: _subnet,
                      header: l10n.setupSettingsSubnet,
                      errorText: _subnetError,
                      monospace: true,
                      onChanged: (_) => setState(() => _subnetError = null),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (isXray) ...[
            SizedBox(height: spacing.lg),
            XraySettingsForm(
              settings: draft.serverParameters,
              errors: _xrayErrors,
              onChanged: (key, value) => setState(() {
                _xrayErrors = const <String, String>{};
                ref
                    .read(setupControllerProvider.notifier)
                    .updateParameter(key, value);
              }),
            ),
          ],
          if (isAwg) ...[
            SizedBox(height: spacing.lg),
            _Obfuscation(
              settings: draft.serverParameters,
              onRegenerate: ref
                  .read(setupControllerProvider.notifier)
                  .regenerateParameters,
              onOpenGenerator: () => unawaited(_openGenerator(draft.container)),
            ),
            SizedBox(height: spacing.md),
            AwgSettingsForm(
              settings: draft.serverParameters,
              problems: _awgProblems,
              warnings: _awgWarnings,
              onChanged: (key, value) => setState(() {
                _awgProblems = <String, AwgSettingProblem>{..._awgProblems}
                  ..remove(key);
                ref
                    .read(setupControllerProvider.notifier)
                    .updateParameter(key, value.isEmpty ? null : value);
              }),
            ),
            if (draft.compilesAwgEngine) ...[
              SizedBox(height: spacing.md),
              AppHint(title: l10n.setupSettingsEngineHint),
            ],
          ],
          if (patches.isNotEmpty) ...[
            SizedBox(height: spacing.lg),
            AppSection(
              label: l10n.serverDetailsPatches,
              footnote: AppHint(
                title: l10n.setupPatchesWhen,
                text: l10n.setupPatchesHint,
              ),
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final patch in patches)
                      AppCheckboxTile(
                        title: patchTitle(patch.id, l10n),
                        subtitle: patchSummary(patch.id, l10n),
                        value: draft.patches.contains(patch.id),
                        onChanged: (wanted) => ref
                            .read(setupControllerProvider.notifier)
                            .togglePatch(patch.id, wanted: wanted),
                      ),
                  ],
                ),
              ),
            ),
          ],
          if (draft.canIssueAccessKey) ...[
            SizedBox(height: spacing.lg),
            AppCard(
              padding: EdgeInsets.zero,
              child: AppSwitchTile(
                title: l10n.setupAccessKeyTitle,
                subtitle: l10n.setupAccessKeySubtitle,
                value: draft.issueAccessKey,
                onChanged: (wanted) => ref
                    .read(setupControllerProvider.notifier)
                    .setAccessKey(wanted: wanted),
              ),
            ),
          ],
          SizedBox(height: spacing.xl),
          AppButton(
            label: l10n.setupSettingsInstall,
            expand: true,
            loading: _leaving,
            onPressed: _leaving ? null : _install,
          ),
        ],
      ),
    );
  }

  String _parameter(String key) {
    final value = ref.read(setupControllerProvider).serverParameters[key];
    return value is String ? value : '';
  }

  /// This machine's tunnel already on [subnet], or null when it is free or the
  /// server is new.
  ContainerConfig? _entranceOnSubnet(String subnet) {
    final draft = ref.read(setupControllerProvider);
    final id = draft.existingServerId;
    if (id == null) return null;
    for (final server
        in ref.read(serversControllerProvider).value?.servers ??
            const <Server>[]) {
      if (server.id != id) continue;
      return entranceOnSubnet(
        server,
        subnet,
        exceptContainer: draft.container.wireName,
      );
    }
    return null;
  }

  /// Switch-only patches: a rule-driven one has no rules before the server
  /// exists.
  static List<ServerPatch> _togglePatchesFor(DockerContainer container) => [
    for (final patch in const ServerPatchRegistry().forContainer(container))
      if (patch.control == PatchControl.toggle) patch,
  ];

  Future<void> _openGenerator(DockerContainer container) async {
    final generated = await context.push<Map<String, Object?>>(
      '${AppRoutes.awgGenerator}?container=${container.wireName}',
    );
    if (!mounted || generated == null || generated.isEmpty) return;
    setState(() {
      _awgProblems = const <String, AwgSettingProblem>{};
      _awgWarnings = warnAboutAwgSettings(generated);
      ref.read(setupControllerProvider.notifier).useObfuscation(generated);
    });
  }

  Future<void> _install() async {
    final l10n = AppLocalizations.of(context);
    final protocol = ref.read(setupControllerProvider).container.protocol;
    final isXray = protocol == VpnProtocol.xray;
    final port = int.tryParse(_port.text.trim()) ?? 0;
    final subnet = _subnet.text.trim();
    final site = _parameter(XraySettingKeys.site);

    setState(() {
      _portError = port >= 1 && port <= 65535
          ? null
          : l10n.setupSettingsPortInvalid;
      _subnetError = switch (null) {
        _ when isXray => null,
        _ when parseIpv4(subnet) == null => l10n.setupSettingsSubnetInvalid,
        // Two tunnels on one subnet would hand out the same addresses.
        _ when _entranceOnSubnet(subnet) != null =>
          l10n.setupSettingsSubnetTaken,
        _ => null,
      };
      _xrayErrors = switch (xrayRealityAddressField(
        ref.read(setupControllerProvider).serverParameters,
      )) {
        _ when !isXray => const <String, String>{},
        _ when !_isHostName(site) => {
          XraySettingKeys.site: l10n.setupSettingsSiteInvalid,
        },
        final String field => {field: l10n.xrayRealityNameIsAddress},
        null => const <String, String>{},
      };
      _awgProblems = isXray
          ? const <String, AwgSettingProblem>{}
          : validateAwgSettings(
              ref.read(setupControllerProvider).serverParameters,
              forFreeBsd:
                  ref.read(setupControllerProvider).hostSystem ==
                  HostSystem.freeBsd,
            );
      _awgWarnings = isXray
          ? const <String, AwgSettingWarning>{}
          : warnAboutAwgSettings(
              ref.read(setupControllerProvider).serverParameters,
            );
    });
    if (_portError != null ||
        _subnetError != null ||
        _xrayErrors.isNotEmpty ||
        _awgProblems.isNotEmpty) {
      return;
    }
    if (!await confirmAwgWarnings(context, _awgWarnings)) return;
    if (!mounted) return;

    final controller = ref.read(setupControllerProvider.notifier);
    controller.updateParameter(ConfigKeys.port, '$port');
    if (isXray) {
      // Reality answers to the name it disguises itself as.
      if (_parameter(XraySettingKeys.sni).isEmpty) {
        controller.updateParameter(XraySettingKeys.sni, site);
      }
    } else {
      controller.updateParameter(ConfigKeys.subnetAddress, subnet);
    }

    setState(() => _leaving = true);
    await context.push(AppRoutes.setupInstalling);
    if (mounted) setState(() => _leaving = false);
  }
}

/// A host the Reality handshake can pretend to be: a name with a dot in it and
/// nothing that would make it a URL.
bool _isHostName(String value) => RegExp(
  r'^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?'
  r'(\.[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?)+$',
).hasMatch(value);

class _Obfuscation extends StatelessWidget {
  const _Obfuscation({
    required this.settings,
    required this.onRegenerate,
    required this.onOpenGenerator,
  });

  final Map<String, Object?> settings;
  final VoidCallback onRegenerate;
  final VoidCallback onOpenGenerator;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final parameters = [
      for (final key in ConfigKeys.awgProtocolKeys)
        if (readString(settings, key) case final String value) (key, value),
    ];

    return AppSection(
      label: l10n.screenObfuscation,
      footnote: AppHint(title: l10n.setupSettingsObfuscationHint),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (parameters.isNotEmpty) ...[
              AwgParametersCard(parameters: parameters),
              SizedBox(height: spacing.md),
            ],
            AppButton(
              label: l10n.setupSettingsRegenerate,
              icon: AppIcons.refresh,
              variant: AppButtonVariant.tonal,
              expand: true,
              onPressed: onRegenerate,
            ),
            AppNavigationTile(
              icon: AppIcons.protocol,
              title: l10n.setupSettingsGenerator,
              flush: true,
              onTap: onOpenGenerator,
            ),
          ],
        ),
      ),
    );
  }
}
