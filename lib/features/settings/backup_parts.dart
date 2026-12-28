import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/backup/backup_repository.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/import_strategy.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_text_field.dart';

/// What the original restores from a compatible file. The trusted networks
/// are ours alone.
const Set<BackupSection> compatibleSections = {
  BackupSection.servers,
  BackupSection.rules,
  BackupSection.apps,
  BackupSection.dns,
  BackupSection.killSwitch,
  BackupSection.settingSets,
};

/// The parts [contents] holds, in the order they are offered.
List<BackupSection> sectionsIn(BackupContents contents) => [
  if (contents.servers > 0) BackupSection.servers,
  if (_rulesIn(contents) > 0) BackupSection.rules,
  if (contents.apps > 0) BackupSection.apps,
  if (contents.policy) ...[BackupSection.dns, BackupSection.killSwitch],
  if (contents.profiles > 0) BackupSection.profiles,
  if (contents.trustedNetworks > 0) BackupSection.trustedNetworks,
  if (contents.settingSets > 0) BackupSection.settingSets,
  if (contents.settingsTiles > 0) BackupSection.settingsTiles,
  if (contents.look > 0) BackupSection.look,
  if (contents.lookFiles > 0) BackupSection.lookFiles,
];

/// A category filled from a list counts as one rule: its list is fetched
/// again after the restore.
int _rulesIn(BackupContents contents) =>
    contents.names + contents.addresses + contents.sources;

String sectionLabel(
  AppLocalizations l10n,
  BackupSection section,
  BackupContents contents,
) => switch (section) {
  BackupSection.servers => l10n.importSectionServers(contents.servers),
  BackupSection.rules => l10n.importSectionRules(_rulesIn(contents)),
  BackupSection.apps => l10n.importSectionApps(contents.apps),
  BackupSection.dns => l10n.importSectionDns,
  BackupSection.killSwitch => l10n.importSectionKillSwitch,
  BackupSection.profiles => l10n.importSectionProfiles(contents.profiles),
  BackupSection.trustedNetworks => l10n.importSectionTrustedNetworks(
    contents.trustedNetworks,
  ),
  BackupSection.settingSets => l10n.importSectionSettingSets(
    contents.settingSets,
  ),
  BackupSection.settingsTiles => l10n.importSectionSettingsTiles(
    contents.settingsTiles,
  ),
  BackupSection.look => l10n.importSectionLook,
  BackupSection.lookFiles => l10n.importSectionLookFiles,
};

IconData sectionIcon(BackupSection section) => switch (section) {
  BackupSection.servers => AppIcons.server,
  BackupSection.rules => AppIcons.splitTunneling,
  BackupSection.apps => AppIcons.application,
  BackupSection.dns => AppIcons.dns,
  BackupSection.killSwitch => AppIcons.killSwitch,
  BackupSection.profiles => AppIcons.protocolSettings,
  BackupSection.trustedNetworks => AppIcons.trustedNetworks,
  BackupSection.settingSets => AppIcons.tunnelConfig,
  BackupSection.settingsTiles => AppIcons.viewGrid,
  BackupSection.look => AppIcons.appearance,
  BackupSection.lookFiles => AppIcons.picture,
};

typedef BackupMode = ({
  bool value,
  String label,
  IconData icon,
  String description,
});

