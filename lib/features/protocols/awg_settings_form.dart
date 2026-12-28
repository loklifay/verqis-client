import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/config/awg_settings.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_expandable_section.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_text_field.dart';

/// The values belong to the pair: written into `awg0.conf` and the client
/// template together, otherwise the server drops the handshake.
class AwgSettingsForm extends StatefulWidget {
  const AwgSettingsForm({
    required this.settings,
    required this.onChanged,
    this.problems = const <String, AwgSettingProblem>{},
    this.warnings = const <String, AwgSettingWarning>{},
    this.readOnly = false,
    super.key,
  });

  final Map<String, Object?> settings;

  /// An empty value is an absent key, which is how a parameter is turned off.
  final void Function(String key, String value) onChanged;

  final Map<String, AwgSettingProblem> problems;

  /// Legal but ill-advised values. They open their section.
  final Map<String, AwgSettingWarning> warnings;

  final bool readOnly;

  @override
  State<AwgSettingsForm> createState() => _AwgSettingsFormState();
}

class _AwgSettingsFormState extends State<AwgSettingsForm> {
  final Map<String, TextEditingController> _controllers =
      <String, TextEditingController>{};

  final Set<String> _open = <String>{};

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  /// Controllers outlive the map they were filled from, otherwise a regenerated
  /// set would keep showing the old values.
  @override
  void didUpdateWidget(AwgSettingsForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    for (final entry in _controllers.entries) {
      final value = readString(widget.settings, entry.key) ?? '';
      if (entry.value.text != value) entry.value.text = value;
    }
  }

