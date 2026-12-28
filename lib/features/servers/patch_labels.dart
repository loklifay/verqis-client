import 'package:flutter/widgets.dart';

import '../../data/config/managed_rules_codec.dart';
import '../../data/config/multihop_codec.dart';
import '../../data/config/port_range_codec.dart';
import '../../data/install/exit_ban.dart';
import '../../data/install/patches/access_limits_patch.dart';
import '../../data/install/patches/isolation_patch.dart';
import '../../data/install/patches/key_expiry_patch.dart';
import '../../data/install/patches/outbound_address_patch.dart';
import '../../data/install/patches/warp_exit_patch.dart';
import '../../data/install/server_patch.dart';
import '../../domain/server/exit_ban.dart';
import '../../domain/server/port_range.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import 'service_mark_view.dart';

String patchTitle(ServerPatchId id, AppLocalizations l10n) => switch (id) {
  ServerPatchId.ipv6 => l10n.patchIpv6Title,
  ServerPatchId.portForwarding => l10n.screenPortForwarding,
  ServerPatchId.portRange => l10n.patchPortRangeTitle,
  ServerPatchId.isolation => l10n.patchIsolationTitle,
  ServerPatchId.bbr => l10n.patchBbrTitle,
  ServerPatchId.keyExpiry => l10n.patchKeyExpiryTitle,
  ServerPatchId.accessLimits => l10n.patchAccessLimitsTitle,
  ServerPatchId.pingQuiet => l10n.patchPingQuietTitle,
  ServerPatchId.outboundAddress => l10n.screenOutboundAddress,
  ServerPatchId.multihop => l10n.patchMultihopTitle,
  ServerPatchId.connectionRate => l10n.patchConnectionRateTitle,
  ServerPatchId.pqPsk => l10n.patchPqPskTitle,
  ServerPatchId.probeResponder => l10n.patchProbeResponderTitle,
  ServerPatchId.torOnion => l10n.patchTorOnionTitle,
  ServerPatchId.warpExit => l10n.patchWarpExitTitle,
  ServerPatchId.exitBan => l10n.patchExitBanTitle,
  ServerPatchId.antiscan => l10n.patchAntiscanTitle,
  ServerPatchId.innerNetwork => l10n.patchInnerNetworkTitle,
  ServerPatchId.journalCap => l10n.patchJournalCapTitle,
  ServerPatchId.managedRules => l10n.managedRulesTitle,
  ServerPatchId.tunnelResponder => l10n.patchTunnelResponderTitle,
};

String patchSummary(ServerPatchId id, AppLocalizations l10n) => switch (id) {
  ServerPatchId.ipv6 => l10n.patchIpv6Summary,
  ServerPatchId.portForwarding => l10n.patchPortForwardingSummary,
  ServerPatchId.portRange => l10n.patchPortRangeSummary,
  ServerPatchId.isolation => l10n.patchIsolationSummary,
  ServerPatchId.bbr => l10n.patchBbrSummary,
  ServerPatchId.keyExpiry => l10n.patchKeyExpirySummary,
  ServerPatchId.accessLimits => l10n.patchAccessLimitsSummary,
  ServerPatchId.pingQuiet => l10n.patchPingQuietSummary,
  ServerPatchId.outboundAddress => l10n.patchOutboundAddressSummary,
  ServerPatchId.multihop => l10n.patchMultihopSummary,
  ServerPatchId.connectionRate => l10n.patchConnectionRateSummary,
  ServerPatchId.pqPsk => l10n.patchPqPskSummary,
  ServerPatchId.probeResponder => l10n.patchProbeResponderSummary,
  ServerPatchId.torOnion => l10n.patchTorOnionSummary,
  ServerPatchId.warpExit => l10n.patchWarpExitSummary,
  ServerPatchId.exitBan => l10n.patchExitBanSummary,
  ServerPatchId.antiscan => l10n.patchAntiscanSummary,
  ServerPatchId.innerNetwork => l10n.patchInnerNetworkSummary,
  ServerPatchId.journalCap => l10n.patchJournalCapSummary,
  ServerPatchId.managedRules => l10n.patchManagedRulesSummary,
  ServerPatchId.tunnelResponder => l10n.patchTunnelResponderSummary,
};

