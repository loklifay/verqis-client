import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/diagnostics/server_speed.dart';
import '../../data/install/tunnel_download.dart';
import '../../domain/network/trusted_network.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../networks/trusted_networks_providers.dart';
import 'server_speed_providers.dart';

class ServerSpeedScreen extends ConsumerWidget {
  const ServerSpeedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final run = ref.watch(serverSpeedControllerProvider);
    final running = run?.running ?? false;
    final rounds = run?.result?.uploadRounds ?? const <PostedRound>[];

    return AppScreen(
      title: l10n.screenServerSpeed,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ResultStage(
                run: run,
                onCopy: run == null || running
                    ? null
                    : () => unawaited(copyText(ref, l10n, run.text)),
              ),
              SizedBox(height: spacing.md),
              AppButton(
                label: l10n.serverSpeedRun,
                icon: AppIcons.measure,
                expand: true,
                loading: running,
                onPressed: running ? null : () => unawaited(_run(context, ref)),
              ),
              SizedBox(height: spacing.sm),
              AppHint(
                title: l10n.serverSpeedIntroTitle,
                text: l10n.serverSpeedIntro,
              ),
            ],
          ),
          // One round says nothing about how the link climbed.
          if (rounds.length > 1)
            AppSection(
              label: l10n.serverSpeedUploadRounds,
              footnote: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppHint(title: l10n.serverSpeedRoundsHint),
                  if (rounds.any((round) => round.sample == null))
                    AppHint(title: l10n.serverSpeedRoundsUncountedNote),
                ],
              ),
              child: AppCard(child: _UploadRounds(rounds)),
            ),
        ],
      ),
    );
  }

  Future<void> _run(BuildContext context, WidgetRef ref) async {
    final l10n = AppLocalizations.of(context);
    ref.invalidate(currentNetworkProvider);
    final network = await ref.read(currentNetworkProvider.future);
    if (!context.mounted) return;
    if (network?.fingerprint.transport == NetworkTransport.cellular) {
      final confirmed = await showAppConfirm(
        context: context,
        title: l10n.serverSpeedCellularTitle,
        message: l10n.serverSpeedCellularBody(serverSpeedMegabytes),
        icon: AppIcons.transportMobile,
        confirmLabel: l10n.serverSpeedCellularGo,
        cancelLabel: l10n.commonCancel,
      );
      if (!confirmed) return;
    }
    await ref.read(serverSpeedControllerProvider.notifier).run();
  }
}

/// Where the measurement stands: the phase while it runs, why it was not
/// taken, or both speeds with the answer times under them.
class _ResultStage extends StatelessWidget {
  const _ResultStage({required this.run, required this.onCopy});

  final ServerSpeedRun? run;
  final VoidCallback? onCopy;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final result = run?.result;
    final (status, tone) = switch ((run, result)) {
      (null, _) => (l10n.serverSpeedNotYet, AppStatusTone.neutral),
      (final ServerSpeedRun run, null) => (
        switch (run.phase) {
          ServerSpeedPhase.idle => l10n.serverSpeedIdle,
          ServerSpeedPhase.download => l10n.serverSpeedLoaded,
          ServerSpeedPhase.upload => l10n.serverSpeedUploading,
          ServerSpeedPhase.preparing || null => l10n.serverSpeedPreparing,
        },
        AppStatusTone.neutral,
      ),
      (_, ServerSpeed(:final ServerSpeedRefusal refusal)) => (
        _refusal(refusal, l10n),
        switch (refusal) {
          ServerSpeedRefusal.noEmitter ||
          ServerSpeedRefusal.unanswered => AppStatusTone.danger,
          ServerSpeedRefusal.sessionChanged => AppStatusTone.warning,
          _ => AppStatusTone.neutral,
        },
      ),
      (_, ServerSpeed()) => (l10n.serverSpeedMeasured, AppStatusTone.good),
    };
    final copy = onCopy;

