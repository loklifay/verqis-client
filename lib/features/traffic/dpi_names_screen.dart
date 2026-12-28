import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/traffic/dpi_presets.dart';
import '../../domain/settings/experimental_feature.dart';
import '../../domain/traffic/dpi_auto_name.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/toast/toast_queue.dart';
import '../networks/trusted_networks_providers.dart';
import '../settings/privacy_providers.dart';
import '../settings/settings_providers.dart';
import 'dpi_auto_providers.dart';
import 'dpi_preset_labels.dart';

/// One list for the names learned and the names written by hand: to whoever
/// reads it, both are names that go out with the bypass.
class DpiNamesScreen extends ConsumerStatefulWidget {
  const DpiNamesScreen({super.key});

  @override
  ConsumerState<DpiNamesScreen> createState() => _DpiNamesScreenState();
}

class _DpiNamesScreenState extends ConsumerState<DpiNamesScreen> {
  final TextEditingController _name = TextEditingController();

  String? _nameError;
  _Clearing? _clearing;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final manual = ref.watch(dpiManualNamesControllerProvider);
    final learned = ref.watch(dpiAutoNamesControllerProvider);
    final here = ref
        .watch(currentNetworkProvider)
        .value
        ?.fingerprint
        .toString();
    final elsewhere = {
      for (final name in learned)
        if (name.learnedElsewhere(here)) name.name,
    };
    final frozen = {
      for (final name in learned)
        if (name.frozen) name.name,
    };
    final climbing = ref.watch(dpiAutoStrategyControllerProvider);
    final ladder = dpiClimbOf(ref.watch(dpiClimbOrderControllerProvider));
    final marks = dpiClimbMarks(ladder);
    final climb = dpiWrittenClimb(
      ladder,
      streamFakeAccepted: ref
          .watch(experimentalAcceptanceControllerProvider)
          .contains(ExperimentalFeature.dpiFakeStream),
    );
    // Past the end reads as the last, as the router reads it.
    String? writtenWith(DpiAutoName name) => switch (name.onClimb(marks).rung) {
      dpiPlainRung => l10n.dpiNamesPlain,
      final int rung when climbing => dpiStrategyLabel(
        climb[min(rung, climb.length - 1)],
        l10n,
      ),
      _ => null,
    };
    final paths = <String, List<DpiAutoName>>{};
    for (final name in learned) {
      if (dpiStreamPaths.contains(name.path ?? dpiStreamPaths.first)) {
        (paths[name.name] ??= []).add(name);
      }
    }
    final names = {
      ...manual,
      for (final name in learned) name.name,
    }.toList(growable: false);

