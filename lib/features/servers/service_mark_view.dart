import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/traffic/service_availability.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_stage.dart';
import 'protocol_chip.dart';
import 'service_mark_providers.dart';

String serviceName(AppLocalizations l10n, CheckedService service) =>
    switch (service) {
      CheckedService.chatGpt => l10n.serviceNameChatGpt,
      CheckedService.claude => l10n.serviceNameClaude,
      CheckedService.gemini => l10n.serviceNameGemini,
      CheckedService.youTubePremium => l10n.serviceNameYouTubePremium,
      CheckedService.netflix => l10n.serviceNameNetflix,
      CheckedService.spotify => l10n.serviceNameSpotify,
    };

String serviceVerdict(AppLocalizations l10n, ServiceReach reach) =>
    switch (reach) {
      ServiceReach.available => l10n.serviceReachAvailable,
      ServiceReach.unsupported => l10n.serviceReachUnsupported,
      ServiceReach.unanswered => l10n.serviceReachUnanswered,
      ServiceReach.pastTunnel => l10n.serviceReachPastTunnel,
    };

AppStatusTone toneOfServices(Iterable<ServiceAnswer> answers) {
  final reaches = {
    for (final answer in answers)
      if (answer.reach != ServiceReach.pastTunnel) answer.reach,
  };
  if (reaches.isEmpty) return AppStatusTone.neutral;
  if (reaches.every((reach) => reach == ServiceReach.available)) {
    return AppStatusTone.good;
  }
  if (!reaches.contains(ServiceReach.available)) return AppStatusTone.danger;
  return AppStatusTone.warning;
}

/// How many services let the server in, by the last check. Nothing for a
/// server never checked.
class ServiceMarkCount extends ConsumerWidget {
  const ServiceMarkCount({
    required this.serverId,
    this.figure = true,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  final String serverId;

  /// The icon alone where the row has no room.
  final bool figure;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mark = ref.watch(
      serviceMarksProvider.select((marks) => marks[serverId]),
    );
    if (mark == null || mark.answers.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final available = mark.answers
        .where((answer) => answer.reach == ServiceReach.available)
        .length;
    final color = toneOfServices(mark.answers).color(context.colors);
    final date = DateFormat.yMMMd(Localizations.localeOf(context).toString());

    return Padding(
      padding: padding,
      child: DetailedMark(
        action: l10n.serviceMarkAction,
        detail: (
          title: l10n.serviceMarkAt(date.format(mark.at.toLocal())),
          lines: [
            for (final (:service, :reach, region: _) in mark.answers)
              '${serviceName(l10n, service)}: ${serviceVerdict(l10n, reach)}',
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.site, size: AppIconSize.sm, color: color),
            if (figure) ...[
              SizedBox(width: context.spacing.xs),
              Text(
                l10n.serviceMarkCount(available, mark.answers.length),
                style: context.typography.label.copyWith(color: color),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
