import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../data/config/awg_autotune.dart';
import '../../data/config/awg_generator.dart';
import '../../data/config/config_keys.dart';
import '../../data/config/awg_tuning_journal.dart';
import '../../data/install/install_foreground.dart';
import '../../data/install/second_entrance.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/message_kind.dart';
import 'autotune_providers.dart';
import 'obfuscation_providers.dart';
import 'servers_providers.dart';

class AutotuneScreen extends ConsumerWidget {
  const AutotuneScreen({required this.serverId, this.containerName, super.key});

  final String serverId;

  /// Null for the first entrance.
  final String? containerName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final server = _server(ref);
    final container = awgEntranceOf(server, containerName: containerName);

    if (server == null || container == null || server.credentials == null) {
      return AppScreen(
        title: l10n.screenAutotune,
        child: AppEmptyState(
          icon: AppIcons.protocol,
          title: l10n.screenAutotune,
          message: container == null
              ? l10n.obfuscationUnavailable
              : l10n.obfuscationNeedsAccess,
        ),
      );
    }

    return AppScreen(
      title: l10n.screenAutotune,
      wide: true,
      child: _Body(server: server, container: container),
    );
  }

  Server? _server(WidgetRef ref) =>
      ref.watch(serversControllerProvider).value?.servers.withId(serverId);
}

class _Body extends ConsumerWidget {
  const _Body({required this.server, required this.container});

  final Server server;
  final ContainerConfig container;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final progress = ref.watch(
      obfuscationTuningControllerProvider(server.id, container.containerName),
    );
    final running = progress.isRunning;
    final journal = _Journal(
      serverId: server.id,
      containerName: container.containerName,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!running) ...[
          if (progress.outcome case final TuningOutcome outcome) ...[
            _Outcome(outcome: outcome),
            SizedBox(height: spacing.lg),
          ],
          if (progress.failure case final AppFailure failure) ...[
            AppBanner(
              kind: AppMessageKind.error,
              title: l10n.autotuneFailedTitle,
              message: failure.localized(l10n),
            ),
            SizedBox(height: spacing.lg),
          ],
        ],
        AppSectionColumns(
          blocks: running
              ? [
                  _Running(
                    server: server,
                    container: container,
                    progress: progress,
                  ),
                  if (progress.results.isNotEmpty)
                    _Measured(results: progress.results),
                  journal,
                ]
              : [
                  _Cost(server: server, container: container),
                  ..._criteria(context, ref),
                  journal,
                ],
        ),
      ],
    );
  }

  /// A floor above what the container's scripts carry leaves nothing to compare.
  AwgVersion get _highest =>
      containerObfuscationKeys(container.container ?? DockerContainer.awg2)
          .contains(ConfigKeys.headerProtectionKey)
      ? AwgVersion.v3
      : AwgVersion.v15;

  List<Widget> _criteria(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final criteria = ref.watch(tuningCriteriaControllerProvider);
    final controller = ref.read(tuningCriteriaControllerProvider.notifier);

    return [
      AppSection(
        label: l10n.autotuneFloor,
        footnote: AppHint(
          title: l10n.autotuneFloorHint,
          text: l10n.autotuneFloorDetails,
        ),
        child: AppCard(
          padding: EdgeInsets.zero,
          child: AppChoiceList<AwgVersion>(
            choices: [
              for (final version in AwgVersion.values)
                AppChoice<AwgVersion>(
                  value: version,
                  title: l10n.obfuscationVersionIs(version.wireName),
                  enabled: _highest.index >= version.index,
                  description: _highest.index >= version.index
                      ? null
                      : l10n.autotuneFloorTooHigh,
                ),
            ],
            value: criteria.minVersion,
            onChanged: (version) => unawaited(
              controller.set(criteria.copyWith(minVersion: version)),
            ),
          ),
        ),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppCard(
            padding: EdgeInsets.zero,
            child: AppSwitchTile(
              title: l10n.autotuneRequireSignature,
              value: criteria.requireSignature,
              onChanged: (value) => unawaited(
                controller.set(criteria.copyWith(requireSignature: value)),
              ),
            ),
          ),
          SizedBox(height: context.spacing.sm),
          AppHint(title: l10n.autotuneRequireSignatureHint),
        ],
      ),
      AppSection(
        label: l10n.autotuneHold,
        footnote: AppHint(title: l10n.autotuneHoldHint),
        child: AppCard(
          child: AppSegmented<Duration>(
            segments: [
              for (final window in TuningCriteria.holdChoices)
                AppSegment(value: window, label: _holdLabel(window, l10n)),
            ],
            value: criteria.holdWindow,
            onChanged: (window) => unawaited(
              controller.set(criteria.copyWith(holdWindow: window)),
            ),
          ),
        ),
      ),
    ];
  }

  static String _holdLabel(Duration window, AppLocalizations l10n) =>
      window.inMinutes >= 1
      ? l10n.autotuneHoldMinutes(window.inMinutes)
      : l10n.autotuneHoldSeconds(window.inSeconds);
}

