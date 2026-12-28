import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../data/traffic/dpi_engine_status.dart';
import '../../data/traffic/dpi_probe_candidates.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/privacy_providers.dart';
import '../settings/settings_providers.dart';
import 'dpi_engine_providers.dart';
import 'dpi_preset_labels.dart';
import 'dpi_probe_providers.dart';
import 'dpi_strategy_adoption.dart';
import 'traffic_providers.dart';

/// The search on the hub itself, as a group of its own: finding a set is the
/// first thing to do on a new network, not an expert's errand.
class DpiProbeCard extends ConsumerStatefulWidget {
  const DpiProbeCard({super.key});

  @override
  ConsumerState<DpiProbeCard> createState() => _DpiProbeCardState();
}

class _DpiProbeCardState extends ConsumerState<DpiProbeCard> {
  final TextEditingController _names = TextEditingController();

  @override
  void initState() {
    super.initState();
    _names.addListener(_onNames);
  }

  @override
  void dispose() {
    _names
      ..removeListener(_onNames)
      ..dispose();
    super.dispose();
  }

  void _onNames() => setState(() {});

  List<String> get _typed => [
    for (final part in _names.text.split(RegExp(r'[\s,]+')))
      if (part.isNotEmpty) part.toLowerCase(),
  ];

  void _suggest(String name) {
    final typed = _typed;
    if (typed.contains(name) || typed.length >= dpiProbeNamesLimit) return;
    _names.text = [...typed, name].join(', ');
  }

  void _start() =>
      unawaited(ref.read(dpiProbeControllerProvider.notifier).run(_names.text));

  /// Why the service would refuse a search now, null also where that is not known.
  String? _refusal(AppLocalizations l10n) {
    // The Android router searches beside its own session.
    if (!ref.watch(onDesktopHostProvider)) return null;
    final reason = switch (ref
        .watch(dpiEngineControllerProvider)
        .value
        ?.component) {
      DpiComponent.absent => DpiEngineFailureReason.notInstalled,
      DpiComponent.blocked => DpiEngineFailureReason.blocked,
      DpiComponent.unsupported => DpiEngineFailureReason.unsupported,
      DpiComponent.installed || DpiComponent.unknown || null => null,
    };
    if (reason != null) return DpiEngineFailure(reason).localized(l10n);
    return switch (ref.watch(dpiEngineStateControllerProvider)) {
      DpiEngineState.running ||
      DpiEngineState.starting => l10n.dpiProbeCarrying,
      _ => null,
    };
  }

  Future<void> _apply(DpiStrategy strategy) =>
      applyDpiStrategy(context, ref, strategy);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final state = ref.watch(dpiProbeControllerProvider);
    final running = state is DpiProbeRunning;
    final typed = _typed.toSet();
    final names = dpiProbeNames(_names.text);
    final refusal = running ? null : _refusal(l10n);
    final startable = !running && refusal == null && names.isNotEmpty;
    final dropped = typed.length - names.length;
    final covered = ref.watch(privacyHidesProvider(PrivacyCategory.rules));
    // Learned names are not offered: they are mostly telemetry.
    final suggestions = [
      for (final service in ref.watch(dpiServicesControllerProvider))
        if (service.rules.first.value case final name
            when !typed.contains(name))
          name,
    ];

