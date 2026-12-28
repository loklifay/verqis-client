import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/ikev2_import.dart';
import '../../data/config/json_read.dart';
import '../../data/config/protocol_codec.dart';
import '../../data/config/server_codec.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/platform/system_channel.dart';
import '../../data/share/share_providers.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/app_text_field.dart';
import '../home/connection_providers.dart';
import '../servers/server_labels.dart';
import '../servers/server_switch.dart';
import '../servers/servers_providers.dart';

enum _Method { certificate, eap, psk }

/// The keys this screen writes. Whatever else the half carries is kept.
const Set<String> _ownKeys = {
  ConfigKeys.hostName,
  ConfigKeys.userName,
  ConfigKeys.cert,
  ConfigKeys.password,
  Ikev2Keys.auth,
  Ikev2Keys.eapUser,
  Ikev2Keys.eapPassword,
  Ikev2Keys.psk,
  Ikev2Keys.localId,
  Ikev2Keys.remoteId,
  Ikev2Keys.serverCa,
};

/// A new server while [serverId] is empty, else the IKEv2 access of that one.
class Ikev2Screen extends ConsumerStatefulWidget {
  const Ikev2Screen({this.serverId = '', this.containerName = '', super.key});

  final String serverId;
  final String containerName;

  @override
  ConsumerState<Ikev2Screen> createState() => _Ikev2ScreenState();
}