/// What a run costs, named before the hold that starts it.
class _Cost extends ConsumerWidget {
  const _Cost({required this.server, required this.container});

  final Server server;
  final ContainerConfig container;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final criteria = ref.watch(tuningCriteriaControllerProvider);
    final rotation = ref.watch(
      obfuscationControllerProvider(server.id, container.containerName),
    );
    final affected = rotation.value?.others.length ?? 0;
    final owner = ref.watch(tuningOwnerProvider);
    final busy =
        owner != null &&
        !identical(
          owner,
          ref.read(
            obfuscationTuningControllerProvider(
              server.id,
              container.containerName,
            ).notifier,
          ),
        );
    final runs = plannedRunCount(criteria);
    final minutes = estimateTuningTime(
      runs: runs,
      hold: criteria.holdWindow,
      riseWindow: ref.watch(tuningRiseWindowProvider),
    ).inMinutes;
    final consequence = affected == 0
        ? l10n.autotuneStartConsequenceAlone
        : l10n.autotuneStartConsequence;

    return AppStage(
      title: l10n.autotuneEstimate,
      status: busy ? l10n.autotuneBusyElsewhere : null,
      tone: busy ? AppStatusTone.warning : AppStatusTone.neutral,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppEvenRow(
            children: [
              AppStageWell(
                icon: AppIcons.protocol,
                title: l10n.autotuneWellSets(runs),
                detail: l10n.autotuneWellSetsDetail,
              ),
              AppStageWell(
                icon: AppIcons.deadline,
                title: l10n.autotuneWellMinutes(minutes),
                detail: l10n.autotuneWellMinutesDetail,
              ),
              AppStageWell(
                icon: AppIcons.share,
                title: '$affected',
                detail: l10n.autotuneWellAccessesDetail,
                tone: affected == 0
                    ? AppStatusTone.neutral
                    : AppStatusTone.warning,
              ),
            ],
          ),
          SizedBox(height: spacing.md),
          AppHoldButton(
            label: l10n.autotuneStart,
            icon: AppIcons.resume,
            tone: context.colors.warning,
            confirmTitle: l10n.autotuneConfirmTitle,
            confirmMessage: consequence,
            loading: rotation.isLoading,
            onConfirmed: rotation.hasValue && !busy
                ? () => unawaited(_start(context, ref))
                : null,
          ),
          SizedBox(height: spacing.xs),
          AppHint(title: consequence),
        ],
      ),
    );
  }

  Future<void> _start(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    await ref
        .read(
          obfuscationTuningControllerProvider(
            server.id,
            container.containerName,
          ).notifier,
        )
        .start(
          notice: InstallNotice(
            title: l10n.screenAutotune,
            running: l10n.autotuneRunning,
            failed: l10n.autotuneFailedTitle,
          ),
        );
  }
}

class _Running extends ConsumerWidget {
  const _Running({
    required this.server,
    required this.container,
    required this.progress,
  });

  final Server server;
  final ContainerConfig container;
  final TuningProgress progress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final phase = _phase(progress.phase, l10n);
    final total = progress.total;

    return AppStage(
      title: l10n.autotuneStageRunning,
      status: phase,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppStageWell(
            icon: AppIcons.measure,
            title: switch (progress.current) {
              final TuningCandidate current => _candidateLabel(current, l10n),
              null => phase,
            },
            detail: l10n.autotuneProgress(progress.done, total),
            fill: total == 0 ? null : (progress.done / total).clamp(0, 1),
          ),
          if (progress.phase != TuningPhase.applying) ...[
            SizedBox(height: spacing.md),
            AppButton(
              label: l10n.autotuneStop,
              icon: AppIcons.stop,
              variant: AppButtonVariant.tonal,
              expand: true,
              onPressed: () => ref
                  .read(
                    obfuscationTuningControllerProvider(
                      server.id,
                      container.containerName,
                    ).notifier,
                  )
                  .stop(),
            ),
            SizedBox(height: spacing.xs),
            AppHint(title: l10n.autotuneStopHint),
          ],
        ],
      ),
    );
  }

  static String _phase(TuningPhase phase, AppLocalizations l10n) =>
      switch (phase) {
        TuningPhase.idle ||
        TuningPhase.measuring => l10n.autotunePhaseMeasuring,
        TuningPhase.preparing => l10n.autotunePhasePreparing,
        TuningPhase.repeating => l10n.autotunePhaseRepeating,
        TuningPhase.applying => l10n.autotunePhaseApplying,
        TuningPhase.restoring => l10n.autotunePhaseRestoring,
      };
}

class _Outcome extends StatelessWidget {
  const _Outcome({required this.outcome});

  final TuningOutcome outcome;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final winner = outcome.winner;