    return AppSection(
      label: l10n.dpiProbeTitle,
      footnote: AppHint(title: l10n.dpiProbeNote),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppTextField(
              header: l10n.dpiProbeName,
              helper: l10n.dpiProbeNameHelper,
              warningText: dropped > 0
                  ? l10n.dpiProbeNamesDropped(dropped)
                  : null,
              privacy: PrivacyCategory.rules,
              hint: 'example.com, example.org',
              controller: _names,
              enabled: !running,
              keyboardType: TextInputType.url,
              onSubmitted: startable ? (_) => _start() : null,
            ),
            if (!running && suggestions.isNotEmpty) ...[
              Wrap(
                spacing: spacing.sm,
                children: [
                  for (final name in suggestions)
                    _Suggestion(
                      name: covered ? PrivateText.dotsFor(name) : name,
                      onTap: () => _suggest(name),
                    ),
                ],
              ),
            ],
            SizedBox(height: spacing.md),
            if (refusal != null) ...[
              AppBanner(kind: AppMessageKind.info, message: refusal),
              SizedBox(height: spacing.md),
            ],
            if (state case final DpiProbeRunning running) ...[
              _ProbeProgress(progress: running.progress),
              SizedBox(height: spacing.md),
            ],
            AppButton(
              label: running ? l10n.dpiProbeStop : l10n.dpiProbeStart,
              variant: running ? AppButtonVariant.text : AppButtonVariant.tonal,
              icon: running ? AppIcons.close : AppIcons.search,
              onPressed: running
                  ? () => unawaited(
                      ref.read(dpiProbeControllerProvider.notifier).stop(),
                    )
                  : startable
                  ? _start
                  : null,
            ),
            if (state case final DpiProbeFinished finished) ...[
              SizedBox(height: spacing.lg),
              _ProbeOutcomes(
                finished: finished,
                current: ref.watch(dpiStrategyControllerProvider),
                onApply: (strategy) => unawaited(_apply(strategy)),
                onDropQuic: () => unawaited(
                  ref.read(dpiProbeControllerProvider.notifier).dropQuic(),
                ),
              ),
            ],
            if (state is DpiProbeCancelled) ...[
              SizedBox(height: spacing.sm),
              AppHint(title: l10n.dpiProbeCancelled),
            ],
            if (state is DpiProbeNetworkChanged) ...[
              SizedBox(height: spacing.md),
              AppBanner(
                kind: AppMessageKind.warning,
                message: l10n.dpiProbeNetworkChanged,
              ),
            ],
            if (state case final DpiProbeFailed failed) ...[
              SizedBox(height: spacing.md),
              AppBanner(
                kind: AppMessageKind.error,
                message: failed.failure.localized(l10n),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Listens alone: the progress moves with every candidate.
class _ProbeProgress extends StatelessWidget {
  const _ProbeProgress({required this.progress});

  final ValueListenable<DpiProbeProgress> progress;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ValueListenableBuilder(
      valueListenable: progress,
      builder: (context, progress, _) => AppProgress(
        value: progress.share,
        label: switch (progress.phase) {
          DpiProbePhase.quick => l10n.dpiProbePhaseQuick(
            progress.done,
            progress.done + progress.pending,
          ),
          DpiProbePhase.confirm => l10n.dpiProbePhaseConfirm(
            progress.done,
            progress.done + progress.pending,
          ),
          DpiProbePhase.quic => l10n.dpiProbePhaseQuic,
        },
      ),
    );
  }
}

/// Drawn as a thin pill inside a full-height target.
class _Suggestion extends StatelessWidget {
  const _Suggestion({required this.name, required this.onTap});

  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Center(
            widthFactor: 1,
            child: Ink(
              decoration: ShapeDecoration(
                color: colors.surfaceRaised,
                shape: const StadiumBorder(),
              ),
              padding: EdgeInsets.symmetric(
                horizontal: spacing.md,
                vertical: spacing.xs,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.addServer, size: 14, color: colors.textMuted),
                  SizedBox(width: spacing.xs),
                  Text(
                    name,
                    style: context.typography.label.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A ranking, so the runner-up is at hand when the first set fails.
class _ProbeOutcomes extends StatelessWidget {
  const _ProbeOutcomes({
    required this.finished,
    required this.current,
    required this.onApply,
    required this.onDropQuic,
  });

  final DpiProbeFinished finished;
  final DpiStrategy current;
  final ValueChanged<DpiStrategy> onApply;
  final VoidCallback onDropQuic;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final top = finished.top;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A search that reached no name has no set to call failed.
        if (finished.answersUntouched ||
            top.isEmpty && finished.reached > 0) ...[
          AppBanner(
            kind: finished.answersUntouched
                ? AppMessageKind.success
                : AppMessageKind.warning,
            message: finished.answersUntouched
                ? l10n.dpiProbeUntouched
                : l10n.dpiProbeNothing,
          ),
          if (top.isNotEmpty) SizedBox(height: spacing.md),
        ],
        if (top.isNotEmpty) ...[
          Text(l10n.dpiProbeTop, style: context.typography.label),
          SizedBox(height: spacing.xs),
          for (final (index, score) in top.indexed)
            _ProbeScoreRow(
              place: index + 1,
              score: score,
              names: finished.reached,
              current: score.strategy == current,
              onApply: () => onApply(score.strategy),
            ),
        ],
        if (finished.quic.isNotEmpty || finished.quicUnchecked.isNotEmpty) ...[
          SizedBox(height: spacing.md),
          _QuicLine(finished: finished, onDrop: onDropQuic),
        ],
        SizedBox(height: spacing.md),
        _Coverage(finished: finished),
        SizedBox(height: spacing.xs),
        AppHint(title: l10n.dpiProbeTcpOnlyShort, text: l10n.dpiProbeTcpOnly),
      ],
    );
  }
}

/// What was measured apart from what was not: a set never asked on a name has
/// neither passed nor failed it.
class _Coverage extends StatelessWidget {
  const _Coverage({required this.finished});

  final DpiProbeFinished finished;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final muted = context.typography.label.copyWith(
      color: context.colors.textMuted,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.dpiProbeMeasured(finished.measured), style: muted),
        if (finished.skipped > 0)
          Text(l10n.dpiProbeSkipped(finished.skipped), style: muted),
        if (finished.unreachable.length > finished.spoofed.length)
          Text(
            l10n.dpiProbeUnreachable(
              finished.unreachable.length - finished.spoofed.length,
              finished.names.length,
            ),
            style: context.typography.body,
          ),
        if (finished.spoofed.isNotEmpty)
          Text(
            l10n.dpiProbeSpoofed(
              finished.spoofed.length,
              finished.names.length,
            ),
            style: context.typography.body,
          ),
      ],
    );
  }
}

/// Dropping QUIC costs HTTP/3 on the names that still pass it, so the person
/// decides.
class _QuicLine extends StatelessWidget {
  const _QuicLine({required this.finished, required this.onDrop});

