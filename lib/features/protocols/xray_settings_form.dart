import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/config/xray_settings.dart';
import '../../data/install/xray_own_site.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/limit_text.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_expandable_section.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';

/// The owner's site on the server: [state] is null until the server was read.
typedef XrayOwnSiteBlock = ({
  XrayOwnSiteState? state,
  bool busy,
  VoidCallback onChoosePages,
  VoidCallback onClearPages,
});

/// Shared by the wizard and the settings screen so the two cannot drift.
class XraySettingsForm extends StatefulWidget {
  const XraySettingsForm({
    required this.settings,
    required this.onChanged,
    this.errors = const <String, String>{},
    this.readOnly = false,
    this.fingerprint,
    this.ownSite,
    super.key,
  });

  /// Read through [xraySetting]: an absent key is the original's default.
  final Map<String, Object?> settings;

  /// An empty value means «back to the default», stored as an absent key.
  final void Function(String key, Object? value) onChanged;

  /// The form does not validate itself: validity depends on where it is used.
  final Map<String, String> errors;

  final bool readOnly;

  /// The greeting of the issued document, chosen here even when [readOnly].
  /// Without it the fingerprint is one more setting.
  final ({String value, ValueChanged<String> onChanged})? fingerprint;

  /// Null where no server is at hand yet, which leaves the borrowed site only.
  final XrayOwnSiteBlock? ownSite;

  @override
  State<XraySettingsForm> createState() => _XraySettingsFormState();
}

class _XraySettingsFormState extends State<XraySettingsForm> {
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

