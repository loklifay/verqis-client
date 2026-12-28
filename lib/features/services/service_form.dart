import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/service_settings.dart';
import '../../domain/service/service_container.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_expandable_section.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_text_field.dart';
import '../settings/privacy_providers.dart';

/// A form of groups. The Telegram proxies carry too many settings to show at
/// once, so what is seldom changed folds under «Advanced».
class ServiceForm extends StatefulWidget {
  const ServiceForm({
    required this.service,
    required this.settings,
    required this.onChanged,
    this.readOnly = false,
    super.key,
  });

  final ServiceContainer service;
  final Map<String, Object?> settings;
  final void Function(String key, Object? value) onChanged;
  final bool readOnly;

  @override
  State<ServiceForm> createState() => _ServiceFormState();
}

class _ServiceFormState extends State<ServiceForm> {
  final Map<String, TextEditingController> _controllers =
      <String, TextEditingController>{};
  bool _advanced = false;

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(String key, String initial) =>
      _controllers[key] ??= TextEditingController(text: initial);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final groups = switch (widget.service) {
      ServiceContainer.sftp => [_credentials(l10n, ServiceDefaults.sftpPort)],
      ServiceContainer.socks5Proxy => [
        _credentials(l10n, ServiceDefaults.socks5Port),
      ],
      ServiceContainer.torWebsite => [
        if (serviceSetting(widget.settings, ServiceSettingKeys.site).isEmpty)
          AppHint(title: l10n.serviceOnionPending),
      ],
      ServiceContainer.mtProxy => _telegram(l10n, isTelemt: false),
      ServiceContainer.telemt => _telegram(l10n, isTelemt: true),
      ServiceContainer.tProxy => _tProxy(l10n),
      ServiceContainer.amneziaDns => const <Widget>[],
    };
    return _Groups(children: groups);
  }

  Widget _credentials(AppLocalizations l10n, String defaultPort) => AppSection(
    label: l10n.serviceSectionBasics,
    child: _FieldCard(
      children: [
        _text(
          key: ConfigKeys.port,
          label: l10n.serviceFieldPort,
          value: servicePort(widget.settings, defaultPort),
          digitsOnly: true,
        ),
        _text(
          key: ConfigKeys.userName,
          label: l10n.serviceFieldUser,
          value: serviceSetting(widget.settings, ConfigKeys.userName),
        ),
        _text(
          key: ConfigKeys.password,
          label: l10n.serviceFieldPassword,
          value: serviceSetting(widget.settings, ConfigKeys.password),
          privacy: PrivacyCategory.secrets,
          helper: l10n.serviceCredentialsHint,
        ),
      ],
    ),
  );

  /// No port field: ACME answers on 80 and the proxy link names no port.
  List<Widget> _tProxy(AppLocalizations l10n) {
    final hostname = serviceSetting(
      widget.settings,
      ServiceSettingKeys.tProxyHostname,
    );
    final email = serviceSetting(
      widget.settings,
      ServiceSettingKeys.tProxyAcmeEmail,
    );
    final workers = serviceSetting(
      widget.settings,
      ServiceSettingKeys.tProxyWorkers,
    );
    return [
      AppSection(
        label: l10n.serviceSectionBasics,
        child: _FieldCard(
          children: [
            _text(
              key: ServiceSettingKeys.tProxyHostname,
              label: l10n.serviceFieldDomain,
              value: hostname,
              helper: l10n.serviceDomainHint,
              error: _isHostnameWrong(hostname)
                  ? l10n.serviceDomainInvalid
                  : null,
              privacy: PrivacyCategory.addresses,
              keyboardType: TextInputType.url,
              normalize: (text) => text.trim().toLowerCase(),
            ),
            _text(
              key: ServiceSettingKeys.tProxyAcmeEmail,
              label: l10n.serviceFieldAcmeEmail,
              value: email,
              helper: l10n.serviceAcmeEmailHint,
              error: _isEmailWrong(email) ? l10n.serviceAcmeEmailInvalid : null,
              privacy: PrivacyCategory.addresses,
              keyboardType: TextInputType.emailAddress,
              normalize: (text) => text.trim(),
            ),
            _text(
              key: ServiceSettingKeys.tProxySecret,
              label: l10n.serviceFieldSecret,
              value: serviceSetting(
                widget.settings,
                ServiceSettingKeys.tProxySecret,
              ),
              privacy: PrivacyCategory.secrets,
              monospace: true,
              helper: l10n.serviceSecretHint,
            ),
          ],
        ),
      ),
      AppSection(
        label: l10n.serviceFieldCarrier,
        footnote: AppHint(title: l10n.serviceCarrierHint),
        child: AppCard(
          padding: EdgeInsets.zero,
          child: AppChoiceList<String>(
            value: serviceSetting(
              widget.settings,
              ServiceSettingKeys.tProxyCarrierMode,
            ),
            choices: <AppChoice<String>>[
              for (final mode in ServiceDefaults.tProxyCarrierModes)
                AppChoice<String>(
                  value: mode,
                  title: _carrierLabel(mode, l10n),
                ),
            ],
            onChanged: widget.readOnly
                ? null
                : (value) => widget.onChanged(
                    ServiceSettingKeys.tProxyCarrierMode,
                    value,
                  ),
          ),
        ),
      ),
      AppSection(
        label: l10n.commonAdvanced,
        child: _FieldCard(
          children: [
            _text(
              key: ServiceSettingKeys.tProxyWorkers,
              label: l10n.serviceFieldWorkers,
              value: workers,
              digitsOnly: true,
              helper: l10n.serviceTProxyWorkersHint(
                ServiceDefaults.tProxyMaxWorkers,
              ),
              error: workers.isEmpty || isTProxyWorkers(workers)
                  ? null
                  : l10n.serviceTProxyWorkersHint(
                      ServiceDefaults.tProxyMaxWorkers,
                    ),
            ),
          ],
        ),
      ),
    ];
  }

  static String _carrierLabel(String mode, AppLocalizations l10n) =>
      switch (mode) {
        'https-lanes' => l10n.serviceCarrierHttpsLanes,
        'websocket' => l10n.serviceCarrierWebsocket,
        'websocket-lanes' => l10n.serviceCarrierWebsocketLanes,
        _ => l10n.serviceCarrierHttps,
      };

  List<Widget> _telegram(AppLocalizations l10n, {required bool isTelemt}) {
    final keys = _TelegramKeys(isTelemt: isTelemt);
    final transport = transportModeOf(widget.settings, keys.transportMode);
    return [
      _basics(l10n, keys, isTelemt: isTelemt),
      _transport(l10n, keys, transport, isTelemt: isTelemt),
      AppExpandableSection(
        id: 'advanced',
        icon: AppIcons.settings,
        title: l10n.commonAdvanced,
        subtitle: _isDefault(keys) ? l10n.commonDefaults : l10n.commonChanged,
        expanded: _advanced,
        detached: true,
        onToggle: (_) => setState(() => _advanced = !_advanced),
        child: _Groups(
          children: _advancedGroups(l10n, keys, isTelemt: isTelemt),
        ),
      ),
    ];
  }

  /// Telemt's middle proxy stands by the tag, which it is needed for.
  Widget _basics(
    AppLocalizations l10n,
    _TelegramKeys keys, {
    required bool isTelemt,
  }) {
    final fields = _FieldCard(
      children: [
        _text(
          key: ConfigKeys.port,
          label: l10n.serviceFieldPort,
          value: servicePort(widget.settings, ServiceDefaults.telegramPort),
          digitsOnly: true,
        ),
        _text(
          key: keys.secret,
          label: l10n.serviceFieldSecret,
          value: serviceSetting(widget.settings, keys.secret),
          privacy: PrivacyCategory.secrets,
          monospace: true,
          helper: l10n.serviceSecretHint,
        ),
        _text(
          key: keys.tag,
          label: l10n.serviceFieldTag,
          value: serviceSetting(widget.settings, keys.tag),
          monospace: true,
          helper: l10n.serviceTagHint,
        ),
        _text(
          key: keys.publicHost,
          label: l10n.serviceFieldPublicHost,
          value: serviceSetting(widget.settings, keys.publicHost),
          helper: l10n.servicePublicHostHint,
          privacy: PrivacyCategory.names,
        ),
        if (isTelemt)
          _text(
            key: ServiceSettingKeys.telemtUserName,
            label: l10n.serviceFieldUser,
            value: serviceSetting(
              widget.settings,
              ServiceSettingKeys.telemtUserName,
            ),
          ),
      ],
    );
    return AppSection(
      label: l10n.serviceSectionBasics,
      child: !isTelemt
          ? fields
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                fields,
                SizedBox(height: context.spacing.sm),
                AppCard(
                  padding: EdgeInsets.zero,
                  child: AppSwitchTile(
                    title: l10n.serviceFieldMiddleProxy,
                    subtitle: l10n.serviceFieldMiddleProxyMessage,
                    value: serviceFlag(
                      widget.settings,
                      ServiceSettingKeys.telemtUseMiddleProxy,
                    ),
                    onChanged: widget.readOnly
                        ? null
                        : (value) => widget.onChanged(
                            ServiceSettingKeys.telemtUseMiddleProxy,
                            value,
                          ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _transport(
    AppLocalizations l10n,
    _TelegramKeys keys,
    String transport, {
    required bool isTelemt,
  }) => AppSection(
    label: l10n.commonTransport,
    footnote: AppHint(title: l10n.serviceTransportHint),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppCard(
          padding: EdgeInsets.zero,
          child: AppChoiceTiles<String>(
            value: transport,
            choices: <AppChoice<String>>[
              AppChoice<String>(
                value: ServiceDefaults.transportModeStandard,
                title: l10n.serviceTransportStandard,
              ),
              AppChoice<String>(
                value: ServiceDefaults.transportModeFakeTls,
                title: l10n.serviceTransportFakeTls,
                description: l10n.serviceTransportFakeTlsMessage,
              ),
            ],
            onChanged: widget.readOnly
                ? null
                : (value) => widget.onChanged(keys.transportMode, value),
          ),
        ),
        if (transport == ServiceDefaults.transportModeFakeTls) ...[
          SizedBox(height: context.spacing.sm),
          _FieldCard(
            children: [
              _text(
                key: keys.tlsDomain,
                label: l10n.serviceFieldTlsDomain,
                value: serviceSetting(widget.settings, keys.tlsDomain),
              ),
            ],
          ),
        ],
        if (isTelemt) ...[
          SizedBox(height: context.spacing.sm),
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                AppSwitchTile(
                  title: l10n.serviceFieldMask,
                  subtitle: l10n.serviceFieldMaskMessage,
                  value: serviceFlag(
                    widget.settings,
                    ServiceSettingKeys.telemtMaskEnabled,
                  ),
                  onChanged: widget.readOnly
                      ? null
                      : (value) => widget.onChanged(
                          ServiceSettingKeys.telemtMaskEnabled,
                          value,
                        ),
                ),
                AppSwitchTile(
                  title: l10n.serviceFieldTlsEmulation,
                  value: serviceFlag(
                    widget.settings,
                    ServiceSettingKeys.telemtTlsEmulation,
                  ),
                  onChanged: widget.readOnly
                      ? null
                      : (value) => widget.onChanged(
                          ServiceSettingKeys.telemtTlsEmulation,
                          value,
                        ),
                ),
              ],
            ),
          ),
        ],
      ],
    ),
  );

  List<Widget> _advancedGroups(
    AppLocalizations l10n,
    _TelegramKeys keys, {
    required bool isTelemt,
  }) {
    final natEnabled = serviceFlag(widget.settings, keys.natEnabled);
    final manualWorkers =
        serviceSetting(
          widget.settings,
          ServiceSettingKeys.mtProxyWorkersMode,
        ) ==
        ServiceDefaults.workersModeManual;
    return [
      AppSection(
        label: l10n.serviceAdvancedSecrets,
        child: _FieldCard(
          children: [
            _text(
              key: keys.additionalSecrets,
              label: l10n.serviceFieldAdditionalSecrets,
              value: serviceSetting(widget.settings, keys.additionalSecrets),
              monospace: true,
              helper: l10n.serviceAdditionalSecretsHint,
            ),
          ],
        ),
      ),
      if (!isTelemt)
        AppSection(
          label: l10n.serviceAdvancedWorkers,
          footnote: AppHint(title: l10n.serviceWorkersHint),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AppCard(
                padding: EdgeInsets.zero,
                child: AppChoiceTiles<String>(
                  value: serviceSetting(
                    widget.settings,
                    ServiceSettingKeys.mtProxyWorkersMode,
                  ),
                  choices: <AppChoice<String>>[
                    AppChoice<String>(
                      value: ServiceDefaults.workersModeAuto,
                      title: l10n.serviceWorkersAuto,
                      description: mtProxyWorkerCount(widget.settings),
                    ),
                    AppChoice<String>(
                      value: ServiceDefaults.workersModeManual,
                      title: l10n.serviceWorkersManual,
                    ),
                  ],
                  onChanged: widget.readOnly
                      ? null
                      : (value) => widget.onChanged(
                          ServiceSettingKeys.mtProxyWorkersMode,
                          value,
                        ),
                ),
              ),
              if (manualWorkers) ...[
                SizedBox(height: context.spacing.sm),
                _FieldCard(
                  children: [
                    _text(
                      key: ServiceSettingKeys.mtProxyWorkers,
                      label: l10n.serviceFieldWorkers,
                      value: serviceSetting(
                        widget.settings,
                        ServiceSettingKeys.mtProxyWorkers,
                      ),
                      digitsOnly: true,
                      helper: l10n.serviceWorkersCap(
                        ServiceDefaults.mtProxyMaxWorkers,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      AppSection(
        label: l10n.serviceAdvancedNat,
        footnote: AppHint(title: l10n.serviceNatHint),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AppCard(
              padding: EdgeInsets.zero,
              child: AppSwitchTile(
                title: l10n.serviceFieldNat,
                value: natEnabled,
                onChanged: widget.readOnly
                    ? null
                    : (value) => widget.onChanged(keys.natEnabled, value),
              ),
            ),
            if (natEnabled) ...[
              SizedBox(height: context.spacing.sm),
              _FieldCard(
                children: [
                  _text(
                    key: keys.natInternalIp,
                    label: l10n.serviceFieldNatInternal,
                    value: serviceSetting(widget.settings, keys.natInternalIp),
                    privacy: PrivacyCategory.names,
                  ),
                  _text(
                    key: keys.natExternalIp,
                    label: l10n.serviceFieldNatExternal,
                    value: serviceSetting(widget.settings, keys.natExternalIp),
                    privacy: PrivacyCategory.names,
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    ];
  }

  bool _isDefault(_TelegramKeys keys) =>
      !keys.advanced.any(widget.settings.containsKey);

  Widget _text({
    required String key,
    required String label,
    required String value,
    String? helper,
    String? error,
    bool digitsOnly = false,
    bool monospace = false,
    PrivacyCategory? privacy,
    TextInputType? keyboardType,
    String Function(String text)? normalize,
  }) => AppTextField(
    header: label,
    helper: helper,
    errorText: error,
    controller: _controllerFor(key, value),
    enabled: !widget.readOnly,
    monospace: monospace,
    privacy: privacy,
    keyboardType: digitsOnly ? TextInputType.number : keyboardType,
    inputFormatters: digitsOnly
        ? <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly]
        : null,
    onChanged: (text) => widget.onChanged(key, normalize?.call(text) ?? text),
  );
}

class _FieldCard extends StatelessWidget {
  const _FieldCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => AppCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: context.spacing.md,
      children: children,
    ),
  );
}

class _Groups extends StatelessWidget {
  const _Groups({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: context.spacing.lg,
    children: children,
  );
}

/// A name still being typed is not called wrong.
bool _isHostnameWrong(String hostname) =>
    hostname.contains('.') &&
    !hostname.endsWith('.') &&
    !hostname.endsWith('-') &&
    !isTProxyHostname(hostname);

bool _isEmailWrong(String email) {
  final at = email.indexOf('@');
  if (at < 0 || !email.substring(at + 1).contains('.')) return false;
  if (RegExp(r'[.@+_-]$').hasMatch(email)) return false;
  return !isAcmeEmail(email);
}

final class _TelegramKeys {
  const _TelegramKeys({required this.isTelemt});

  final bool isTelemt;

  String get secret => isTelemt
      ? ServiceSettingKeys.telemtSecret
      : ServiceSettingKeys.mtProxySecret;
  String get tag =>
      isTelemt ? ServiceSettingKeys.telemtTag : ServiceSettingKeys.mtProxyTag;
  String get publicHost => isTelemt
      ? ServiceSettingKeys.telemtPublicHost
      : ServiceSettingKeys.mtProxyPublicHost;
  String get transportMode => isTelemt
      ? ServiceSettingKeys.telemtTransportMode
      : ServiceSettingKeys.mtProxyTransportMode;
  String get tlsDomain => isTelemt
      ? ServiceSettingKeys.telemtTlsDomain
      : ServiceSettingKeys.mtProxyTlsDomain;
  String get additionalSecrets => isTelemt
      ? ServiceSettingKeys.telemtAdditionalSecrets
      : ServiceSettingKeys.mtProxyAdditionalSecrets;
  String get natEnabled => isTelemt
      ? ServiceSettingKeys.telemtNatEnabled
      : ServiceSettingKeys.mtProxyNatEnabled;
  String get natInternalIp => isTelemt
      ? ServiceSettingKeys.telemtNatInternalIp
      : ServiceSettingKeys.mtProxyNatInternalIp;
  String get natExternalIp => isTelemt
      ? ServiceSettingKeys.telemtNatExternalIp
      : ServiceSettingKeys.mtProxyNatExternalIp;

  /// What «Advanced» holds, so its row can say whether anything was changed.
  List<String> get advanced => [
    additionalSecrets,
    natEnabled,
    natInternalIp,
    natExternalIp,
    if (!isTelemt) ...[
      ServiceSettingKeys.mtProxyWorkersMode,
      ServiceSettingKeys.mtProxyWorkers,
    ],
  ];
}

List<(String, String)> telegramLinksOf(
  ServiceContainer service,
  Map<String, Object?> settings,
) {
  final keys = switch (service) {
    ServiceContainer.mtProxy => (
      tg: ServiceSettingKeys.mtProxyTgLink,
      tme: ServiceSettingKeys.mtProxyTmeLink,
    ),
    ServiceContainer.telemt => (
      tg: ServiceSettingKeys.telemtTgLink,
      tme: ServiceSettingKeys.telemtTmeLink,
    ),
    ServiceContainer.tProxy => (
      tg: ServiceSettingKeys.tProxyTgLink,
      tme: ServiceSettingKeys.tProxyTmeLink,
    ),
    ServiceContainer.sftp ||
    ServiceContainer.socks5Proxy ||
    ServiceContainer.torWebsite ||
    ServiceContainer.amneziaDns => null,
  };
  if (keys == null) return const [];
  return [
    if (serviceSetting(settings, keys.tg) case final String link
        when link.isNotEmpty)
      ('tg://', link),
    if (serviceSetting(settings, keys.tme) case final String link
        when link.isNotEmpty)
      ('telegram.me', link),
  ];
}
