import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/traffic/dns_transport_effect.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/ipv6_mode.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../home/connection_providers.dart';
import '../home/tunnel_exit_providers.dart';
import '../servers/servers_providers.dart';
import '../settings/dns_transport_labels.dart';
import '../settings/ipv6_in_effect_caption.dart';
import '../settings/session_settings_note.dart';
import 'kill_switch_in_force.dart';
import 'traffic_providers.dart';

/// What the session is doing, as opposed to what the settings say.
class SessionStateCard extends ConsumerWidget {
  const SessionStateCard({super.key, this.omitsEmptyTunnel = false});

  /// Set where the screen already warns of it with the fix at hand.
  final bool omitsEmptyTunnel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final rows = <_SessionFact>[
      if (!omitsEmptyTunnel) ..._emptyTunnelRows(ref, l10n),
      ..._ipv6Rows(ref, l10n),
      ..._nameRows(ref, l10n),
      ..._nameSourceRows(ref, l10n),
      ..._resolverRows(ref, l10n),
      ..._transportRows(ref, l10n),
      ..._postQuantumRows(ref, l10n),
      ..._strictSplitRows(ref, l10n),
      ..._appBlockRows(ref, l10n),
      ..._killSwitchRows(ref, l10n),
      if (_killSwitchPrograms(ref) case final programs?)
        _SessionFact(
          kind: AppMessageKind.info,
          summary: l10n.sessionStateKillSwitchPrograms(programs),
        ),
      ..._invisibilityRows(ref, l10n),
      ..._exitRows(ref, l10n),
    ];
    if (rows.isEmpty) return const SessionSettingsNote();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SessionSettingsNote(
          padding: EdgeInsets.only(bottom: context.spacing.md),
        ),
        AppSection(
          label: l10n.sessionStateTitle,
          child: AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: context.spacing.xs,
              children: [for (final fact in rows) _SessionRow(fact: fact)],
            ),
          ),
        ),
      ],
    );
  }

  /// What it protects against is in the paragraph, so the line promises no more than the key does.
  List<_SessionFact> _postQuantumRows(WidgetRef ref, AppLocalizations l10n) =>
      switch (ref.watch(
        tunnelStatisticsControllerProvider.select(
          (statistics) => statistics.postQuantum,
        ),
      )) {
        PostQuantumState.off => const [],
        PostQuantumState.negotiating => [
          _SessionFact(
            kind: AppMessageKind.info,
            summary: l10n.sessionStatePostQuantumNegotiating,
          ),
        ],
        PostQuantumState.active => [
          _SessionFact(
            kind: AppMessageKind.success,
            summary: l10n.sessionStatePostQuantumActive,
            details: l10n.sessionStatePostQuantumActiveMessage,
          ),
        ],
        PostQuantumState.fallback => [
          _SessionFact(
            kind: AppMessageKind.info,
            summary: l10n.sessionStatePostQuantumFallback,
            details: l10n.sessionStatePostQuantumFallbackMessage,
          ),
        ],
        PostQuantumState.keyShareHybrid => [
          _SessionFact(
            kind: AppMessageKind.success,
            summary: l10n.sessionStateKeyShareHybrid,
            details: l10n.sessionStateKeyShareHybridMessage,
          ),
        ],
        PostQuantumState.keyShareClassical => [
          _SessionFact(
            kind: AppMessageKind.info,
            summary: l10n.sessionStateKeyShareClassical,
            details: l10n.sessionStateKeyShareClassicalMessage,
          ),
        ],
      };

  /// Only the gap: a strict mode in force is what the switch already says.
  List<_SessionFact> _strictSplitRows(WidgetRef ref, AppLocalizations l10n) =>
      switch (ref.watch(
        tunnelStatisticsControllerProvider.select(
          (statistics) => statistics.strictSplit,
        ),
      )) {
        StrictSplitState.off || StrictSplitState.active => const [],
        StrictSplitState.unsupported => [
          _SessionFact(
            kind: AppMessageKind.warning,
            summary: l10n.sessionStateStrictSplitUnsupported,
            details: l10n.sessionStateStrictSplitUnsupportedMessage,
          ),
        ],
        StrictSplitState.blind => [
          _SessionFact(
            kind: AppMessageKind.error,
            summary: l10n.sessionStateStrictSplitBlind,
            details: l10n.sessionStateStrictSplitBlindMessage,
          ),
        ],
      };

  /// Only the gap: blocked apps in force are what their list already says.
  List<_SessionFact> _appBlockRows(WidgetRef ref, AppLocalizations l10n) =>
      switch (ref.watch(sessionAppBlockProvider)) {
        AppBlockState.off => const [],
        AppBlockState.active => [
          if (ref.watch(appBlockShortfallControllerProvider) case (
            :final named,
            :final asked,
          ))
            _SessionFact(
              kind: AppMessageKind.warning,
              summary: l10n.sessionStateAppBlockShort(named, asked),
              details: l10n.sessionStateAppBlockShortMessage,
            ),
        ],
        AppBlockState.unsupported => [
          _SessionFact(
            kind: AppMessageKind.warning,
            summary: l10n.sessionStateAppBlockUnsupported,
            details: l10n.sessionStateAppBlockUnsupportedMessage,
          ),
        ],
        AppBlockState.failed => [
          _SessionFact(
            kind: AppMessageKind.error,
            summary: l10n.sessionStateAppBlockFailed,
            details: l10n.sessionStateAppBlockFailedMessage,
          ),
        ],
      };

  /// First: every other row describes a session that carries something.
  List<_SessionFact> _emptyTunnelRows(WidgetRef ref, AppLocalizations l10n) =>
      switch (ref.watch(unusedTunnelProvider)) {
        UnusedTunnel.no => const [],
        // Apps chosen «through the tunnel» enter it and the default sends them back past it.
        UnusedTunnel.carriesNothing => [
          _SessionFact(
            kind: AppMessageKind.warning,
            summary: l10n.sessionStateTunnelEmpty,
            details: _appsChosenIntoTunnel(ref)
                ? l10n.sessionStateTunnelEmptyAppsMessage
                : l10n.sessionStateTunnelEmptyMessage,
          ),
        ],
        UnusedTunnel.choiceIgnored => [
          _SessionFact(
            kind: AppMessageKind.warning,
            summary: l10n.sessionStateDefaultIdle,
            details: l10n.sessionStateDefaultIdleMessage,
          ),
        ],
      };

  /// Whether a non-empty «only these» application list points into a tunnel the
  /// default direction then empties. Only Android reaches this: the desktop
  /// routes those processes in itself, and its row is suppressed upstream.
  bool _appsChosenIntoTunnel(WidgetRef ref) => ref
      .watch(effectiveTrafficPolicyProvider)
      .appsOnlyListed(onDesktop: ref.watch(onDesktopHostProvider));

  bool _systemDns(WidgetRef ref) => systemDnsActs(
    ref.watch(effectiveTrafficPolicyProvider).systemDns,
    onDesktop: ref.watch(onDesktopHostProvider),
    protocol: ref.watch(activeProtocolProvider),
  );

  /// The second address family's route where it differs from the default of
  /// dropping it. Read off the running session's routes, not the pending mode.
  List<_SessionFact> _ipv6Rows(WidgetRef ref, AppLocalizations l10n) {
    final ipv6 = ref.watch(ipv6InEffectProvider);
    if (ipv6.unread) {
      return [
        _SessionFact(
          kind: AppMessageKind.info,
          summary: l10n.sessionStateIpv6Unread,
          details: l10n.connectionIpv6InEffectUnread(
            ipv6StateLabel(l10n, ipv6.mode),
          ),
        ),
      ];
    }
    if (ipv6.mode == Ipv6Mode.tunnel) {
      return [
        _SessionFact(
          kind: AppMessageKind.success,
          summary: l10n.sessionStateIpv6Tunnel,
        ),
      ];
    }
    if (ipv6.mode == Ipv6Mode.bypass && !ipv6.ownRoutes) {
      return [
        _SessionFact(
          kind: AppMessageKind.info,
          summary: l10n.sessionStateIpv6Bypass,
          details: l10n.sessionStateIpv6BypassMessage,
        ),
      ];
    }
    return const [];
  }

  List<_SessionFact> _nameRows(WidgetRef ref, AppLocalizations l10n) {
    final routing = ref.watch(nameRoutingStateControllerProvider);
    // The config answers before connecting, the guard seconds after.
    final bypass = ref.watch(nameBypassSessionProvider);
    final guard = ref.watch(dnsGuardControllerProvider);

    // This mode carries the network's resolvers, so the name rows would be untrue.
    if (_systemDns(ref)) {
      return [
        if (guard == DnsGuard.failed)
          _SessionFact(
            kind: AppMessageKind.warning,
            summary: l10n.sessionStateNamesLeaking,
            details: l10n.splitBypassLeakMessage,
          )
        else
          _SessionFact(
            kind: AppMessageKind.info,
            summary: l10n.dnsSystemTitle,
            details: l10n.dnsSystemWarning,
          ),
      ];
    }

    return [
      ...switch (routing) {
        NameRoutingState.off => const <_SessionFact>[],
        NameRoutingState.active => [
          _SessionFact(
            kind: AppMessageKind.success,
            summary: l10n.sessionStateNamesActing,
          ),
        ],
        NameRoutingState.degraded => [
          _SessionFact(
            kind: AppMessageKind.warning,
            summary: l10n.sessionStateNamesPartly,
            details: l10n.sessionStateNamesPartlyMessage,
          ),
        ],
        NameRoutingState.failed => [
          _SessionFact(
            kind: AppMessageKind.warning,
            summary: l10n.sessionStateNamesIdle,
            details: l10n.splitRuleIdleMessage,
          ),
        ],
        NameRoutingState.retrying => [
          _SessionFact(
            kind: AppMessageKind.warning,
            summary: l10n.sessionStateNamesIdle,
            details: l10n.sessionStateRoutesOwedMessage,
          ),
        ],
      },
      if (bypass || guard != DnsGuard.off)
        switch (guard) {
          DnsGuard.failed => _SessionFact(
            kind: AppMessageKind.warning,
            summary: l10n.sessionStateNamesLeaking,
            details: l10n.splitBypassLeakMessage,
          ),
          DnsGuard.active => _SessionFact(
            kind: AppMessageKind.success,
            summary: l10n.sessionStateNamesInside,
            details:
                '${l10n.splitBypassRoutesMessage}\n\n'
                '${l10n.sessionStateDohBlockedMessage}',
          ),
          DnsGuard.off => _SessionFact(
            kind: AppMessageKind.info,
            summary: l10n.splitBypassRoutesTitle,
            details: l10n.splitBypassRoutesMessage,
          ),
        },
    ];
  }

  /// Reading a name out of a connection terminates its handshake here, so every
  /// rule costs a connection. Only Android answers this.
  List<_SessionFact> _nameSourceRows(WidgetRef ref, AppLocalizations l10n) {
    final fact = switch (ref.watch(nameSourceProvider)) {
      NameSource.unknown => null,
      NameSource.resolver => _SessionFact(
        kind: AppMessageKind.success,
        summary: l10n.sessionStateNamesFromResolver,
        details: l10n.sessionStateNamesFromResolverMessage,
      ),
      NameSource.ignored => _SessionFact(
        kind: AppMessageKind.warning,
        summary: l10n.sessionStateNamesIgnored,
        details: l10n.sessionStateNamesIgnoredMessage,
      ),
      NameSource.observed => _SessionFact(
        kind: AppMessageKind.info,
        summary: l10n.sessionStateNamesObserved,
        details: l10n.sessionStateNamesObservedMessage,
      ),
      NameSource.sniffed => _SessionFact(
        kind: AppMessageKind.warning,
        summary: l10n.sessionStateNamesSniffed,
        details: l10n.sessionStateNamesSniffedMessage,
      ),
    };
    if (fact == null) return const [];

    // Nothing else says this happened: skipped flows look like working rules.
    final skipped = ref.watch(unruledFlowsProvider);
    return [
      fact,
      if (skipped > 0)
        _SessionFact(
          kind: AppMessageKind.warning,
          summary: l10n.sessionStateRulesSkipped(skipped),
          details: l10n.sessionStateRulesSkippedMessage,
        ),
    ];
  }

  /// Nothing while the local half is not in play: with every name through the
  /// tunnel there is no second place to ask.
  List<_SessionFact> _resolverRows(WidgetRef ref, AppLocalizations l10n) {
    final resolver = ref.watch(resolverStateControllerProvider);
    if (resolver == ResolverState.off) return const [];

    return [
      switch (resolver) {
        ResolverState.failed => _SessionFact(
          kind: AppMessageKind.warning,
          summary: l10n.sessionStateResolverFailed,
          details: l10n.sessionStateResolverFailedMessage,
        ),
        ResolverState.noLocalResolver => _SessionFact(
          kind: AppMessageKind.info,
          summary: l10n.sessionStateResolverNoLocal,
          details: l10n.sessionStateResolverNoLocalMessage,
        ),
        ResolverState.active || ResolverState.off => null,
      },
      if (resolver == ResolverState.active &&
          ref.watch(namesAskedOnTheNetworkProvider))
        _SessionFact(
          kind: AppMessageKind.success,
          summary: l10n.sessionStateResolverLocal,
          details: l10n.sessionStateResolverLocalMessage,
        ),
      if (resolver == ResolverState.active &&
          ref.watch(namesAskedByRuleProvider))
        _SessionFact(
          kind: AppMessageKind.info,
          summary: l10n.sessionStateResolverRules,
          details: l10n.sessionStateResolverRulesMessage,
        ),
    ].nonNulls.toList();
  }

  /// Read from the settings, so it holds on XRay where no resolver of ours is raised.
  List<_SessionFact> _transportRows(WidgetRef ref, AppLocalizations l10n) {
    final effect = ref.watch(dnsTransportEffectStateProvider);
    final details = dnsTransportEffectMessage(l10n, effect);
    if (details == null) return const [];

    if (!dnsTransportActs(effect)) {
      return [
        _SessionFact(
          kind: effect == DnsTransportEffect.privateResolver
              ? AppMessageKind.info
              : AppMessageKind.warning,
          summary: l10n.sessionStateResolverTransportIdle,
          details: details,
        ),
      ];
    }

    final transport = ref.watch(activeTrafficPolicyProvider).dnsTransport;
    return [
      _SessionFact(
        kind: effect == DnsTransportEffect.throughTheTunnel
            ? AppMessageKind.success
            : AppMessageKind.info,
        summary: l10n.sessionStateResolverEncrypted(
          dnsTransportName(l10n, transport),
        ),
        details: details,
      ),
    ];
  }

  /// Null where the set holds the whole machine, or stands nowhere.
  int? _killSwitchPrograms(WidgetRef ref) {
    if (killSwitchInForce(ref) case null || KillSwitchState.off) return null;
    final programs = ref.watch(killSwitchProgramsControllerProvider);
    return programs > 0 ? programs : null;
  }

  List<_SessionFact> _killSwitchRows(WidgetRef ref, AppLocalizations l10n) {
    final state = killSwitchInForce(ref);
    if (state == KillSwitchState.off) return const [];
    final shortfall = ref.watch(killSwitchShortfallControllerProvider);
    final (summary, details) = switch (state) {
      null || KillSwitchState.off => (l10n.killSwitchUnknownTitle, null),
      KillSwitchState.blocking => (
        l10n.sessionStateKillSwitchBlocking,
        switch (shortfall) {
          KillSwitchShortfall.none => null,
          KillSwitchShortfall.bootTime =>
            l10n.sessionStateKillSwitchShortBootMessage,
          KillSwitchShortfall.service =>
            l10n.sessionStateKillSwitchShortServiceMessage,
          KillSwitchShortfall.outdated =>
            l10n.sessionStateKillSwitchShortOutdatedMessage,
          KillSwitchShortfall.children =>
            l10n.sessionStateKillSwitchShortChildrenMessage,
          KillSwitchShortfall.driver =>
            l10n.sessionStateKillSwitchShortDriverMessage,
        },
      ),
      KillSwitchState.tunnel => (l10n.sessionStateKillSwitchTunnel, null),
      KillSwitchState.waiting => (l10n.sessionStateKillSwitchWaiting, null),
      KillSwitchState.failed => (l10n.sessionStateKillSwitchFailed, null),
      // The paragraph names what takes these filters off.
      KillSwitchState.orphaned => (
        l10n.sessionStateKillSwitchOrphaned,
        l10n.sessionStateKillSwitchOrphanedMessage,
      ),
      KillSwitchState.kept => (
        l10n.sessionStateKillSwitchKept,
        l10n.sessionStateKillSwitchKeptMessage,
      ),
      KillSwitchState.switchedOff => (
        l10n.sessionStateKillSwitchSwitchedOff,
        l10n.sessionStateKillSwitchSwitchedOffMessage,
      ),
    };
    return [
      _SessionFact(
        kind: killSwitchKind(state, shortfall),
        summary: summary,
        details: details,
      ),
    ];
  }

  List<_SessionFact> _invisibilityRows(WidgetRef ref, AppLocalizations l10n) =>
      switch (ref.watch(invisibilityStateControllerProvider)) {
        InvisibilityState.off => const [],
        InvisibilityState.active => [
          _SessionFact(
            kind: AppMessageKind.success,
            summary: l10n.sessionStateInvisible,
          ),
        ],
        InvisibilityState.failed => [
          _SessionFact(
            kind: AppMessageKind.warning,
            summary: l10n.sessionStateInvisibleFailed,
            details: l10n.sessionStateInvisibleFailedMessage,
          ),
        ],
      };

  /// Nothing until the server has answered.
  List<_SessionFact> _exitRows(WidgetRef ref, AppLocalizations l10n) {
    final fact = switch (ref.watch(tunnelExitProvider).value) {
      null => null,
      TunnelExit.throughServer => _SessionFact(
        kind: AppMessageKind.success,
        summary: l10n.sessionStateExitThrough,
        details: l10n.sessionStateExitThroughMessage,
      ),
      // With nothing routed into the tunnel the empty-tunnel row already names the cause.
      TunnelExit.pastTunnel =>
        ref.watch(unusedTunnelProvider) == UnusedTunnel.carriesNothing
            ? null
            : _SessionFact(
                kind: AppMessageKind.warning,
                summary: l10n.sessionStateExitPast,
                details: l10n.sessionStateExitPastMessage,
              ),
      TunnelExit.pastByPolicy => _SessionFact(
        kind: AppMessageKind.info,
        summary: l10n.sessionStateExitByPolicy,
        details: l10n.sessionStateExitByPolicyMessage,
      ),
      TunnelExit.noAccess => _SessionFact(
        kind: AppMessageKind.info,
        summary: l10n.sessionStateExitUnchecked,
        details: l10n.sessionStateExitNoAccessMessage,
      ),
      TunnelExit.behindBastion => _SessionFact(
        kind: AppMessageKind.info,
        summary: l10n.sessionStateExitUnchecked,
        details: l10n.sessionStateExitBastionMessage,
      ),
      TunnelExit.unanswered => _SessionFact(
        kind: AppMessageKind.info,
        summary: l10n.sessionStateExitUnanswered,
        details: l10n.sessionStateExitUnansweredMessage,
      ),
    };
    return [?fact];
  }
}

@immutable
class _SessionFact {
  const _SessionFact({required this.kind, required this.summary, this.details});

  final AppMessageKind kind;
  final String summary;

  /// Null where the line says everything.
  final String? details;
}

/// Its own widget: the guard answering after connect repaints one line.
class _SessionRow extends StatelessWidget {
  const _SessionRow({required this.fact});

  final _SessionFact fact;

  @override
  Widget build(BuildContext context) => AppStatusLine(
    text: fact.summary,
    tone: fact.kind.tone,
    details: fact.details,
  );
}