  TextEditingController _controllerFor(String key) => _controllers[key] ??=
      TextEditingController(text: xraySetting(widget.settings, key));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final transport = xrayTransportOf(widget.settings);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _security(l10n),
        SizedBox(height: spacing.lg),
        _transport(l10n, transport),
        SizedBox(height: spacing.lg),
        AppExpandableSection(
          id: 'advanced',
          icon: AppIcons.settings,
          title: l10n.commonAdvanced,
          subtitle: _isDefault() ? l10n.commonDefaults : l10n.commonChanged,
          expanded: _advanced,
          onToggle: (_) => setState(() => _advanced = !_advanced),
          child: _advancedFields(l10n, transport),
        ),
      ],
    );
  }

  bool _isDefault() => !_advancedKeys.any(widget.settings.containsKey);

  Widget _security(AppLocalizations l10n) {
    final security = xraySecurityOf(widget.settings);
    final own =
        security == 'reality' &&
        xrayFlag(widget.settings, XraySettingKeys.ownSite);
    final site = security == 'reality' ? widget.ownSite : null;
    final notes = [
      if (xrayOwnSiteProblem(widget.settings) == XrayOwnSiteProblem.port)
        AppBanner(kind: AppMessageKind.warning, message: l10n.xrayOwnSitePort)
      else if (own)
        AppHint(title: l10n.xrayOwnSiteHint, text: l10n.xrayOwnSiteHintDetails),
      if (xraySiteAndSniDiffer(widget.settings))
        AppBanner(
          kind: AppMessageKind.warning,
          message: l10n.xraySiteSniDiffer,
        ),
      if (xrayWantsVlessEncryption(widget.settings))
        AppBanner(
          kind: AppMessageKind.warning,
          message: l10n.xrayVlessEncryptionNote,
        ),
    ];
    return AppSection(
      label: l10n.xraySectionSecurity,
      footnote: notes.isEmpty ? null : _Spaced(children: notes),
      child: AppCard(
        child: _Spaced(
          children: [
            _choice(
              key: XraySettingKeys.security,
              label: l10n.xraySecurity,
              options: const ['reality', 'tls', 'none'],
            ),
            if (xrayFlowOf(widget.settings).isNotEmpty || security != 'none')
              _choice(
                key: XraySettingKeys.flow,
                label: l10n.xrayFlow,
                current: xrayFlowSetting(widget.settings),
                options: const [XrayDefaults.flow, XrayDefaults.flowUdp443, ''],
              ),
            _choice(
              key: XraySettingKeys.fingerprint,
              label: l10n.xrayFingerprint,
              options: XrayDefaults.fingerprints,
              current: widget.fingerprint?.value,
              onSelected: widget.fingerprint?.onChanged,
              hint: widget.fingerprint == null
                  ? null
                  : l10n.xrayFingerprintLocal,
            ),
            if (site != null)
              AppChoiceTiles<bool>(
                flush: true,
                value: own,
                onChanged: widget.readOnly
                    ? null
                    : (value) =>
                          widget.onChanged(XraySettingKeys.ownSite, value),
                choices: [
                  AppChoice(
                    value: false,
                    title: l10n.xrayBorrowedSite,
                    icon: AppIcons.site,
                  ),
                  AppChoice(
                    value: true,
                    title: l10n.xrayOwnSite,
                    icon: AppIcons.server,
                  ),
                ],
              ),
            if (own) ...[
              _text(
                key: XraySettingKeys.ownSiteDomain,
                label: l10n.serviceFieldDomain,
                monospace: true,
              ),
              if (site != null)
                _OwnSiteRows(site: site, readOnly: widget.readOnly),
            ] else ...[
              _text(
                key: XraySettingKeys.site,
                label: l10n.xraySite,
                monospace: true,
              ),
              _text(
                key: XraySettingKeys.sni,
                label: l10n.xraySni,
                monospace: true,
              ),
            ],
            if (security == 'tls')
              _text(
                key: XraySettingKeys.alpn,
                label: l10n.xrayAlpn,
                monospace: true,
              ),
            _Rows(
              children: [
                if (security == 'reality')
                  _toggleTile(
                    key: XraySettingKeys.mldsa65,
                    title: l10n.xrayMldsa65,
                    subtitle: l10n.xrayMldsa65Subtitle,
                  ),
                _toggleTile(
                  key: XraySettingKeys.vlessEncryption,
                  title: l10n.xrayVlessEncryption,
                  subtitle: l10n.xrayVlessEncryptionSubtitle,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _transport(AppLocalizations l10n, String transport) => AppSection(
    label: l10n.commonTransport,
    footnote:
        transport == 'mkcp' &&
            xraySetting(widget.settings, XraySettingKeys.security) == 'reality'
        ? AppBanner(
            kind: AppMessageKind.warning,
            message: l10n.xrayMkcpNoReality,
          )
        : null,
    child: AppCard(
      child: _Spaced(
        children: [
          _choice(
            key: XraySettingKeys.transport,
            options: const ['raw', 'xhttp', 'mkcp'],
          ),
          if (transport == 'xhttp') ...[
            _choice(
              key: XraySettingKeys.xhttpMode,
              label: l10n.xrayXhttpMode,
              options: const ['Auto', 'Packet-up', 'Stream-up', 'Stream-one'],
            ),
            _text(
              key: XraySettingKeys.xhttpHost,
              label: l10n.xrayXhttpHost,
              monospace: true,
            ),
            _text(
              key: XraySettingKeys.xhttpPath,
              label: l10n.xrayXhttpPath,
              monospace: true,
            ),
            _choice(
              key: XraySettingKeys.xhttpUplinkMethod,
              label: l10n.xrayXhttpMethod,
              options: const ['POST', 'PUT', 'PATCH', 'OPTIONS'],
            ),
            _Rows(
              children: [
                _toggleTile(
                  key: XraySettingKeys.xhttpDisableGrpc,
                  title: l10n.xrayXhttpNoGrpc,
                ),
                _toggleTile(
                  key: XraySettingKeys.xhttpDisableSse,
                  title: l10n.xrayXhttpNoSse,
                ),
                _toggleTile(
                  key: XraySettingKeys.xhttpWideWindows,
                  title: l10n.xrayXhttpWideWindows,
                  subtitle: l10n.xrayXhttpWideWindowsSubtitle,
                ),
              ],
            ),
          ],
          if (transport == 'mkcp')
            for (final key in const [
              XraySettingKeys.mkcpMtu,
              XraySettingKeys.mkcpTti,
              XraySettingKeys.mkcpUplinkCapacity,
              XraySettingKeys.mkcpDownlinkCapacity,
              XraySettingKeys.mkcpCwndMultiplier,
              XraySettingKeys.mkcpMaxSendingWindow,
            ])
              _text(key: key, label: _plainLabel(key), number: true),
        ],
      ),
    ),
  );

  /// Labelled with xray-core's own keys, to match its documentation.
  Widget _advancedFields(AppLocalizations l10n, String transport) {
    if (transport != 'xhttp') {
      return AppHint(title: l10n.xrayAdvancedXhttpOnly);
    }
    final spacing = context.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSection(
          label: l10n.xrayAdvancedSession,
          child: _Spaced(
            children: [
              _choice(
                key: XraySettingKeys.xhttpSessionPlacement,
                label: 'sessionIDPlacement',
                options: const ['Path', 'Header', 'Cookie', 'None'],
              ),
              _text(
                key: XraySettingKeys.xhttpSessionKey,
                label: 'sessionIDKey',
              ),
              _choice(
                key: XraySettingKeys.xhttpSeqPlacement,
                label: 'seqPlacement',
                options: const ['Path', 'Header', 'Cookie', 'None'],
              ),
              _text(key: XraySettingKeys.xhttpSeqKey, label: 'seqKey'),
              _choice(
                key: XraySettingKeys.xhttpUplinkDataPlacement,
                label: 'uplinkDataPlacement',
                options: const ['Body', 'Query', 'Auto'],
              ),
              _text(
                key: XraySettingKeys.xhttpUplinkDataKey,
                label: 'uplinkDataKey',
              ),
            ],
          ),
        ),
        SizedBox(height: spacing.xl),
        AppSection(
          label: l10n.xrayAdvancedShaping,
          child: _Spaced(
            children: [
              _text(
                key: XraySettingKeys.xhttpUplinkChunkSize,
                label: 'uplinkChunkSize',
                number: true,
              ),
              _text(
                key: XraySettingKeys.xhttpScMaxBufferedPosts,
                label: 'scMaxBufferedPosts',
                number: true,
              ),
              _range(
                label: 'scMaxEachPostBytes',
                minKey: XraySettingKeys.xhttpScMaxEachPostBytesMin,
                maxKey: XraySettingKeys.xhttpScMaxEachPostBytesMax,
              ),
              _range(
                label: 'scMinPostsIntervalMs',
                minKey: XraySettingKeys.xhttpScMinPostsIntervalMsMin,
                maxKey: XraySettingKeys.xhttpScMinPostsIntervalMsMax,
              ),
              _range(
                label: 'scStreamUpServerSecs',
                minKey: XraySettingKeys.xhttpScStreamUpServerSecsMin,
                maxKey: XraySettingKeys.xhttpScStreamUpServerSecsMax,
              ),
            ],
          ),
        ),
        SizedBox(height: spacing.xl),
        AppSection(
          label: l10n.xrayAdvancedPadding,
          child: _Spaced(
            children: [
              _toggleTile(
                key: XraySettingKeys.xPaddingObfsMode,
                title: 'xPaddingObfsMode',
              ),
              if (xrayFlag(
                widget.settings,
                XraySettingKeys.xPaddingObfsMode,
              )) ...[
                _range(
                  label: 'xPaddingBytes',
                  minKey: XraySettingKeys.xPaddingBytesMin,
                  maxKey: XraySettingKeys.xPaddingBytesMax,
                ),
                _text(key: XraySettingKeys.xPaddingKey, label: 'xPaddingKey'),
                _text(
                  key: XraySettingKeys.xPaddingHeader,
                  label: 'xPaddingHeader',
                ),
                _choice(
                  key: XraySettingKeys.xPaddingPlacement,
                  label: 'xPaddingPlacement',
                  options: const ['Cookie', 'Header', 'Query', 'Body'],
                ),
                _choice(
                  key: XraySettingKeys.xPaddingMethod,
                  label: 'xPaddingMethod',
                  options: const ['Repeat-x', 'Tokenish'],
                ),
              ],
            ],
          ),
        ),
        SizedBox(height: spacing.xl),
        AppSection(
          label: l10n.xrayAdvancedXmux,
          child: _Spaced(
            children: [
              _toggleTile(key: XraySettingKeys.xmuxEnabled, title: 'xmux'),
              if (xrayFlag(widget.settings, XraySettingKeys.xmuxEnabled)) ...[
                _range(
                  label: 'maxConcurrency',
                  minKey: XraySettingKeys.xmuxMaxConcurrencyMin,
                  maxKey: XraySettingKeys.xmuxMaxConcurrencyMax,
                ),
                _range(
                  label: 'maxConnections',
                  minKey: XraySettingKeys.xmuxMaxConnectionsMin,
                  maxKey: XraySettingKeys.xmuxMaxConnectionsMax,
                ),
                if (xrayXmuxConflict(widget.settings))
                  AppBanner(
                    kind: AppMessageKind.warning,
                    message: l10n.xrayXmuxBothLimits,
                  ),
                _range(
                  label: 'cMaxReuseTimes',
                  minKey: XraySettingKeys.xmuxCMaxReuseTimesMin,
                  maxKey: XraySettingKeys.xmuxCMaxReuseTimesMax,
                ),
                _range(
                  label: 'hMaxRequestTimes',
                  minKey: XraySettingKeys.xmuxHMaxRequestTimesMin,
                  maxKey: XraySettingKeys.xmuxHMaxRequestTimesMax,
                ),
                _range(
                  label: 'hMaxReusableSecs',
                  minKey: XraySettingKeys.xmuxHMaxReusableSecsMin,
                  maxKey: XraySettingKeys.xmuxHMaxReusableSecsMax,
                ),
                _text(
                  key: XraySettingKeys.xmuxHKeepAlivePeriod,
                  label: 'hKeepAlivePeriod',
                  number: true,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _text({
    required String key,
    required String label,
    bool monospace = false,
    bool number = false,
  }) => AppTextField(
    controller: _controllerFor(key),
    header: label,
    hint: XrayDefaults.byKey[key],
    errorText: widget.errors[key],
    monospace: monospace,
    enabled: !widget.readOnly,
    keyboardType: number ? TextInputType.number : null,
    inputFormatters: number
        ? <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly]
        : null,
    onChanged: (value) => widget.onChanged(key, value.trim()),
  );

  Widget _range({
    required String label,
    required String minKey,
    required String maxKey,
  }) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: AppTextField(
          controller: _controllerFor(minKey),
          header: label,
          hint: XrayDefaults.byKey[minKey],
          enabled: !widget.readOnly,
          keyboardType: TextInputType.number,
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.digitsOnly,
          ],
          onChanged: (value) => widget.onChanged(minKey, value.trim()),
        ),
      ),
      SizedBox(width: context.spacing.sm),
      Expanded(
        child: AppTextField(
          controller: _controllerFor(maxKey),
          header: '—',
          hint: XrayDefaults.byKey[maxKey],
          enabled: !widget.readOnly,
          keyboardType: TextInputType.number,
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.digitsOnly,
          ],
          onChanged: (value) => widget.onChanged(maxKey, value.trim()),
        ),
      ),
    ],
  );

  /// Rows: the options are bare names without a picture.
  Widget _choice({
    required String key,
    required List<String> options,
    String? label,
    String? current,
    ValueChanged<String>? onSelected,
    String? hint,
  }) {
    final value = current ?? xraySetting(widget.settings, key);
    // A value not offered, such as an imported `ws`, is kept as its own option.
    final offered = options.contains(value)
        ? options
        : <String>[...options, value];
    final choices = <AppChoice<String>>[
      for (final option in offered)
        AppChoice<String>(value: option, title: option.isEmpty ? '—' : option),
    ];
    final onChanged =
        onSelected ??
        (widget.readOnly
            ? null
            : (String value) => widget.onChanged(key, value));
    final choice = AppChoiceList<String>(
      flush: true,
      value: value,
      choices: choices,
      onChanged: onChanged,
    );
    final note = hint == null ? null : AppHint(title: hint);
    if (label == null) {
      return note == null ? choice : _Spaced(children: [choice, note]);
    }
    return AppSection(label: label, footnote: note, child: choice);
  }

  Widget _toggleTile({
    required String key,
    required String title,
    String? subtitle,
  }) => AppSwitchTile(
    title: title,
    subtitle: subtitle,
    flush: true,
    value: xrayFlag(widget.settings, key),
    onChanged: widget.readOnly ? null : (value) => widget.onChanged(key, value),
  );

  String _plainLabel(String key) => key.split('_').skip(1).join(' ');
}

class _Spaced extends StatelessWidget {
  const _Spaced({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    spacing: context.spacing.md,
    children: children,
  );
}

/// Switch rows side by side carry no gap of their own.
class _Rows extends StatelessWidget {
  const _Rows({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: children,
  );
}

const List<String> _advancedKeys = <String>[
  ...XraySettingKeys.xhttpFineTuning,
  ...XraySettingKeys.xPaddingKeys,
  ...XraySettingKeys.xmuxKeys,
];

/// What a stranger sees at the domain, and until when its certificate holds.
class _OwnSiteRows extends StatelessWidget {
  const _OwnSiteRows({required this.site, required this.readOnly});

  final XrayOwnSiteBlock site;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final state = site.state;
    final files = state?.files ?? 0;
    final until = state?.certificateUntil;
    final locked = readOnly || site.busy;
    return _Rows(
      children: [
        AppListTile(
          flush: true,
          icon: AppIcons.file,
          title: l10n.xrayOwnSitePages,
          subtitle: files == 0
              ? l10n.xrayOwnSitePagesEmpty
              : l10n.xrayOwnSiteFiles(
                  files,
                  formatVolume(l10n, state?.bytes ?? 0),
                ),
          onTap: locked ? null : site.onChoosePages,
          trailing: files == 0
              ? null
              : AppGlyphButton(
                  icon: AppIcons.delete,
                  color: colors.textSecondary,
                  tooltip: l10n.lanPageClear,
                  onPressed: locked ? null : site.onClearPages,
                ),
        ),
        AppHint(title: l10n.xrayOwnSitePagesHint),
        if (until != null)
          AppListTile(
            flush: true,
            icon: AppIcons.check,
            title: l10n.dnsStageCertificate,
            subtitle: l10n.xrayOwnSiteCertificateUntil(
              DateFormat.yMMMd(Localizations.localeOf(context).toString())
                  .format(until.toLocal()),
            ),
          ),
      ],
    );
  }
}
