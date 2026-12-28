import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/config/awg_conf.dart';
import '../../data/config/awg_generator.dart';
import '../../data/config/awg_mimicry.dart';
import '../../data/config/awg_settings.dart';
import '../../data/config/awg_tags.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/json_read.dart';
import '../../data/config/saved_awg_sets.dart';
import '../../data/platform/platform_providers.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/icons/app_icons.dart';
import 'awg_parameters_card.dart';
import 'awg_sets_providers.dart';
import 'awg_settings_form.dart';
import '../../shared/widgets/app_modal.dart';

const String _fileName = 'amneziawg-obfuscation.conf';

/// The one place a set is made. The wizard and the rotation screen both come
/// here, so there is one answer to «what is a valid set».
class AwgGeneratorScreen extends ConsumerStatefulWidget {
  const AwgGeneratorScreen({this.container, super.key});

  /// Decides which parameters may appear: the older container's scripts have
  /// no line for half of them.
  final DockerContainer? container;

  @override
  ConsumerState<AwgGeneratorScreen> createState() => _AwgGeneratorScreenState();
}

class _AwgGeneratorScreenState extends ConsumerState<AwgGeneratorScreen> {
  late final TextEditingController _donor = TextEditingController(
    text: defaultMimicryDonor,
  );

  AwgGenerationRequest _request = const AwgGenerationRequest();
  Map<String, Object?> _settings = const <String, Object?>{};
  Map<String, AwgSettingProblem> _problems =
      const <String, AwgSettingProblem>{};
  Map<String, AwgSettingWarning> _warnings =
      const <String, AwgSettingWarning>{};
  bool _generating = false;

  AwgVersion get _highest => switch (widget.container) {
    final DockerContainer container =>
      containerObfuscationKeys(container)
              .contains(ConfigKeys.headerProtectionKey)
          ? AwgVersion.v3
          : AwgVersion.v15,
    null => AwgVersion.v3,
  };

  @override
  void initState() {
    super.initState();
    _request = AwgGenerationRequest(version: _highest);
    unawaited(_generate());
  }