class _Ikev2ScreenState extends ConsumerState<Ikev2Screen> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _host = TextEditingController();
  final TextEditingController _remoteId = TextEditingController();
  final TextEditingController _localId = TextEditingController();
  final TextEditingController _bundlePassword = TextEditingController();
  final TextEditingController _eapUser = TextEditingController();
  final TextEditingController _eapPassword = TextEditingController();
  final TextEditingController _psk = TextEditingController();
  _Method _method = _Method.certificate;
  String? _bundle;
  String? _serverCa;
  bool _seeded = false;
  bool _busy = false;
  String? _hostError;
  String? _secretError;
  String? _localIdError;
  String? _caError;

  bool get _creating => widget.serverId.isEmpty;

  @override
  void dispose() {
    _name.dispose();
    _host.dispose();
    _remoteId.dispose();
    _localId.dispose();
    _bundlePassword.dispose();
    _eapUser.dispose();
    _eapPassword.dispose();
    _psk.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final held = _creating
        ? null
        : ref.watch(
            tunnelContainerProvider(widget.serverId, widget.containerName),
          );
    final title = _creating
        ? l10n.setupSourceIkev2Title
        : protocolName(VpnProtocol.ikev2, l10n);
    if (!_creating && held == null) {
      return AppScreen(
        title: title,
        child: AppEmptyState(
          icon: AppIcons.protocol,
          title: title,
          message: l10n.protocolNoServer,
        ),
      );
    }
    if (!_seeded) {
      _seeded = true;
      if (held != null) _seed(held.container.protocolConfig.client);
    }

    return AppScreen(
      title: title,
      wide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSectionColumns(
            blocks: [
              AppSection(
                label: l10n.ikev2ServerGroup,
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: EdgeInsets.all(spacing.lg),
                        child: _Fields(
                          children: [
                            if (_creating)
                              AppTextField(
                                controller: _name,
                                header: l10n.ikev2Name,
                                enabled: !_busy,
                              ),
                            AppTextField(
                              controller: _host,
                              header: l10n.ikev2Host,
                              hint: 'vpn.example.com',
                              errorText: _hostError,
                              keyboardType: TextInputType.url,
                              monospace: true,
                              privacy: PrivacyCategory.addresses,
                              enabled: !_busy,
                            ),
                            AppTextField(
                              controller: _remoteId,
                              header: l10n.ikev2RemoteId,
                              helper: l10n.ikev2RemoteIdHelper,
                              monospace: true,
                              privacy: PrivacyCategory.addresses,
                              enabled: !_busy,
                            ),
                          ],
                        ),
                      ),
                      AppListTile(
                        icon: AppIcons.file,
                        title: l10n.ikev2ServerCa,
                        subtitle:
                            _caError ??
                            (_serverCa == null
                                ? l10n.ikev2ServerCaSystem
                                : l10n.ikev2FileChosen),
                        trailing: _serverCa == null
                            ? null
                            : AppButton(
                                label: l10n.ikev2Forget,
                                variant: AppButtonVariant.text,
                                onPressed: _busy
                                    ? null
                                    : () => setState(() {
                                        _serverCa = null;
                                        _caError = null;
                                      }),
                              ),
                        onTap: _busy ? null : () => unawaited(_pickServerCa()),
                      ),
                    ],
                  ),
                ),
              ),
              AppSection(
                label: l10n.ikev2AuthGroup,
                footnote: switch (_secretError) {
                  final String error => AppBanner(
                    kind: AppMessageKind.warning,
                    message: error,
                  ),
                  null => null,
                },
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppChoiceTiles<_Method>(
                        choices: [
                          AppChoice(
                            value: _Method.certificate,
                            title: l10n.ikev2AuthCertificate,
                            icon: AppIcons.file,
                          ),
                          AppChoice(
                            value: _Method.eap,
                            title: l10n.ikev2AuthEap,
                            icon: AppIcons.protocol,
                          ),
                          AppChoice(
                            value: _Method.psk,
                            title: l10n.ikev2AuthPsk,
                            icon: AppIcons.textKey,
                          ),
                        ],
                        value: _method,
                        onChanged: (method) => setState(() {
                          _method = method;
                          _secretError = null;
                          _localIdError = null;
                        }),
                      ),
                      if (_method == _Method.certificate)
                        AppListTile(
                          icon: AppIcons.file,
                          title: l10n.ikev2Bundle,
                          subtitle: _bundle == null
                              ? l10n.ikev2FileNone
                              : l10n.ikev2FileChosen,
                          trailing: AppButton(
                            label: l10n.ikev2Choose,
                            variant: AppButtonVariant.text,
                            onPressed: _busy
                                ? null
                                : () => unawaited(_pickBundle()),
                          ),
                          onTap: _busy ? null : () => unawaited(_pickBundle()),
                        ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          spacing.lg,
                          spacing.sm,
                          spacing.lg,
                          spacing.lg,
                        ),
                        child: _Fields(
                          children: [
                            ...switch (_method) {
                              _Method.certificate => [
                                AppTextField(
                                  controller: _bundlePassword,
                                  header: l10n.ikev2BundlePassword,
                                  obscureText: true,
                                  enabled: !_busy,
                                ),
                              ],
                              _Method.eap => [
                                AppTextField(
                                  controller: _eapUser,
                                  header: l10n.ikev2EapUser,
                                  literal: true,
                                  privacy: PrivacyCategory.secrets,
                                  enabled: !_busy,
                                ),
                                AppTextField(
                                  controller: _eapPassword,
                                  header: l10n.ikev2EapPassword,
                                  obscureText: true,
                                  enabled: !_busy,
                                ),
                              ],
                              _Method.psk => [
                                AppTextField(
                                  controller: _psk,
                                  header: l10n.ikev2Psk,
                                  obscureText: true,
                                  enabled: !_busy,
                                ),
                              ],
                            },
                            AppTextField(
                              controller: _localId,
                              header: l10n.ikev2LocalId,
                              helper: l10n.ikev2LocalIdHelper,
                              errorText: _localIdError,
                              monospace: true,
                              privacy: PrivacyCategory.secrets,
                              enabled: !_busy,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: spacing.xl),
          AppButton(
            label: _creating ? l10n.commonAdd : l10n.commonSave,
            icon: AppIcons.protocol,
            expand: true,
            loading: _busy,
            onPressed: _busy ? null : () => unawaited(_save()),
          ),
        ],
      ),
    );
  }

  void _seed(Map<String, Object?> client) {
    _host.text = readString(client, ConfigKeys.hostName) ?? '';
    _remoteId.text = readString(client, Ikev2Keys.remoteId) ?? '';
    _serverCa = readString(client, Ikev2Keys.serverCa);
    switch (readString(client, Ikev2Keys.auth)) {
      case Ikev2AuthNames.eap:
        _method = _Method.eap;
        _eapUser.text = readString(client, Ikev2Keys.eapUser) ?? '';
        _eapPassword.text = readString(client, Ikev2Keys.eapPassword) ?? '';
        _localId.text = readString(client, Ikev2Keys.localId) ?? '';
      case Ikev2AuthNames.psk:
        _method = _Method.psk;
        _psk.text = readString(client, Ikev2Keys.psk) ?? '';
        _localId.text = readString(client, Ikev2Keys.localId) ?? '';
      default:
        _method = _Method.certificate;
        _bundle = readString(client, ConfigKeys.cert);
        _bundlePassword.text = readString(client, ConfigKeys.password) ?? '';
        _localId.text =
            readString(client, Ikev2Keys.localId) ??
            readString(client, ConfigKeys.userName) ??
            '';
    }
  }

  Future<void> _pickBundle() async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final picked = await ref
        .read(fileExchangeProvider)
        .readFile(extensions: const ['p12', 'pfx']);
    if (!mounted) return;
    switch (picked) {
      case Success(:final value?):
        setState(() {
          _bundle = base64Encode(value);
          _secretError = null;
        });
      case Success():
        return;
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  Future<void> _pickServerCa() async {
    final l10n = AppLocalizations.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final picked = await ref
        .read(fileExchangeProvider)
        .readFile(extensions: const ['crt', 'cer', 'pem', 'der']);
    if (!mounted) return;
    switch (picked) {
      case Success(:final value?):
        final certificate = certificateBase64(value);
        setState(() {
          _serverCa = certificate;
          _caError = certificate == null ? l10n.ikev2CaUnreadable : null;
        });
      case Success():
        return;
      case Failure(:final failure):
        toasts.failure(failure, l10n);
    }
  }

  /// Null with the reason on screen.
  Ikev2ClientConfig? _collect(AppLocalizations l10n) {
    final host = _host.text.trim();
    final localId = _localId.text.trim();
    final remoteId = _remoteId.text.trim();
    final Ikev2Auth? auth = switch (_method) {
      _Method.certificate => switch (_bundle) {
        final String bundle => Ikev2CertificateAuth(
          bundle: bundle,
          password: _bundlePassword.text,
        ),
        null => null,
      },
      _Method.eap =>
        _eapUser.text.trim().isEmpty || _eapPassword.text.isEmpty
            ? null
            : Ikev2EapAuth(
                userName: _eapUser.text.trim(),
                password: _eapPassword.text,
              ),
      _Method.psk => _psk.text.isEmpty ? null : Ikev2PskAuth(_psk.text),
    };
    setState(() {
      _hostError = host.isEmpty ? l10n.ikev2HostMissing : null;
      _secretError = auth == null ? l10n.ikev2SecretMissing : null;
      _localIdError = _method == _Method.psk && localId.isEmpty
          ? l10n.ikev2LocalIdMissing
          : null;
    });
    if (host.isEmpty || auth == null || _localIdError != null) return null;
    return Ikev2ClientConfig(
      hostName: host,
      auth: auth,
      localId: localId.isEmpty ? null : localId,
      remoteId: remoteId.isEmpty ? null : remoteId,
      serverCa: _serverCa,
    );
  }

  /// The system opens the certificates the same way at connect, so a wrong
  /// password is reported here.
  Future<bool> _opens(Ikev2ClientConfig config, AppLocalizations l10n) async {
    final certificate = config.auth;
    final Ikev2Check? check;
    try {
      check = await ref
          .read(systemChannelProvider)
          .checkIkev2(
            bundle: certificate is Ikev2CertificateAuth
                ? certificate.bundle
                : null,
            bundlePassword: certificate is Ikev2CertificateAuth
                ? certificate.password
                : '',
            serverCa: config.serverCa,
          );
    } on PlatformFailure {
      return true;
    }
    if (!mounted) return false;
    final problem = switch (check) {
      Ikev2Check.wrongPassword => l10n.ikev2BundleWrongPassword,
      Ikev2Check.notRsa => l10n.ikev2BundleNotRsa,
      Ikev2Check.unreadable => l10n.ikev2BundleUnreadable,
      Ikev2Check.ok || Ikev2Check.caUnreadable || null => null,
    };
    setState(() {
      _secretError = problem;
      _caError = check == Ikev2Check.caUnreadable
          ? l10n.ikev2CaUnreadable
          : null;
    });
    return problem == null && check != Ikev2Check.caUnreadable;
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final config = _collect(l10n);
    if (config == null) return;
    setState(() => _busy = true);
    try {
      if (!await _opens(config, l10n) || !mounted) return;
      final toasts = ref.read(toastQueueProvider.notifier);
      final router = GoRouter.of(context);
      final servers = ref.read(serversControllerProvider.notifier);
      final held = _creating
          ? null
          : ref.read(
              tunnelContainerProvider(widget.serverId, widget.containerName),
            );
      final client = encodeIkev2Client(config);
      final Result<void> saved;
      final Server server;
      if (held == null) {
        final name = _name.text.trim();
        server = decodeServer(
          id: newServerId(),
          json: ikev2ServerJson(client, name: name.isEmpty ? null : name),
        );
        saved = await servers.add(
          server,
          activate: ref.read(connectionStateControllerProvider).isDown,
        );
      } else {
        final container = held.container;
        server = held.server.withContainer(
          container.copyWith(
            protocolConfig: Ikev2ProtocolConfig(
              server: container.protocolConfig.server,
              client: <String, Object?>{
                for (final entry in container.protocolConfig.client.entries)
                  if (!_ownKeys.contains(entry.key)) entry.key: entry.value,
                ...client,
              },
              clientConfig: config,
            ),
          ),
        );
        saved = await servers.replace(server);
      }
      if (!mounted) return;
      switch (saved) {
        case Success() when held == null:
          announceAddedServer(context, ref, server);
          router.go(AppRoutes.home);
        case Success():
          toasts.success(l10n.protocolSaved);
          unawaited(Navigator.of(context).maybePop());
        case Failure(:final failure):
          toasts.failure(failure, l10n);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _Fields extends StatelessWidget {
  const _Fields({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: context.spacing.md,
    children: children,
  );
}