    return AppStage(
      title: l10n.serverSpeedResultTitle,
      status: status,
      tone: tone,
      trailing: copy == null
          ? null
          : AppIconButton(
              icon: AppIcons.copy,
              tooltip: l10n.networkCheckCopy,
              onPressed: copy,
            ),
      child: switch (result) {
        ServerSpeed(
          refusal: null,
          :final download,
          :final upload,
          :final idle,
          :final downloading,
          :final uploading,
          :final underLoad,
          :final riseUnder,
        ) =>
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppEvenRow(
                children: [
                  AppStageWell(
                    icon: AppIcons.download,
                    title: _rate(download, l10n),
                    detail: l10n.serverSpeedDownload,
                  ),
                  AppStageWell(
                    icon: AppIcons.upload,
                    title: _rate(upload, l10n),
                    detail: l10n.serverSpeedUpload,
                  ),
                ],
              ),
              SizedBox(height: spacing.md),
              _TimeRow(
                title: l10n.serverSpeedIdleResponse,
                value: _times(idle, l10n),
              ),
              _TimeRow(
                title: l10n.serverSpeedDownloadResponse,
                value: _times(downloading, l10n, rise: riseUnder(downloading)),
              ),
              _TimeRow(
                title: l10n.serverSpeedUploadResponse,
                value: _times(uploading, l10n, rise: riseUnder(uploading)),
              ),
              SizedBox(height: spacing.sm),
              switch (underLoad) {
                AnswersUnderLoad.slowed => AppStatusLine(
                  text: l10n.serverSpeedBloatShort,
                  tone: AppStatusTone.warning,
                  details: l10n.serverSpeedBloat,
                ),
                AnswersUnderLoad.held => AppStatusLine(
                  text: l10n.serverSpeedSteady,
                  tone: AppStatusTone.good,
                ),
                AnswersUnderLoad.unknown => AppStatusLine(
                  text: l10n.serverSpeedLoadUnknown,
                  tone: AppStatusTone.neutral,
                ),
              },
            ],
          ),
        _ => null,
      },
    );
  }

  static String _rate(SpeedSample? sample, AppLocalizations l10n) =>
      switch (sample) {
        null => l10n.serverSpeedTooLittle,
        final SpeedSample sample => l10n.serverSpeedMbps(
          _megabits(sample.megabitsPerSecond),
        ),
      };

  static String _times(
    ResponseTimes? times,
    AppLocalizations l10n, {
    Duration? rise,
  }) {
    final median = times?.median;
    if (times == null || median == null) return l10n.serverSpeedNoAnswers;
    final jitter = times.jitter;
    return [
      l10n.serverSpeedMilliseconds(median.inMilliseconds),
      if (rise != null)
        rise.inMilliseconds > 0
            ? l10n.serverSpeedSlower(rise.inMilliseconds)
            : l10n.serverSpeedNotSlower,
      if (jitter != null) l10n.serverSpeedJitter(jitter.inMilliseconds),
      if (times.lost > 0) l10n.serverSpeedLost(times.lost, times.asked),
    ].join(' · ');
  }

  static String _refusal(ServerSpeedRefusal refusal, AppLocalizations l10n) =>
      switch (refusal) {
        ServerSpeedRefusal.noSession => l10n.serverSpeedNoSession,
        ServerSpeedRefusal.sessionChanged => l10n.serverSpeedSessionChanged,
        ServerSpeedRefusal.proxyMode => l10n.serverSpeedProxy,
        ServerSpeedRefusal.chained => l10n.serverSpeedChained,
        ServerSpeedRefusal.notOwnServer => l10n.serverSpeedNotOwn,
        ServerSpeedRefusal.noAccess => l10n.serverSpeedNoAccess,
        ServerSpeedRefusal.routedPast => l10n.serverSpeedRoutedPast,
        ServerSpeedRefusal.noEmitter => l10n.serverSpeedNoEmitter,
        ServerSpeedRefusal.unanswered => l10n.serverSpeedUnanswered,
      };
}

String _megabits(double value) => value.toStringAsFixed(value < 10 ? 1 : 0);

/// The name keeps its width, the times wrap at the end of the line.
class _TimeRow extends StatelessWidget {
  const _TimeRow({required this.title, required this.value});

  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final style = context.typography.label;
    return MergeSemantics(
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: spacing.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: Text(
                title,
                style: style.copyWith(color: context.colors.textSecondary),
              ),
            ),
            SizedBox(width: spacing.md),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: style.copyWith(
                  color: context.colors.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A bar per round: whether the link kept climbing as the rounds doubled, or
/// where it stopped.
class _UploadRounds extends StatelessWidget {
  const _UploadRounds(this.rounds);

  final List<PostedRound> rounds;

  static const double _barsHeight = 72;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final colors = context.colors;
    final label = context.typography.label;
    final rates = [for (final round in rounds) round.sample?.megabitsPerSecond];

    Widget columns(List<String> texts, Color color) => Row(
      children: [
        for (final text in texts)
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(text, style: label.copyWith(color: color)),
            ),
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          container: true,
          label: [
            for (final round in rounds)
              switch (round.sample) {
                null => l10n.serverSpeedRoundUncounted(round.mebibytes),
                final SpeedSample sample => l10n.serverSpeedRoundCounted(
                  round.mebibytes,
                  _megabits(sample.megabitsPerSecond),
                ),
              },
          ].join('; '),
          child: ExcludeSemantics(
            child: Column(
              children: [
                columns([
                  for (final rate in rates)
                    rate == null ? '—' : _megabits(rate),
                ], colors.textSecondary),
                SizedBox(height: spacing.xs),
                SizedBox(
                  height: _barsHeight,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: _RoundBars(
                      rates: rates,
                      fill: colors.accentText,
                      outline: colors.textMuted,
                      direction: Directionality.of(context),
                    ),
                  ),
                ),
                SizedBox(height: spacing.xs),
                columns([
                  for (final round in rounds) round.mebibytes,
                ], colors.textMuted),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _RoundBars extends CustomPainter {
  const _RoundBars({
    required this.rates,
    required this.fill,
    required this.outline,
    required this.direction,
  });

  /// Null for a round the server did not count.
  final List<double?> rates;
  final Color fill;
  final Color outline;

  /// The labels sit in a [Row], which turns around in RTL, and the bars follow.
  final TextDirection direction;

  /// An uncounted round has no height of its own: a low outline.
  static const double _uncountedShare = 0.25;

  @override
  void paint(Canvas canvas, Size size) {
    final column = size.width / rates.length;
    final barWidth = column * 0.6;
    final peak = rates.nonNulls.fold<double>(0, max);
    final radius = Radius.circular(barWidth / 6);
    final filled = Paint()..color = fill;
    final stroked = Paint()
      ..color = outline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    for (final (index, rate) in rates.indexed) {
      final slot = direction == TextDirection.rtl
          ? rates.length - 1 - index
          : index;
      final left = slot * column + (column - barWidth) / 2;
      final height = rate == null
          ? size.height * _uncountedShare
          : peak <= 0
          ? 2.0
          : max(2.0, rate / peak * size.height);
      final bar = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, size.height - height, barWidth, height),
        radius,
      );
      canvas.drawRRect(bar, rate == null ? stroked : filled);
    }
  }

  @override
  bool shouldRepaint(_RoundBars oldDelegate) =>
      fill != oldDelegate.fill ||
      outline != oldDelegate.outline ||
      direction != oldDelegate.direction ||
      !listEquals(rates, oldDelegate.rates);
}