    return AppBanner(
      kind: winner == null ? AppMessageKind.info : AppMessageKind.success,
      title: winner == null ? l10n.autotuneNoWinner : l10n.autotuneWinnerTitle,
      message: winner == null
          ? _refusal(outcome.refusal, l10n)
          : l10n.autotuneWinnerMessage(_candidateLabel(winner.candidate, l10n)),
    );
  }

  static String _refusal(TuningRefusal? refusal, AppLocalizations l10n) =>
      switch (refusal) {
        TuningRefusal.noneRose => l10n.autotuneRefusalNoneRose,
        TuningRefusal.currentIsBest => l10n.autotuneRefusalCurrentIsBest,
        TuningRefusal.stopped => l10n.autotuneRefusalStopped,
        TuningRefusal.tooCloseToCall || null => l10n.autotuneRefusalTooClose,
      };
}

/// The sets measured so far in this run, the latest first.
class _Measured extends StatelessWidget {
  const _Measured({required this.results});

  final List<TuningResult> results;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AppSection(
      label: l10n.autotuneMeasured,
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final result in results.reversed)
              AppListTile(
                title: _candidateLabel(result.candidate, l10n),
                subtitle: _measurementLine(result.measurement, l10n),
              ),
          ],
        ),
      ),
    );
  }
}

class _Journal extends ConsumerWidget {
  const _Journal({required this.serverId, required this.containerName});

  final String serverId;
  final String containerName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final journal = ref.watch(tuningJournalControllerProvider);
    final runs = journal.value?.of(serverId, containerName) ?? const [];

    return AppSection(
      label: l10n.autotuneJournal,
      child: runs.isEmpty
          ? AppHint(title: l10n.autotuneJournalEmpty)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, run) in runs.indexed) ...[
                  if (index > 0) SizedBox(height: context.spacing.sm),
                  _RunCard(run: run),
                ],
              ],
            ),
    );
  }
}

class _RunCard extends StatelessWidget {
  const _RunCard({required this.run});

  final TuningRun run;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final colors = context.colors;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            run.networkName ?? run.networkStamp ?? l10n.autotuneNetworkUnknown,
            style: context.typography.body.copyWith(color: colors.textPrimary),
          ),
          SizedBox(height: spacing.xs),
          AppStatusLine(
            text: run.applied
                ? l10n.autotuneRunApplied
                : l10n.autotuneRunKeptWhatItHad,
            tone: run.applied ? AppStatusTone.good : AppStatusTone.neutral,
          ),
          SizedBox(height: spacing.sm),
          for (final entry in run.entries)
            Padding(
              padding: EdgeInsets.only(bottom: spacing.xs),
              child: Text(
                '${_entryLabel(entry, l10n)} · ${_entryLine(entry, l10n)}',
                style: context.typography.label.copyWith(
                  color: entry.winner ? colors.accentText : colors.textMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

String _candidateLabel(TuningCandidate candidate, AppLocalizations l10n) =>
    _label(candidate.kind, candidate.preset, candidate.detail, l10n);

String _entryLabel(TuningEntry entry, AppLocalizations l10n) =>
    _label(entry.kind, entry.preset, entry.detail, l10n);

String _label(
  CandidateKind kind,
  AwgPreset? preset,
  String? detail,
  AppLocalizations l10n,
) {
  final name = switch (kind) {
    CandidateKind.current => l10n.autotuneKindCurrent,
    CandidateKind.preset => switch (preset) {
      AwgPreset.standard => l10n.awgPresetStandard,
      AwgPreset.balanced => l10n.awgPresetBalanced,
      AwgPreset.speed => l10n.awgPresetSpeed,
      AwgPreset.disguise => l10n.awgPresetDisguise,
      null => l10n.autotuneKindCurrent,
    },
    CandidateKind.junkCount => l10n.autotuneKindJunkCount,
    CandidateKind.junkSize => l10n.autotuneKindJunkSize,
    CandidateKind.padding => l10n.autotuneKindPadding,
    CandidateKind.timings => l10n.autotuneKindTimings,
    CandidateKind.mimicry => l10n.autotuneKindMimicry,
  };
  return detail == null ? name : '$name: $detail';
}

String _measurementLine(
  CandidateMeasurement measurement,
  AppLocalizations l10n,
) => _line(
  rose: measurement.rose,
  held: measurement.held,
  rise: measurement.rise,
  speed: measurement.speed,
  perPacket: measurement.overhead.perPacket,
  l10n: l10n,
);

String _entryLine(TuningEntry entry, AppLocalizations l10n) => _line(
  rose: entry.rose,
  held: entry.held,
  rise: entry.rise,
  speed: entry.speed,
  perPacket: entry.overheadPerPacket,
  l10n: l10n,
);

/// Only the parts that were reached: a dash would read as a speed of nothing.
String _line({
  required bool rose,
  required bool held,
  required Duration? rise,
  required double? speed,
  required int perPacket,
  required AppLocalizations l10n,
}) {
  if (!rose) return l10n.autotuneDidNotRise;
  final parts = <String>[
    if (rise != null) l10n.autotuneRose(rise.inSeconds),
    if (!held) l10n.autotuneDidNotHold,
    if (speed != null) l10n.unitMbitPerSecond(speed.toStringAsFixed(1)),
    l10n.autotuneOverhead(perPacket),
  ];
  return parts.join(' · ');
}