  @override
  void dispose() {
    _donor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final usable = _problems.isEmpty && _settings.isNotEmpty;

    return AppScreen(
      title: l10n.screenAwgGenerator,
      wide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSectionColumns(
            blocks: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SetStage(
                    settings: _settings,
                    problems: _problems.isNotEmpty,
                    warnings: _warnings.isNotEmpty,
                    generating: _generating,
                    onGenerate: () => unawaited(_generate()),
                  ),
                  SizedBox(height: spacing.sm),
                  AppHint(title: l10n.awgGeneratorHint),
                ],
              ),
              AppSection(
                label: l10n.awgGeneratorPreset,
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: AppChoiceList<AwgPreset>(
                    choices: [
                      for (final preset in AwgPreset.values)
                        AppChoice<AwgPreset>(
                          value: preset,
                          title: _presetName(preset, l10n),
                          description: _presetCost(preset, l10n),
                        ),
                    ],
                    value: _request.preset,
                    onChanged: (preset) =>
                        _update(_request.copyWith(preset: preset)),
                  ),
                ),
              ),
              AppSection(
                label: l10n.awgGeneratorVersion,
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: AppChoiceList<AwgVersion>(
                    choices: [
                      for (final version in AwgVersion.values)
                        AppChoice<AwgVersion>(
                          value: version,
                          title: version.wireName,
                          description: version.index > _highest.index
                              ? l10n.awgGeneratorVersionUnavailable
                              : _versionCarries(version, l10n),
                          enabled: version.index <= _highest.index,
                        ),
                    ],
                    value: _request.version,
                    onChanged: (version) =>
                        _update(_request.copyWith(version: version)),
                  ),
                ),
              ),
              AppSection(
                label: l10n.awgGeneratorMimicry,
                footnote: AppHint(title: l10n.awgGeneratorMimicryHint),
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: AppChoiceList<AwgMimicry>(
                    choices: [
                      for (final profile in AwgMimicry.values)
                        AppChoice<AwgMimicry>(
                          value: profile,
                          title: _mimicryName(profile, l10n),
                          description: switch (profile) {
                            AwgMimicry.none => l10n.awgMimicryNoneHint,
                            AwgMimicry.tlsClientHello => l10n.awgMimicryTlsHint,
                            _ => null,
                          },
                          enabled: _request.version >= AwgVersion.v15,
                        ),
                    ],
                    value: _request.mimicry,
                    onChanged: (profile) =>
                        _update(_request.copyWith(mimicry: profile)),
                  ),
                ),
              ),
              AppReveal(
                child: _usesDonor
                    ? AppSection(
                        label: l10n.awgGeneratorDonor,
                        footnote: AppHint(title: l10n.awgGeneratorDonorHint),
                        child: AppCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              AppTextField(
                                controller: _donor,
                                hint: defaultMimicryDonor,
                                monospace: true,
                                onChanged: _updateDonor,
                              ),
                              SizedBox(height: spacing.sm),
                              AppButton(
                                label: l10n.awgGeneratorDonorPick,
                                variant: AppButtonVariant.tonal,
                                expand: true,
                                onPressed: () => unawaited(_pickDonor(l10n)),
                              ),
                            ],
                          ),
                        ),
                      )
                    : null,
              ),
              AwgSettingsForm(
                settings: _settings,
                problems: _problems,
                warnings: _warnings,
                onChanged: _edit,
              ),
              AppSection(
                label: l10n.awgGeneratorExchange,
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppListTile(
                        icon: AppIcons.copy,
                        title: l10n.commonCopy,
                        onTap: () => unawaited(copyText(ref, l10n, _asText)),
                      ),
                      AppListTile(
                        icon: AppIcons.exportConfig,
                        title: l10n.commonSaveToFile,
                        onTap: () => unawaited(
                          saveTextAsFile(
                            ref,
                            l10n,
                            fileName: _fileName,
                            text: _asText,
                          ),
                        ),
                      ),
                      AppListTile(
                        icon: AppIcons.file,
                        title: l10n.awgGeneratorImport,
                        onTap: () => unawaited(_import(l10n)),
                      ),
                    ],
                  ),
                ),
              ),
              AppSection(
                label: l10n.awgGeneratorSaved,
                child: _Saved(
                  settings: _settings,
                  canSave: usable,
                  onLoad: _load,
                ),
              ),
            ],
          ),
          SizedBox(height: spacing.xl),
          if (_problems.isNotEmpty) ...[
            AppBanner(
              kind: AppMessageKind.warning,
              message: l10n.awgGeneratorRefused,
            ),
            SizedBox(height: spacing.md),
          ],
          AppButton(
            label: l10n.awgGeneratorUse,
            expand: true,
            onPressed: usable ? () => unawaited(_use()) : null,
          ),
        ],
      ),
    );
  }

  Future<void> _use() async {
    if (!await confirmAwgWarnings(context, _warnings)) return;
    if (!mounted) return;
    context.pop(_settings);
  }

  bool get _usesDonor => mimicryUsesDonor(_request.mimicry);

  void _load(Map<String, Object?> settings) => setState(() {
    _settings = <String, Object?>{...settings};
    _problems = validateAwgSettings(_settings);
    _warnings = warnAboutAwgSettings(_settings);
  });

  Future<void> _pickDonor(AppLocalizations l10n) async {
    final picked = await showAppSheet<String>(
      context: context,
      title: l10n.awgGeneratorDonorPickTitle,
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppHint(title: l10n.awgGeneratorDonorPickHint),
          for (final entry in awgDonorSuggestions.entries) ...[
            SizedBox(height: context.spacing.lg),
            AppSection(
              label: _regionName(entry.key, l10n),
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final name in entry.value)
                      AppListTile(
                        title: name,
                        monospace: true,
                        onTap: () => Navigator.of(context).pop(name),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
    if (!mounted || picked == null) return;
    _donor.text = picked;
    _updateDonor(picked);
  }

  String _regionName(AwgDonorRegion region, AppLocalizations l10n) =>
      switch (region) {
        AwgDonorRegion.everywhere => l10n.awgDonorEverywhere,
        AwgDonorRegion.russia => l10n.awgDonorRussia,
        AwgDonorRegion.iran => l10n.awgDonorIran,
        AwgDonorRegion.china => l10n.awgDonorChina,
      };

  void _update(AwgGenerationRequest request) {
    setState(() => _request = request);
    unawaited(_generate());
  }

  /// Only the signature packets are rebuilt, otherwise every keystroke would
  /// re-roll the rest of the set, the obfuscation key included.
  void _updateDonor(String value) => setState(() {
    _request = _request.copyWith(donor: value.trim());
    if (!_request.carriesSignature) return;
    _settings = <String, Object?>{
      ..._settings,
      ...buildSignaturePackets(_request.mimicry, donor: _request.donor),
    };
    _problems = validateAwgSettings(_settings);
    _warnings = warnAboutAwgSettings(_settings);
  });

  Future<void> _generate() async {
    setState(() => _generating = true);
    final settings = await generateAwgObfuscation(_request);
    if (!mounted) return;
    setState(() {
      _generating = false;
      _settings = settings;
      _problems = validateAwgSettings(settings);
      _warnings = warnAboutAwgSettings(settings);
    });
  }

  void _edit(String key, String value) => setState(() {
    final settings = <String, Object?>{..._settings};
    if (value.isEmpty) {
      settings.remove(key);
    } else {
      settings[key] = value;
    }
    _settings = settings;
    _problems = validateAwgSettings(settings);
    _warnings = warnAboutAwgSettings(settings);
  });

  String get _asText =>
      writeAwgObfuscation('[Interface]\n', _settings).trimLeft();

  /// From the clipboard, or a picked file when it holds nothing usable.
  /// Anything around the parameters is ignored.
  Future<void> _import(AppLocalizations l10n) async {
    final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    if (_take(clipboard?.text, l10n)) return;

    if (!ref.read(deviceTraitsControllerProvider).opensDocuments) {
      ref
          .read(toastQueueProvider.notifier)
          .error(l10n.awgGeneratorImportFailed);
      return;
    }

    final picked = await pickTextFile(
      ref,
      l10n,
      extensions: const ['conf', 'txt'],
    );
    if (!mounted || picked == null) return;
    if (_take(picked, l10n)) return;

    ref.read(toastQueueProvider.notifier).error(l10n.awgGeneratorImportFailed);
  }

  bool _take(String? text, AppLocalizations l10n) {
    final imported = readAwgObfuscation(text ?? '');
    if (imported.isEmpty) return false;

    setState(() {
      _settings = imported;
      _problems = validateAwgSettings(imported);
      _warnings = warnAboutAwgSettings(imported);
    });
    ref.read(toastQueueProvider.notifier).success(l10n.awgGeneratorImported);
    return true;
  }

  String _presetName(AwgPreset preset, AppLocalizations l10n) =>
      switch (preset) {
        AwgPreset.standard => l10n.awgPresetStandard,
        AwgPreset.balanced => l10n.awgPresetBalanced,
        AwgPreset.speed => l10n.awgPresetSpeed,
        AwgPreset.disguise => l10n.awgPresetDisguise,
      };

  String _presetCost(AwgPreset preset, AppLocalizations l10n) =>
      switch (preset) {
        AwgPreset.standard => l10n.awgPresetStandardHint,
        AwgPreset.balanced => l10n.awgPresetBalancedHint,
        AwgPreset.speed => l10n.awgPresetSpeedHint,
        AwgPreset.disguise => l10n.awgPresetDisguiseHint,
      };

  String _versionCarries(AwgVersion version, AppLocalizations l10n) =>
      switch (version) {
        AwgVersion.v1 => l10n.awgVersionBaseHint,
        AwgVersion.v15 => l10n.awgVersionSignatureHint,
        AwgVersion.v2 => l10n.awgVersionRangesHint,
        AwgVersion.v3 => l10n.awgVersionProtectionHint,
      };

  String _mimicryName(AwgMimicry profile, AppLocalizations l10n) =>
      switch (profile) {
        AwgMimicry.none => l10n.awgMimicryNone,
        AwgMimicry.dnsQuery => l10n.awgMimicryDns,
        AwgMimicry.stunBinding => l10n.awgMimicryStun,
        AwgMimicry.quicInitial => l10n.awgMimicryQuic,
        AwgMimicry.dtlsClientHello => l10n.awgMimicryDtls,
        AwgMimicry.sipOptions => l10n.awgMimicrySip,
        AwgMimicry.http3 => l10n.awgMimicryHttp3,
        AwgMimicry.tlsClientHello => l10n.awgMimicryTls,
      };
}

/// The set as it stands, and the bytes sent ahead of every handshake: five
/// padded QUIC Initials are a kilobyte and a half on every reconnection.
class _SetStage extends StatelessWidget {
  const _SetStage({
    required this.settings,
    required this.problems,
    required this.warnings,
    required this.generating,
    required this.onGenerate,
  });

  final Map<String, Object?> settings;
  final bool problems;
  final bool warnings;
  final bool generating;
  final VoidCallback onGenerate;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final version = awgVersionOf(settings);
    final parameters = [
      for (final key in ConfigKeys.awgProtocolKeys)
        if (readString(settings, key) case final String value) (key, value),
    ];

    return AppStage(
      title: l10n.awgGeneratorSet,
      status: version == null
          ? l10n.awgGeneratorEmpty
          : '${l10n.obfuscationVersionIs(version.wireName)} · '
                '${l10n.awgGeneratorAhead(_signatureBytes)}',
      tone: switch ((version, problems, warnings)) {
        (null, _, _) || (_, true, _) => AppStatusTone.danger,
        (_, _, true) => AppStatusTone.warning,
        _ => AppStatusTone.good,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (parameters.isNotEmpty) ...[
            AwgParametersCard(parameters: parameters),
            SizedBox(height: spacing.md),
          ],
          AppButton(
            label: l10n.awgGeneratorRegenerate,
            icon: AppIcons.refresh,
            variant: AppButtonVariant.tonal,
            expand: true,
            loading: generating,
            onPressed: generating ? null : onGenerate,
          ),
        ],
      ),
    );
  }

  int get _signatureBytes {
    var total = 0;
    for (final key in const [
      ConfigKeys.specialJunk1,
      ConfigKeys.specialJunk2,
      ConfigKeys.specialJunk3,
      ConfigKeys.specialJunk4,
      ConfigKeys.specialJunk5,
    ]) {
      final value = settings[key];
      if (value is! String) continue;
      if (parseAwgTags(value) case final List<AwgTag> tags) {
        total += awgTagsSize(tags);
      }
    }
    return total;
  }
}