    return AppScreen(
      title: l10n.dpiAutoListTitle,
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppCard(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: AppTextField(
                        header: l10n.dpiNamesField,
                        hint: 'example.com',
                        privacy: PrivacyCategory.rules,
                        controller: _name,
                        errorText: _nameError,
                        keyboardType: TextInputType.url,
                        onChanged: (_) {
                          if (_nameError != null) {
                            setState(() => _nameError = null);
                          }
                        },
                        onSubmitted: (_) => unawaited(_add(l10n)),
                      ),
                    ),
                    SizedBox(width: spacing.sm),
                    AppButton(
                      label: l10n.commonAdd,
                      variant: AppButtonVariant.tonal,
                      onPressed: () => unawaited(_add(l10n)),
                    ),
                  ],
                ),
              ),
              SizedBox(height: spacing.sm),
              AppHint(title: l10n.dpiAutoListHint, text: l10n.dpiAutoListNote),
              if (frozen.isNotEmpty)
                AppHint(
                  title: l10n.dpiNamesFrozenTitle,
                  text: l10n.dpiNamesFrozenHint,
                ),
              if (names.isEmpty) ...[
                SizedBox(height: spacing.lg),
                AppEmptyState(icon: AppIcons.site, title: l10n.dpiAutoEmpty),
              ] else
                AppSectionHeader(title: l10n.dpiNamesCount(names.length)),
            ],
          ),
        ),
        SliverList.builder(
          itemCount: names.length,
          itemBuilder: (context, index) {
            final name = names[index];
            return _NameRow(
              name: name,
              number: index + 1,
              manual: manual.contains(name),
              writtenWith: _byFamily(
                paths[name] ?? const [],
                writtenWith,
                l10n,
              ),
              elsewhere: elsewhere.contains(name),
              frozen: frozen.contains(name),
              onRemove: () => unawaited(_remove(name, l10n)),
            );
          },
        ),
        if (names.isNotEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: spacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (manual.isNotEmpty && learned.isNotEmpty) ...[
                    AppHoldButton(
                      label: l10n.dpiNamesForgetLearned,
                      icon: AppIcons.delete,
                      confirmTitle: l10n.dpiNamesForgetLearned,
                      confirmMessage: l10n.dpiNamesForgetLearnedMessage,
                      loading: _clearing == _Clearing.learned,
                      onConfirmed: _clearing != null
                          ? null
                          : () => unawaited(_clear(_Clearing.learned)),
                    ),
                    SizedBox(height: spacing.sm),
                    AppHint(title: l10n.dpiNamesForgetLearnedMessage),
                    SizedBox(height: spacing.lg),
                  ],
                  AppHoldButton(
                    label: l10n.dpiAutoClear,
                    icon: AppIcons.delete,
                    confirmTitle: l10n.dpiNamesClearTitle,
                    confirmMessage: l10n.dpiNamesClearMessage,
                    loading: _clearing == _Clearing.all,
                    onConfirmed: _clearing != null
                        ? null
                        : () => unawaited(_clear(_Clearing.all)),
                  ),
                  SizedBox(height: spacing.sm),
                  AppHint(title: l10n.dpiNamesClearMessage),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _add(AppLocalizations l10n) async {
    final added = await ref
        .read(dpiManualNamesControllerProvider.notifier)
        .add(_name.text);
    if (!mounted) return;
    setState(() {
      switch (added) {
        case DpiManualAdd.added:
          _name.clear();
          _nameError = null;
        case DpiManualAdd.invalid:
          _nameError = l10n.dpiNamesInvalid;
        case DpiManualAdd.full:
          _nameError = l10n.dpiNamesFull;
      }
    });
  }

  /// A learned name is forgotten by the running session too, or the screen
  /// would say one thing and the device do another.
  Future<void> _remove(String name, AppLocalizations l10n) async {
    final manual = ref.read(dpiManualNamesControllerProvider.notifier);
    final learned = ref.read(dpiAutoNamesControllerProvider.notifier);
    final toasts = ref.read(toastQueueProvider.notifier);
    final at = await manual.remove(name);
    final forgotten = await learned.forget(name);
    if (at == null && forgotten == null) return;

    Future<void> restore() async {
      if (at != null) await manual.restore(name, at);
      if (forgotten != null) await learned.restore(forgotten);
    }

    toasts.undoable(
      l10n.dpiNamesRemoved,
      description: name,
      descriptionPrivacy: PrivacyCategory.rules,
      undoLabel: l10n.commonUndo,
      onUndo: () => unawaited(restore()),
    );
  }

  Future<void> _clear(_Clearing which) async {
    final learned = ref.read(dpiAutoNamesControllerProvider.notifier);
    setState(() => _clearing = which);
    if (which == _Clearing.all) {
      await ref.read(dpiManualNamesControllerProvider.notifier).clear();
    }
    await learned.clear();
    if (mounted) setState(() => _clearing = null);
  }
}

enum _Clearing { learned, all }

/// How a learned name is written, once where every family is written alike and
/// family by family where they differ: a box may cut one and pass the other.
List<String> _byFamily(
  List<DpiAutoName> paths,
  String? Function(DpiAutoName) writtenWith,
  AppLocalizations l10n,
) {
  final labels = {
    for (final path in [
      ...paths,
    ]..sort((one, other) => (one.path ?? '').compareTo(other.path ?? '')))
      path: writtenWith(path),
  };
  if (labels.values.toSet().length <= 1) {
    return [?labels.values.firstOrNull];
  }
  return [
    for (final MapEntry(key: path, value: label) in labels.entries)
      if (label != null)
        l10n.dpiNamesOnFamily(path.path == '6t' ? 'IPv6' : 'IPv4', label),
  ];
}

class _NameRow extends ConsumerWidget {
  const _NameRow({
    required this.name,
    required this.number,
    required this.manual,
    required this.writtenWith,
    required this.elsewhere,
    required this.frozen,
    required this.onRemove,
  });

  final String name;

  /// Its place in the list, which stands for a hidden name.
  final int number;
  final bool manual;

  /// How a learned name is written: plain, or the ready set it climbed to
  /// while the climb is on, family by family where they differ.
  final List<String> writtenWith;

  /// Learned on another network: removing it is how it is tried again here.
  final bool elsewhere;

  /// Froze on the last set on some path: the bypass has nothing more for it.
  final bool frozen;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final note = [
      if (manual) l10n.dpiNamesManual,
      ...writtenWith,
      if (frozen) l10n.dpiNamesFrozen,
      if (elsewhere) l10n.dpiNamesOtherNetwork,
    ].join(' · ');
    return AppListTile(
      title: name,
      titlePrivacy: PrivacyCategory.rules,
      subtitle: note.isEmpty ? null : note,
      trailing: AppIconButton(
        icon: AppIcons.delete,
        tooltip: ref.watch(privacyHidesProvider(PrivacyCategory.rules))
            ? l10n.dpiNamesDeleteNumber(number)
            : l10n.dpiNamesDelete(name),
        compact: true,
        onPressed: onRemove,
      ),
    );
  }
}