  final DpiProbeFinished finished;
  final VoidCallback onDrop;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final silenced = finished.quicSilenced.length;
    final passed = finished.quicPassed;
    final unchecked = finished.quicUnchecked.length;
    final names = finished.names.length;
    final undeclared = finished.quicUndeclared.length;
    final tested = finished.quic.length - undeclared;
    final muted = context.typography.label.copyWith(
      color: context.colors.textMuted,
    );
    final offersDrop =
        silenced > 0 && !finished.quicDropped && finished.top.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (offersDrop)
          AppBanner(
            kind: AppMessageKind.warning,
            title: l10n.dpiProbeQuicSilenced(silenced, tested),
            message: l10n.dpiProbeQuicDropMessage,
            action: AppButton(
              label: l10n.dpiProbeQuicDrop,
              variant: AppButtonVariant.tonal,
              onPressed: onDrop,
            ),
          )
        else if (silenced > 0)
          Text(
            l10n.dpiProbeQuicSilenced(silenced, tested),
            style: context.typography.body,
          )
        else if (passed > 0)
          Text(
            passed == names
                ? l10n.dpiProbeQuicPasses
                : l10n.dpiProbeQuicPassesSome(passed, names),
            style: context.typography.body,
          ),
        if (unchecked > 0)
          Text(
            l10n.dpiProbeQuicUnchecked(unchecked, names),
            style: context.typography.body,
          ),
        if (finished.quicVersionFiltered.length case final filtered
            when filtered > 0)
          Text(l10n.dpiProbeQuicVersionFiltered(filtered), style: muted),
        if (finished.quicOpenedByPrelude.length case final opened
            when opened > 0)
          Text(l10n.dpiProbeQuicPrelude(opened), style: muted),
        if (undeclared > 0)
          Text(l10n.dpiProbeQuicUndeclared(undeclared), style: muted),
        if (silenced > 0 && !offersDrop) ...[
          SizedBox(height: context.spacing.xs),
          Text(
            finished.quicDropped
                ? l10n.dpiProbeQuicDropped
                : l10n.dpiProbeQuicDropMessage,
            style: muted,
          ),
        ],
      ],
    );
  }
}

class _ProbeScoreRow extends StatelessWidget {
  const _ProbeScoreRow({
    required this.place,
    required this.score,
    required this.names,
    required this.current,
    required this.onApply,
  });

  final int place;
  final DpiProbeScore score;
  final int names;
  final bool current;
  final VoidCallback onApply;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final share = score.tried == 0 ? 0.0 : score.succeeded / score.tried;

    return Padding(
      padding: EdgeInsets.symmetric(vertical: spacing.xs),
      child: Row(
        children: [
          SizedBox(
            width: spacing.xl,
            child: Text(
              '$place',
              style: context.typography.subtitle.copyWith(
                color: place == 1 ? colors.accentText : colors.textMuted,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  dpiStrategyLabel(score.strategy, l10n),
                  style: context.typography.body,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                SizedBox(height: spacing.xs),
                ClipRRect(
                  borderRadius: context.radii.pillAll,
                  child: LinearProgressIndicator(
                    value: share,
                    minHeight: 4,
                    backgroundColor: colors.surfaceRaised,
                    color: share == 1 ? colors.success : colors.warning,
                  ),
                ),
                SizedBox(height: spacing.xs),
                Text(
                  l10n.dpiProbeScore(
                    score.namesPassed,
                    names,
                    score.succeeded,
                    score.tried,
                    score.elapsed.inMilliseconds,
                  ),
                  style: context.typography.label.copyWith(
                    color: colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: spacing.sm),
          if (current)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: spacing.md),
              child: Text(
                l10n.dpiProbeCurrent,
                style: context.typography.label.copyWith(
                  color: colors.accentText,
                ),
              ),
            )
          else
            TextButton(onPressed: onApply, child: Text(l10n.dpiProbeApply)),
        ],
      ),
    );
  }
}
