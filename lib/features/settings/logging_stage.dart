import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/setting_links.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/limit_text.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../traffic/traffic_providers.dart';
import 'logging_providers.dart';
import 'settings_providers.dart';

/// The switch, with the end of the log in its status and how long it is kept
/// and, where the tunnel keeps a file of its own, its bound below. Both are
/// chosen with the log off too, so its lifetime is set before it starts.
class LoggingStage extends ConsumerWidget {
  const LoggingStage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final enabled = ref.watch(loggingEnabledControllerProvider);
    final until = ref.watch(loggingUntilProvider);
    final lifetime = ref.watch(loggingLifetimeControllerProvider);
    final bounded = ref.watch(tunnelChannelProvider).boundsLogSize;
    final status = switch ((enabled, until)) {
      (false, _) when ref.watch(onDesktopHostProvider) =>
        l10n.loggingOffDesktop,
      (false, _) => l10n.loggingOff,
      (true, final DateTime end) => _onUntil(context, l10n, end),
      (true, null) when lifetime.duration == null => l10n.loggingOnUnlimited,
      (true, null) => l10n.loggingOn,
    };
    void keeping() => unawaited(
      showAppSheet<void>(
        context: context,
        title: l10n.loggingLifetimeTitle,
        builder: (_) => const _KeepingSheet(),
      ),
    );

    final stage = AppStage(
      title: l10n.loggingEnabled,
      status: status,
      tone: enabled ? AppStatusTone.good : AppStatusTone.neutral,
      onStatusTap: keeping,
      statusTapHint: l10n.loggingLifetimeTitle,
      value: enabled,
      onChanged: (value) => unawaited(
        ref.read(loggingEnabledControllerProvider.notifier).set(enabled: value),
      ),
      child: AppEvenRow(
        children: [
          AppStageWell(
            icon: AppIcons.deadline,
            title: _lifetimeLabel(l10n, lifetime),
            detail: l10n.loggingLifetimeDetail,
            onTap: keeping,
          ),
          if (bounded)
            AppStageWell(
              icon: AppIcons.quota,
              title: _sizeText(l10n, ref),
              detail: l10n.loggingSizeDetail,
              onTap: keeping,
            ),
        ],
      ),
    );
    final timed = SettingAnchor(
      link: SettingLink.diagnosticsLoggingLifetime,
      child: stage,
    );
    return SettingAnchor(
      link: SettingLink.diagnosticsLogging,
      child: bounded
          ? SettingAnchor(
              link: SettingLink.diagnosticsLoggingSizeLimit,
              child: timed,
            )
          : timed,
    );
  }
}

String _sizeText(AppLocalizations l10n, WidgetRef ref) {
  final bound = formatVolume(
    l10n,
    ref.watch(logSizeLimitControllerProvider).bytes,
  );
  return switch (ref.watch(tunnelLogBytesProvider)) {
    final int used => l10n.loggingSizeUsed(formatVolume(l10n, used), bound),
    null => bound,
  };
}

String _onUntil(BuildContext context, AppLocalizations l10n, DateTime end) {
  final local = end.toLocal();
  final material = MaterialLocalizations.of(context);
  return l10n.loggingOnUntil(
    material.formatShortMonthDay(local),
    material.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    ),
  );
}

String _lifetimeLabel(AppLocalizations l10n, LoggingLifetime lifetime) =>
    switch (lifetime) {
      LoggingLifetime.hour => l10n.loggingLifetimeHour,
      LoggingLifetime.day => l10n.loggingLifetimeDay,
      LoggingLifetime.week => l10n.loggingLifetimeWeek,
      LoggingLifetime.twoWeeks => l10n.loggingLifetimeTwoWeeks,
      LoggingLifetime.month => l10n.loggingLifetimeMonth,
      LoggingLifetime.unlimited => l10n.loggingLifetimeUnlimited,
    };

/// A pick takes effect at once. With the lifetime alone it also closes the
/// sheet, with the bound below there is a second choice to make.
class _KeepingSheet extends ConsumerWidget {
  const _KeepingSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final bounded = ref.watch(tunnelChannelProvider).boundsLogSize;
    final bound = ref.watch(logSizeLimitControllerProvider);
    final used = ref.watch(tunnelLogBytesProvider);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppChoiceList<LoggingLifetime>(
          flush: true,
          choices: [
            for (final lifetime in LoggingLifetime.values)
              AppChoice(value: lifetime, title: _lifetimeLabel(l10n, lifetime)),
          ],
          value: ref.watch(loggingLifetimeControllerProvider),
          onChanged: (picked) {
            unawaited(
              ref.read(loggingLifetimeControllerProvider.notifier).set(picked),
            );
            if (!bounded) Navigator.of(context).pop();
          },
        ),
        AppHint(title: l10n.loggingLifetimeHint),
        if (bounded) ...[
          AppSectionHeader(
            title: switch (used) {
              final int bytes =>
                '${l10n.loggingSizeTitle} · '
                    '${l10n.loggingSizeUsed(formatVolume(l10n, bytes), formatVolume(l10n, bound.bytes))}',
              null => l10n.loggingSizeTitle,
            },
          ),
          AppChoiceList<LogSizeLimit>(
            flush: true,
            choices: [
              for (final limit in LogSizeLimit.values)
                AppChoice(value: limit, title: formatVolume(l10n, limit.bytes)),
            ],
            value: bound,
            onChanged: (picked) => unawaited(
              ref.read(logSizeLimitControllerProvider.notifier).set(picked),
            ),
          ),
        ],
      ],
    );
  }
}
