import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/result.dart';
import '../../data/install/amnezia_dns_upstream.dart';
import '../../data/install/dns_configurator.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_stage.dart';
import '../settings/dns_providers.dart';

/// Whether the server reaches what AmneziaDNS asks, and if not, which side
/// refuses: a line in its tone, asked again from the group's label.
class AmneziaDnsHealth extends ConsumerWidget {
  const AmneziaDnsHealth({
    required this.serverId,
    required this.health,
    required this.forwarding,
    required this.checking,
    this.silent = const {},
    super.key,
  });

  final String serverId;

  /// Null while the probes still run.
  final Result<DnsHealth>? health;
  final Result<AmneziaDnsForwarding> forwarding;
  final bool checking;

  /// The resolvers that did not answer asked alone. The rest of the set did.
  final Set<UpstreamResolver> silent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final recursive = switch (forwarding) {
      Success(:final value) => value.recursive,
      Failure() => false,
    };

    return AppSection(
      label: l10n.dnsHealthTitle,
      action: AppButton(
        label: l10n.dnsUpstreamRecheck,
        icon: AppIcons.refresh,
        variant: AppButtonVariant.text,
        loading: checking,
        onPressed: checking
            ? null
            : () => ref.invalidate(amneziaDnsReadingProvider(serverId)),
      ),
      child: AppCard(
        child: switch (health) {
          null => AppProgress(label: l10n.dnsUpstreamChecking),
          Success(value: DnsHealth.ready)
              when silent.isNotEmpty && !recursive =>
            AppStatusLine(
              tone: AppStatusTone.warning,
              text: l10n.dnsUpstreamPartlyAnswered(
                _resolverCount(forwarding) - silent.length,
                _resolverCount(forwarding),
              ),
            ),
          Success(:final value) => AppStatusLine(
            tone: switch (value) {
              DnsHealth.ready => AppStatusTone.good,
              DnsHealth.upstreamUnchecked => AppStatusTone.neutral,
              DnsHealth.down => AppStatusTone.danger,
              _ => AppStatusTone.warning,
            },
            text: switch (value) {
              DnsHealth.ready =>
                recursive
                    ? l10n.dnsUpstreamReadyRecursive
                    : l10n.dnsUpstreamReady,
              DnsHealth.upstreamClosed => l10n.dnsUpstreamClosed,
              DnsHealth.upstreamUnanswered => l10n.dnsUpstreamUnanswered,
              DnsHealth.upstreamSilent => l10n.dnsUpstreamSilent,
              DnsHealth.rootsClosed => l10n.dnsUpstreamRootsClosed,
              DnsHealth.rootsSilent => l10n.dnsUpstreamRootsSilent,
              DnsHealth.dnssecBogus => l10n.dnsUpstreamDnssecBogus,
              DnsHealth.dnssecClock => l10n.dnsUpstreamDnssecClock,
              DnsHealth.upstreamUnchecked => l10n.dnsUpstreamUnchecked,
              DnsHealth.upstreamUnconfirmed => l10n.dnsUpstreamUnconfirmed,
              DnsHealth.down => l10n.failureServerResolverDown,
            },
          ),
          Failure(:final failure) => AppStatusLine(
            tone: AppStatusTone.warning,
            text: failure.localized(l10n),
          ),
        },
      ),
    );
  }
}

int _resolverCount(Result<AmneziaDnsForwarding> forwarding) =>
    switch (forwarding) {
      Success(:final value) => value.upstream?.resolvers.length ?? 0,
      Failure() => 0,
    };