class _Saved extends ConsumerWidget {
  const _Saved({
    required this.settings,
    required this.canSave,
    required this.onLoad,
  });

  final Map<String, Object?> settings;
  final bool canSave;
  final void Function(Map<String, Object?>) onLoad;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final saved =
        ref.watch(savedAwgSetsControllerProvider).value ?? SavedAwgSets.empty;

    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, entry) in saved.sets.indexed)
            AppListTile(
              title: entry.name,
              subtitle: awgVersionOf(entry.settings)?.wireName,
              onTap: () => onLoad(entry.settings),
              trailing: AppIconButton(
                icon: AppIcons.delete,
                tooltip: l10n.commonDelete,
                compact: true,
                onPressed: () => unawaited(_forget(ref, l10n, entry, index)),
              ),
            ),
          AppListTile(
            icon: AppIcons.create,
            title: l10n.awgGeneratorKeep,
            onTap: canSave ? () => unawaited(_keep(context, ref)) : null,
          ),
        ],
      ),
    );
  }

  /// Gone at once, the undo puts it back where it stood.
  Future<void> _forget(
    WidgetRef ref,
    AppLocalizations l10n,
    SavedAwgSet entry,
    int index,
  ) async {
    final sets = ref.read(savedAwgSetsControllerProvider.notifier);
    final toasts = ref.read(toastQueueProvider.notifier);
    await sets.forget(entry.name);
    toasts.undoable(
      l10n.protocolSetDeleted,
      description: entry.name,
      undoLabel: l10n.commonUndo,
      onUndo: () => unawaited(sets.putBack(entry, index)),
    );
  }

  Future<void> _keep(BuildContext context, WidgetRef ref) async {
    final name = await showAppDialog<String>(
      context: context,
      builder: (context) => const _NameDialog(),
    );
    if (name == null || name.isEmpty) return;
    await ref
        .read(savedAwgSetsControllerProvider.notifier)
        .save(name, settings);
  }
}

/// Owns the controller: disposing it when `showDialog` returns would kill it
/// while the exit animation still builds the field.
class _NameDialog extends StatefulWidget {
  const _NameDialog();

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final TextEditingController _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_name.text.trim());

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppDialog(
      icon: AppIcons.rename,
      title: l10n.awgGeneratorSaveTitle,
      message: l10n.awgGeneratorSaveMessage,
      content: AppTextField(
        controller: _name,
        hint: l10n.awgGeneratorSaveHint,
        autofocus: true,
        onSubmitted: (_) => _submit(),
      ),
      answers: [
        AppAnswer.dismiss(
          label: MaterialLocalizations.of(context).cancelButtonLabel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppAnswer(label: l10n.commonSave, onPressed: _submit),
      ],
    );
  }
}
