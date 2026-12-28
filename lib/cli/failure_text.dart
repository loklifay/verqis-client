import '../core/errors.dart';
import 'l10n/cli_strings.g.dart';

/// The window's banner over servers that did not load, as the console says it.
({String title, String message}) storageProblem(
  CliStrings strings,
  AppFailure failure,
) => switch (failure) {
  StorageFailure(reason: StorageFailureReason.lost) => (
    title: strings.serversStorageLostTitle,
    message: strings.serversStorageLostMessage,
  ),
  StorageFailure(reason: StorageFailureReason.unreadable) => (
    title: strings.serversStorageUnreadableTitle,
    message: strings.serversStorageDamagedMessage,
  ),
  _ => (
    title: strings.serversStorageUnreadableTitle,
    message: strings.serversStorageUnreadableMessage,
  ),
};

/// Null for a failure the console has no sentence for. The fallback depends on
/// what was being done.
String? describeFailure(CliStrings strings, AppFailure failure) =>
    switch (failure) {
      TunnelFailure(reason: TunnelFailureReason.serviceUnavailable) =>
        strings.failureTunnelServiceUnavailable,
      TunnelFailure(reason: TunnelFailureReason.serviceImpostor) =>
        strings.failureTunnelServiceImpostor,
      TunnelFailure(reason: TunnelFailureReason.serviceOutdated) =>
        strings.failureTunnelServiceOutdated,
      TunnelFailure(reason: TunnelFailureReason.applicationOutdated) =>
        strings.failureTunnelApplicationOutdated,
      TunnelFailure(reason: TunnelFailureReason.alreadyRunning) =>
        strings.failureTunnelAlreadyRunning,
      TunnelFailure(reason: TunnelFailureReason.permissionDenied) =>
        strings.failureTunnelPermissionDenied,
      TunnelFailure(reason: TunnelFailureReason.pauseUnavailable) =>
        strings.failureTunnelPauseUnavailable,
      TunnelFailure(reason: TunnelFailureReason.proxyUnderKillSwitch) =>
        strings.failureTunnelProxyUnderKillSwitch,
      TunnelFailure(reason: TunnelFailureReason.proxyPortUnavailable) =>
        strings.failureTunnelProxyPortUnavailable,
      TunnelFailure(reason: TunnelFailureReason.routingConflict) =>
        strings.failureTunnelRoutingConflict,
      ConfigFailure(reason: ConfigFailureReason.proxyIncomplete) =>
        strings.failureConfigProxyIncomplete,
      ConfigFailure(reason: ConfigFailureReason.missing) =>
        strings.failureConfigMissing,
      ConfigFailure(
        reason: ConfigFailureReason.unsupportedProtocol,
        :final detail,
      ) =>
        detail.isEmpty
            ? strings.failureConfigUnsupportedProtocol
            : strings.failureConfigUnsupportedProtocolNamed(name: detail),
      ConfigFailure(reason: ConfigFailureReason.noAllowedAddresses) =>
        strings.failureConfigNoAllowedAddresses,
      ConfigFailure(reason: ConfigFailureReason.chainExitMissing) =>
        strings.failureConfigChainExitMissing,
      ConfigFailure(reason: ConfigFailureReason.chainBalanced) =>
        strings.failureConfigChainBalanced,
      ConfigFailure(reason: ConfigFailureReason.chainSplitsXray) =>
        strings.failureConfigChainSplitsXray,
      ConfigFailure(reason: ConfigFailureReason.chainStayUnreachable) =>
        strings.failureConfigChainStay,
      ConfigFailure(reason: ConfigFailureReason.rulesNeedTunnel) =>
        strings.failureConfigRulesNeedTunnel,
      ConfigFailure(reason: ConfigFailureReason.geoTablesMissing) =>
        strings.failureConfigGeoTablesMissing,
      ConfigFailure(reason: ConfigFailureReason.geoSetUnknown, :final detail) =>
        strings.failureConfigGeoSetUnknown(name: detail),
      ConfigFailure(reason: ConfigFailureReason.providerTableNotHanded) =>
        strings.failureConfigProviderTableNotHanded,
      ConfigFailure(reason: ConfigFailureReason.providerTableMissing) =>
        strings.failureConfigProviderTableMissing,
      ConfigFailure(reason: ConfigFailureReason.ruleListMissing) =>
        strings.failureConfigRuleListMissing,
      ConfigFailure(reason: ConfigFailureReason.ruleListNotHanded) =>
        strings.failureConfigRuleListNotHanded,
      ConfigFailure(reason: ConfigFailureReason.providerRulesUnreadable) =>
        strings.cliProviderRulesUnreadable,
      TunnelFailure(reason: TunnelFailureReason.adapterFailed) =>
        strings.failureTunnelAdapterFailed,
      TunnelFailure(reason: TunnelFailureReason.adapterBlocked) =>
        strings.failureTunnelAdapterBlocked,
      TunnelFailure(reason: TunnelFailureReason.adapterServiceOff) =>
        strings.failureTunnelAdapterServiceOff,
      TunnelFailure(reason: TunnelFailureReason.handshakeTimeout) =>
        strings.failureTunnelHandshake,
      TunnelFailure(reason: TunnelFailureReason.serverUnresolved) =>
        strings.failureTunnelServerUnresolved,
      ConfigFailure(reason: ConfigFailureReason.malformed) =>
        strings.failureConfigMalformed,
      TunnelFailure(reason: TunnelFailureReason.splitTunnelFailed) =>
        strings.failureTunnelSplitFailed,
      TunnelFailure(reason: TunnelFailureReason.splitDriverFailed) =>
        strings.failureTunnelDriverFailed,
      ServerFailure(reason: ServerFailureReason.containerStopped) =>
        strings.failureServerContainerStopped,
      ServerFailure(reason: ServerFailureReason.containerReplaced) =>
        strings.failureServerContainerReplaced,
      _ => null,
    };