String? patchWarning(ServerPatchId id, AppLocalizations l10n) => switch (id) {
  ServerPatchId.ipv6 => l10n.patchIpv6Warning,
  ServerPatchId.portForwarding => l10n.patchPortForwardingWarning,
  ServerPatchId.portRange => l10n.patchPortRangeWarning,
  ServerPatchId.isolation ||
  ServerPatchId.keyExpiry ||
  ServerPatchId.accessLimits ||
  ServerPatchId.managedRules ||
  ServerPatchId.exitBan ||
  ServerPatchId.tunnelResponder => null,
  ServerPatchId.antiscan => l10n.patchAntiscanWarning,
  ServerPatchId.innerNetwork => l10n.patchInnerNetworkWarning,
  ServerPatchId.journalCap => l10n.patchJournalCapWarning,
  ServerPatchId.bbr => l10n.patchBbrWarning,
  ServerPatchId.pingQuiet => l10n.patchPingQuietWarning,
  ServerPatchId.outboundAddress => l10n.patchOutboundAddressWarning,
  ServerPatchId.multihop => l10n.patchMultihopWarning,
  ServerPatchId.connectionRate => l10n.patchConnectionRateWarning,
  ServerPatchId.pqPsk => l10n.patchPqPskWarning,
  ServerPatchId.probeResponder => l10n.patchProbeResponderWarning,
  ServerPatchId.torOnion => l10n.patchTorOnionWarning,
  ServerPatchId.warpExit => l10n.patchWarpExitWarning,
};

/// Null for the patches whose state says everything.
String? patchDetail(
  ServerPatchId id,
  ContainerConfig container,
  AppLocalizations l10n,
) => switch (id) {
  ServerPatchId.isolation => l10n.serverPatchIsolated(
    decodeIsolatedAddresses(container.settingsOfPatch(id)).length,
  ),
  ServerPatchId.portRange => switch (decodePortRange(
    container.settingsOfPatch(id),
  )) {
    final ServerPortRange range => '${range.ports}',
    null => null,
  },
  ServerPatchId.keyExpiry => l10n.serverPatchDeadlines(
    decodeKeyExpiryDeadlines(container.settingsOfPatch(id)).length,
  ),
  ServerPatchId.accessLimits => l10n.serverPatchLimits(
    decodeAccessLimits(container.settingsOfPatch(id)).length,
  ),
  ServerPatchId.outboundAddress => OutboundAddressPatch.addressOf(
    container.settingsOfPatch(id),
  ),
  ServerPatchId.multihop => l10n.serverPatchChained(
    decodeMultihop(container.settingsOfPatch(id))?.addresses.length ?? 0,
  ),
  ServerPatchId.managedRules => l10n.providerRulesCount(
    decodeManagedRules(container.settingsOfPatch(id)).length,
  ),
  ServerPatchId.warpExit => switch (WarpExitPatch.servicesOf(
    container.settingsOfPatch(id),
  )) {
    final services when services.isEmpty => null,
    final services => [
      for (final service in services) serviceName(l10n, service),
    ].join(', '),
  },
  ServerPatchId.exitBan => switch (decodeExitBans(
    container.settingsOfPatch(id),
  )) {
    final bans when bans.isEmpty => null,
    final bans => [for (final ban in bans) exitBanLabel(ban, l10n)].join(', '),
  },
  ServerPatchId.ipv6 ||
  ServerPatchId.portForwarding ||
  ServerPatchId.antiscan ||
  ServerPatchId.innerNetwork ||
  ServerPatchId.journalCap ||
  ServerPatchId.pingQuiet ||
  ServerPatchId.connectionRate ||
  ServerPatchId.pqPsk ||
  ServerPatchId.probeResponder ||
  ServerPatchId.torOnion ||
  ServerPatchId.tunnelResponder ||
  ServerPatchId.bbr => null,
};