class BackupModePicker extends StatelessWidget {
  const BackupModePicker({
    required this.modes,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final List<BackupMode> modes;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final callback = onChanged;
    final description = modes
        .where((mode) => mode.value == value)
        .firstOrNull
        ?.description;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppSegmented<bool>(
          segments: [
            for (final mode in modes)
              AppSegment(
                value: mode.value,
                label: mode.label,
                icon: mode.icon,
                enabled: callback != null,
              ),
          ],
          value: value,
          onChanged: (chosen) => callback?.call(chosen),
        ),
        if (description != null)
          Padding(
            padding: EdgeInsetsDirectional.only(
              top: spacing.sm,
              start: spacing.xs,
              end: spacing.xs,
            ),
            child: AnimatedSwitcher(
              duration: context.motion.select,
              layoutBuilder: (current, previous) => Stack(
                alignment: AlignmentDirectional.topStart,
                children: [...previous, ?current],
              ),
              child: SizedBox(
                key: ValueKey<bool>(value),
                width: double.infinity,
                child: Text(
                  description,
                  style: context.typography.label.copyWith(
                    color: context.colors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

typedef BackupPartRow = ({
  IconData icon,
  String title,
  bool value,
  ValueChanged<bool>? onChanged,
});

class BackupPartList extends StatelessWidget {
  const BackupPartList({required this.parts, super.key});

  final List<BackupPartRow> parts;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceSunken,
        borderRadius: context.radii.mdAll,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: context.spacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final part in parts)
              Opacity(
                opacity: part.onChanged == null ? controlDisabledOpacity : 1,
                child: AppCheckboxTile(
                  title: part.title,
                  leading: Icon(
                    part.icon,
                    size: AppIconSize.md,
                    color: colors.textSecondary,
                  ),
                  value: part.value,
                  onChanged: part.onChanged,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A restore as asked: added or replacing, and the parts taken.
typedef RestoreChoice = ({
  bool replace,
  Set<BackupSection> sections,
  bool Function(TrafficRule rule)? keepRule,
});

/// The parts of a restore. [names] and [addresses] stand in for [rules] where
/// the file holds both kinds.
enum _RestorePart {
  servers,
  rules,
  names,
  addresses,
  apps,
  dns,
  killSwitch,
  profiles,
  trustedNetworks,
  settingSets,
  settingsTiles,
  look,
  lookFiles;

  BackupSection get section => switch (this) {
    servers => BackupSection.servers,
    rules || names || addresses => BackupSection.rules,
    apps => BackupSection.apps,
    dns => BackupSection.dns,
    killSwitch => BackupSection.killSwitch,
    profiles => BackupSection.profiles,
    trustedNetworks => BackupSection.trustedNetworks,
    settingSets => BackupSection.settingSets,
    settingsTiles => BackupSection.settingsTiles,
    look => BackupSection.look,
    lookFiles => BackupSection.lookFiles,
  };
}

/// A part the file does not hold is not offered: replacing would only empty it.
List<_RestorePart> _partsIn(BackupContents contents) {
  final held = contents.held;
  final rules = held.contains(BackupSection.rules) ? _rulesIn(contents) : 0;
  return [
    if (contents.servers > 0 && held.contains(BackupSection.servers))
      _RestorePart.servers,
    if (rules > 0)
      if (contents.names > 0 && contents.addresses > 0) ...[
        _RestorePart.names,
        _RestorePart.addresses,
      ] else
        _RestorePart.rules,
    if (contents.apps > 0 && held.contains(BackupSection.apps))
      _RestorePart.apps,
    if (contents.policy && held.contains(BackupSection.dns)) _RestorePart.dns,
    if (contents.policy && held.contains(BackupSection.killSwitch))
      _RestorePart.killSwitch,
    if (contents.profiles > 0 && held.contains(BackupSection.profiles))
      _RestorePart.profiles,
    if (contents.trustedNetworks > 0 &&
        held.contains(BackupSection.trustedNetworks))
      _RestorePart.trustedNetworks,
    if (contents.settingSets > 0 && held.contains(BackupSection.settingSets))
      _RestorePart.settingSets,
    if (contents.settingsTiles > 0 &&
        held.contains(BackupSection.settingsTiles))
      _RestorePart.settingsTiles,
    if (contents.look > 0 && held.contains(BackupSection.look))
      _RestorePart.look,
    if (contents.lookFiles > 0 && held.contains(BackupSection.lookFiles))
      _RestorePart.lookFiles,
  ];
}

/// A backup being restored, unfolded where it was opened from: the passphrase
/// while it is sealed, then the choice of adding or replacing and the parts.
class BackupRestorePanel extends StatefulWidget {
  const BackupRestorePanel({
    required this.contents,
    required this.busy,
    required this.onCancel,
    required this.onOpen,
    required this.onRestore,
    super.key,
  });

  /// Null while the file is sealed under a passphrase.
  final BackupContents? contents;
  final bool busy;
  final VoidCallback onCancel;
  final ValueChanged<String> onOpen;
  final ValueChanged<RestoreChoice> onRestore;

  @override
  State<BackupRestorePanel> createState() => _BackupRestorePanelState();
}

class _BackupRestorePanelState extends State<BackupRestorePanel> {
  final TextEditingController _passphrase = TextEditingController();
  bool _replace = false;
  final Set<_RestorePart> _off = {};

  @override
  void dispose() {
    _passphrase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (widget.contents) {
    null => _sealed(context),
    final BackupContents contents => _opened(context, contents),
  };

  Widget _sealed(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppTextField(
          controller: _passphrase,
          header: l10n.backupPassphrase,
          helper: l10n.failureConfigPassphraseRequired,
          obscureText: true,
          autofocus: true,
          enabled: !widget.busy,
          onSubmitted: (_) => _open(),
        ),
        SizedBox(height: spacing.lg),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _passphrase,
          builder: (context, typed, _) => AppButton(
            label: l10n.backupOpen,
            expand: true,
            loading: widget.busy,
            onPressed: widget.busy || typed.text.isEmpty ? null : _open,
          ),
        ),
        SizedBox(height: spacing.sm),
        _CancelButton(onPressed: widget.onCancel),
      ],
    );
  }

  void _open() {
    if (widget.busy || _passphrase.text.isEmpty) return;
    widget.onOpen(_passphrase.text);
  }

  Widget _opened(BuildContext context, BackupContents contents) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final parts = _partsIn(contents);
    final chosen = {
      for (final part in parts)
        if (!_off.contains(part)) part,
    };
    final ready = !widget.busy && (parts.isEmpty || chosen.isNotEmpty);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        BackupModePicker(
          modes: [
            (
              value: false,
              label: l10n.commonAdd,
              icon: AppIcons.create,
              description: l10n.backupAddMessage,
            ),
            (
              value: true,
              label: l10n.backupModeReplace,
              icon: AppIcons.refresh,
              description: l10n.backupReplaceMessage,
            ),
          ],
          value: _replace,
          onChanged: widget.busy
              ? null
              : (replace) => setState(() => _replace = replace),
        ),
        if (parts.isNotEmpty) ...[
          SizedBox(height: spacing.md),
          BackupPartList(
            parts: [
              for (final part in parts)
                (
                  icon: _iconOf(part),
                  title: _labelOf(l10n, part, contents),
                  value: chosen.contains(part),
                  onChanged: widget.busy
                      ? null
                      : (on) => setState(
                          () => on ? _off.remove(part) : _off.add(part),
                        ),
                ),
            ],
          ),
        ],
        if (contents.rules.isNotEmpty &&
            contents.held.contains(BackupSection.rules)) ...[
          SizedBox(height: spacing.sm),
          _RuleExamples(rules: contents.rules),
        ],
        SizedBox(height: spacing.lg),
        if (_replace) ...[
          AppHoldButton(
            label: l10n.backupRestoreReplace,
            confirmMessage: l10n.backupReplaceKeepsCopy,
            loading: widget.busy,
            onConfirmed: ready ? () => _restore(chosen, replace: true) : null,
          ),
          SizedBox(height: spacing.xs),
          AppHint(title: l10n.backupReplaceKeepsCopy),
        ] else
          AppButton(
            label: l10n.commonAdd,
            expand: true,
            loading: widget.busy,
            onPressed: ready ? () => _restore(chosen, replace: false) : null,
          ),
        SizedBox(height: spacing.sm),
        _CancelButton(onPressed: widget.onCancel),
      ],
    );
  }

  void _restore(Set<_RestorePart> chosen, {required bool replace}) {
    final names = chosen.contains(_RestorePart.names);
    final addresses = chosen.contains(_RestorePart.addresses);
    widget.onRestore((
      replace: replace,
      sections: {for (final part in chosen) part.section},
      keepRule: names == addresses
          ? null
          : (rule) => rule.kind.aboutAName ? names : addresses,
    ));
  }

  static IconData _iconOf(_RestorePart part) => switch (part) {
    _RestorePart.names => AppIcons.site,
    _RestorePart.addresses => AppIcons.location,
    _ => sectionIcon(part.section),
  };

  static String _labelOf(
    AppLocalizations l10n,
    _RestorePart part,
    BackupContents contents,
  ) => switch (part) {
    _RestorePart.names => l10n.importSectionNames(contents.names),
    _RestorePart.addresses => l10n.importSectionAddresses(contents.addresses),
    _ => sectionLabel(l10n, part.section, contents),
  };
}

class _CancelButton extends StatelessWidget {
  const _CancelButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => AppButton(
    label: AppLocalizations.of(context).commonCancel,
    variant: AppButtonVariant.text,
    expand: true,
    onPressed: onPressed,
  );
}

/// The first few values of the rules, to see what the list is before taking
/// it.
class _RuleExamples extends StatelessWidget {
  const _RuleExamples({required this.rules});

  final List<TrafficRule> rules;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (:examples, :more) = importExamples(
      rules.map((rule) => rule.displayValue),
      count: rules.length,
    );
    return AppHint(
      title: l10n.importPreviewShow,
      text: [
        ...examples,
        if (more > 0) l10n.importPreviewMore(more),
      ].join('\n'),
      textPrivacy: PrivacyCategory.rules,
    );
  }
}