  TextEditingController _controllerFor(String key) => _controllers[key] ??=
      TextEditingController(text: readString(widget.settings, key) ?? '');

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _section(
          title: l10n.awgSectionJunk,
          hint: l10n.awgSectionJunkHint,
          icon: AppIcons.upload,
          keys: const [
            ConfigKeys.junkPacketCount,
            ConfigKeys.junkPacketMinSize,
            ConfigKeys.junkPacketMaxSize,
          ],
          l10n: l10n,
        ),
        SizedBox(height: spacing.md),
        _section(
          title: l10n.awgSectionShape,
          hint: l10n.awgSectionShapeHint,
          icon: AppIcons.settings,
          keys: const [
            ConfigKeys.initPacketJunkSize,
            ConfigKeys.responsePacketJunkSize,
            ConfigKeys.cookieReplyPacketJunkSize,
            ConfigKeys.transportPacketJunkSize,
            ConfigKeys.initPacketMagicHeader,
            ConfigKeys.responsePacketMagicHeader,
            ConfigKeys.underloadPacketMagicHeader,
            ConfigKeys.transportPacketMagicHeader,
          ],
          l10n: l10n,
        ),
        SizedBox(height: spacing.md),
        _section(
          title: l10n.awgSectionSignature,
          hint: l10n.awgSectionSignatureHint,
          icon: AppIcons.file,
          note: l10n.awgSectionSignatureTags,
          keys: const [
            ConfigKeys.specialJunk1,
            ConfigKeys.specialJunk2,
            ConfigKeys.specialJunk3,
            ConfigKeys.specialJunk4,
            ConfigKeys.specialJunk5,
          ],
          l10n: l10n,
        ),
        SizedBox(height: spacing.md),
        _section(
          title: l10n.awgSectionTimings,
          hint: l10n.awgSectionTimingsHint,
          icon: AppIcons.deadline,
          keys: const [
            ConfigKeys.headerProtectionKey,
            ConfigKeys.contentPaddingAddition,
            ConfigKeys.rekeyAfterTime,
            ConfigKeys.rekeyTimeout,
            ConfigKeys.rejectAfterTime,
            ConfigKeys.keepaliveTimeout,
            ConfigKeys.maxHandshakeAttempts,
          ],
          l10n: l10n,
        ),
        SizedBox(height: spacing.lg),
        AppSection(
          label: l10n.awgSectionSwitches,
          child: AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _toggle(ConfigKeys.randomTrailers, l10n.awgRandomTrailers),
                _toggle(ConfigKeys.disableCookies, l10n.awgDisableCookies),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _section({
    required String title,
    required String hint,
    required IconData icon,
    required List<String> keys,
    required AppLocalizations l10n,
    String? note,
  }) {
    final failed =
        keys.any(widget.problems.containsKey) ||
        keys.any(widget.warnings.containsKey);
    final spacing = context.spacing;

    return AppExpandableSection(
      id: title,
      icon: icon,
      title: title,
      subtitle: hint,
      expanded: failed || _open.contains(title),
      onToggle: (id) => setState(() {
        if (!_open.remove(id)) _open.add(id);
      }),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (note != null) ...[
            AppHint(title: note),
            SizedBox(height: spacing.sm),
          ],
          for (final (index, key) in keys.indexed) ...[
            if (index > 0) SizedBox(height: spacing.md),
            AppTextField(
              controller: _controllerFor(key),
              header: key,
              monospace: true,
              enabled: !widget.readOnly,
              errorText: _messageFor(key, l10n),
              warningText: _warningFor(key, l10n),
              onChanged: (value) => widget.onChanged(key, value.trim()),
            ),
          ],
        ],
      ),
    );
  }

  /// «Off» is an absent key: the server refuses a line spelling it out.
  Widget _toggle(String key, String title) {
    final value = (readString(widget.settings, key) ?? '').trim();
    final enabled = value.isNotEmpty && value.toLowerCase() != 'off';
    return AppSwitchTile(
      title: title,
      value: enabled,
      onChanged: widget.readOnly
          ? null
          : (turnedOn) => widget.onChanged(key, turnedOn ? 'on' : ''),
    );
  }

  String? _warningFor(String key, AppLocalizations l10n) =>
      switch (widget.warnings[key]) {
        final AwgSettingWarning warning => _awgWarningMessage(warning, l10n),
        null => null,
      };

  String? _messageFor(String key, AppLocalizations l10n) =>
      switch (widget.problems[key]) {
        AwgSettingProblem.notANumber => l10n.awgProblemNumber,
        AwgSettingProblem.notARange => l10n.awgProblemRange,
        AwgSettingProblem.rangeReversed => l10n.awgProblemReversed,
        AwgSettingProblem.headersOverlap => l10n.awgProblemHeadersOverlap,
        AwgSettingProblem.notAKey => l10n.awgProblemKey,
        AwgSettingProblem.notTagged => l10n.awgProblemTags,
        AwgSettingProblem.paddingTooSmallForProtection =>
          l10n.awgProblemPadding,
        AwgSettingProblem.junkPacketTooLarge => l10n.awgProblemJunkSize,
        AwgSettingProblem.transportJunkTooLargeForFreeBsd =>
          l10n.awgProblemFreeBsdTransportJunk(freeBsdTransportJunkMax),
        null => null,
      };
}

String _awgWarningMessage(AwgSettingWarning warning, AppLocalizations l10n) =>
    switch (warning) {
      AwgSettingWarning.rekeyAfterExpiry => l10n.awgWarningRekeyLate,
      AwgSettingWarning.refreshWindowCollapsed => l10n.awgWarningRefreshGone,
      AwgSettingWarning.silenceNoticedTooLate => l10n.awgWarningSilenceLate,
      AwgSettingWarning.handshakeGivesUpEarly => l10n.awgWarningGivesUpEarly,
      AwgSettingWarning.trailersTakenForHandshake =>
        l10n.awgWarningTrailersTakenForHandshake,
    };

/// A warning is not a refusal: the values are legal and kept if confirmed.
Future<bool> confirmAwgWarnings(
  BuildContext context,
  Map<String, AwgSettingWarning> warnings,
) async {
  if (warnings.isEmpty) return true;
  final l10n = AppLocalizations.of(context);

  return showAppConfirm(
    context: context,
    title: l10n.awgWarningsTitle,
    message: [
      for (final entry in warnings.entries)
        '${entry.key}: ${_awgWarningMessage(entry.value, l10n)}',
    ].join('\n\n'),
    icon: AppIcons.warning,
    confirmLabel: l10n.awgWarningsConfirm,
  );
}