IconData patchIcon(ServerPatchId id) => switch (id) {
  ServerPatchId.ipv6 => AppIcons.dns,
  ServerPatchId.portForwarding => AppIcons.transport,
  ServerPatchId.portRange => AppIcons.portRange,
  ServerPatchId.isolation => AppIcons.security,
  ServerPatchId.bbr => AppIcons.iconFast,
  ServerPatchId.keyExpiry => AppIcons.deadline,
  ServerPatchId.accessLimits => AppIcons.quota,
  ServerPatchId.pingQuiet => AppIcons.pingQuiet,
  ServerPatchId.outboundAddress => AppIcons.transportWired,
  ServerPatchId.multihop => AppIcons.chainExit,
  ServerPatchId.connectionRate => AppIcons.rateLimit,
  ServerPatchId.pqPsk => AppIcons.postQuantum,
  ServerPatchId.probeResponder => AppIcons.probeResponder,
  ServerPatchId.torOnion => AppIcons.tunnelOnlyDns,
  ServerPatchId.warpExit => AppIcons.warpExit,
  ServerPatchId.exitBan => AppIcons.exitBan,
  ServerPatchId.antiscan => AppIcons.antiscan,
  ServerPatchId.innerNetwork => AppIcons.innerNetwork,
  ServerPatchId.journalCap => AppIcons.logs,
  ServerPatchId.managedRules => AppIcons.deviceRules,
  ServerPatchId.tunnelResponder => AppIcons.tunnelResponder,
};

String exitBanLabel(ExitBan ban, AppLocalizations l10n) => switch (ban) {
  ExitBan.mail => l10n.exitBanMail,
  ExitBan.vk => l10n.exitBanVk,
  ExitBan.russia => l10n.exitBanRussia,
};

String patchLiveStatusText(PatchLiveStatus status, AppLocalizations l10n) =>
    switch (status) {
      TorBootstrap(done: true) => l10n.patchTorReady,
      TorBootstrap(stuck: true, :final percent) => l10n.patchTorStuck(percent),
      TorBootstrap(:final percent) => l10n.patchTorConnecting(percent),
      WarpTrace(answered: true, :final region, :final int addresses) =>
        l10n.patchWarpAnswersCaught(region ?? '', addresses),
      WarpTrace(answered: true, :final region) => l10n.patchWarpAnswers(
        region ?? '',
      ),
      WarpTrace() => l10n.patchWarpSilent,
    };

String patchStateLabel(ServerPatchState state, AppLocalizations l10n) =>
    switch (state) {
      ServerPatchState.applied => l10n.serverPatchStateApplied,
      ServerPatchState.absent => l10n.serverPatchStateAbsent,
      ServerPatchState.unknown => l10n.serverPatchStateUnknown,
    };

/// [detail] is how many accesses are already out, empty where nothing counts.
String patchNoticeText(
  PatchNotice notice,
  String detail,
  AppLocalizations l10n,
) => switch (notice) {
  PatchNotice.dockerDaemonRestart => l10n.serverPatchNoticeDockerRestart,
  PatchNotice.reissueConfigs => l10n.serverPatchNoticeReissue(
    int.tryParse(detail) ?? 0,
  ),
  PatchNotice.ipv6PerAccess => l10n.serverPatchNoticeIpv6PerAccess(
    int.tryParse(detail) ?? 0,
  ),
  PatchNotice.internetExposure => l10n.serverPatchNoticeExposure,
  PatchNotice.containerRestart => l10n.xrayRestartMessage,
  PatchNotice.restartOnExpiry => l10n.serverPatchNoticeExpiryRestart,
};
