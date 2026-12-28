import '../../core/errors.dart';
import '../../data/platform/host_capabilities.dart';
import '../../l10n/app_localizations.dart';

/// Failure text lives in ARB, not in the domain layer.
extension AppFailureMessage on AppFailure {
  String localized(AppLocalizations l10n) => switch (this) {
    SshFailure(reason: SshFailureReason.newPasswordRejected, :final said?) =>
      l10n.failureSshNewPasswordRejectedSaid(said),
    SshFailure(:final reason) => switch (reason) {
      SshFailureReason.authentication => l10n.failureSshAuthentication,
      SshFailureReason.privateKeyUnreadable =>
        l10n.failureSshPrivateKeyUnreadable,
      SshFailureReason.privateKeyFormatUnsupported =>
        l10n.failureSshPrivateKeyFormatUnsupported,
      SshFailureReason.privateKeyClosed => l10n.failureSshPrivateKeyClosed,
      SshFailureReason.timeout => l10n.failureSshTimeout,
      SshFailureReason.unreachable => l10n.failureSshUnreachable,
      SshFailureReason.connectionLost => l10n.failureSshConnectionLost,
      SshFailureReason.hostKeyRejected => l10n.failureSshHostKeyRejected,
      SshFailureReason.hostKeyUnconfirmed => l10n.failureSshHostKeyUnconfirmed,
      SshFailureReason.algorithmsUnsupported =>
        l10n.failureSshAlgorithmsUnsupported,
      SshFailureReason.sudoRequired => l10n.failureSshSudoRequired,
      SshFailureReason.sudoMissing => l10n.failureSshSudoMissing,
      SshFailureReason.sudoPasswordRequired =>
        l10n.failureSshSudoPasswordRequired,
      SshFailureReason.homeDirectoryUnreadable =>
        l10n.failureSshHomeDirectoryUnreadable,
      SshFailureReason.accessKeyRefused => l10n.failureSshAccessKeyRefused,
      SshFailureReason.packageManagerBusy => l10n.failureSshPackageManagerBusy,
      SshFailureReason.passwordExpired => l10n.failureSshPasswordExpired,
      SshFailureReason.jumpPasswordExpired =>
        l10n.failureSshJumpPasswordExpired,
      SshFailureReason.newPasswordRejected =>
        l10n.failureSshNewPasswordRejected,
      SshFailureReason.commandFailed => l10n.failureSshCommandFailed,
    },
    ServerFailure(:final reason) => switch (reason) {
      ServerFailureReason.portInUse => l10n.failureServerPortInUse,
      ServerFailureReason.containerRefused =>
        l10n.failureServerContainerRefused,
      ServerFailureReason.changedElsewhere =>
        l10n.failureServerChangedElsewhere,
      ServerFailureReason.serviceNotListening =>
        l10n.failureServerServiceNotListening,
      ServerFailureReason.dockerMissing => l10n.failureServerDockerMissing,
      ServerFailureReason.dockerNotRunning =>
        l10n.failureServerDockerNotRunning,
      ServerFailureReason.dockerFailed => l10n.failureServerDockerFailed,
      ServerFailureReason.dockerPullRateLimit =>
        l10n.failureServerDockerPullRateLimit,
      ServerFailureReason.dockerRegionBlocked =>
        l10n.failureServerDockerRegionBlocked,
      ServerFailureReason.imageArchitecture =>
        l10n.failureServerImageArchitecture,
      ServerFailureReason.dockerCgroups => l10n.failureServerDockerCgroups,
      ServerFailureReason.kernelTooOld => l10n.failureServerKernelTooOld,
      ServerFailureReason.containerMissing =>
        l10n.failureServerContainerMissing,
      ServerFailureReason.containerStopped =>
        l10n.failureServerContainerStopped,
      ServerFailureReason.containerReplaced =>
        l10n.failureServerContainerReplaced,
      ServerFailureReason.containerNameTaken =>
        l10n.failureServerContainerNameTaken,
      ServerFailureReason.sameMachine => l10n.failureServerSameMachine,
      ServerFailureReason.subnetExhausted => l10n.failureServerSubnetExhausted,
      ServerFailureReason.obfuscationRejected =>
        l10n.failureServerObfuscationRejected,
      ServerFailureReason.tunnelNotStarted =>
        l10n.failureServerTunnelNotStarted,
      ServerFailureReason.peerNotApplied => l10n.failureServerPeerNotApplied,
      ServerFailureReason.insufficientDiskSpace =>
        l10n.failureServerInsufficientDiskSpace,
      ServerFailureReason.unsupportedDistribution =>
        l10n.failureServerUnsupportedDistribution,
      ServerFailureReason.unsupportedSystem =>
        l10n.failureServerUnsupportedSystem,
      ServerFailureReason.needsDocker => l10n.failureServerNeedsDocker,
      ServerFailureReason.freeBsdPackagesMissing =>
        l10n.failureServerFreeBsdPackagesMissing,
      ServerFailureReason.freeBsdPackagesFailed =>
        l10n.failureServerFreeBsdPackagesFailed,
      ServerFailureReason.kernelModuleRefused =>
        l10n.failureServerKernelModuleRefused,
      ServerFailureReason.firewallForeign => l10n.failureServerFirewallForeign,
      ServerFailureReason.pfConfigForeign => l10n.failureServerPfConfigForeign,
      ServerFailureReason.tunnelInterfaceTaken =>
        l10n.failureServerTunnelInterfaceTaken,
      ServerFailureReason.freeBsdTransportJunkTooLarge =>
        l10n.failureServerFreeBsdTransportJunk,
      ServerFailureReason.dockerNotDeclared =>
        l10n.failureServerDockerNotDeclared,
      ServerFailureReason.packagesDeclared =>
        l10n.failureServerPackagesDeclared,
      ServerFailureReason.packagesUpdateFailed =>
        l10n.failureServerPackagesUpdateFailed,
      ServerFailureReason.sshConfigDeclared =>
        l10n.failureServerSshConfigDeclared,
      ServerFailureReason.sshGuardFailed => l10n.failureServerSshGuardFailed,
      ServerFailureReason.sshConfigInvalid =>
        l10n.failureServerSshConfigInvalid,
      ServerFailureReason.sshConfigUnreadable =>
        l10n.failureServerSshConfigUnreadable,
      ServerFailureReason.passwordLoginStillOn =>
        l10n.failureServerPasswordLoginStillOn,
      ServerFailureReason.tunDeviceMissing =>
        l10n.failureServerTunDeviceMissing,
      ServerFailureReason.xrayCoreTooOld => l10n.failureServerXrayCoreTooOld,
      ServerFailureReason.xrayCoreTooOldForUplinkMethod =>
        l10n.failureServerXrayCoreTooOldForUplinkMethod,
      ServerFailureReason.xrayCoreTooOldForGoogleDrive =>
        l10n.failureServerXrayCoreTooOldForGoogleDrive,
      ServerFailureReason.xrayMldsa65SiteTooShort =>
        l10n.failureServerXrayMldsa65SiteTooShort,
      ServerFailureReason.xrayRealitySiteRefused =>
        l10n.failureServerXrayRealitySiteRefused,
      ServerFailureReason.xrayOwnSiteDomainElsewhere =>
        l10n.failureServerXrayOwnSiteDomainElsewhere,
      ServerFailureReason.xrayOwnSiteRefused =>
        l10n.failureServerXrayOwnSiteRefused,
      ServerFailureReason.xrayOwnSiteLimited =>
        l10n.failureServerXrayOwnSiteLimited,
      ServerFailureReason.xrayOwnSiteUnsupported =>
        l10n.failureServerXrayOwnSiteUnsupported,
      ServerFailureReason.xrayOwnSiteNoIndex =>
        l10n.failureServerXrayOwnSiteNoIndex,
      ServerFailureReason.xrayOwnSiteTooLarge =>
        l10n.failureServerXrayOwnSiteTooLarge,
      ServerFailureReason.xrayConfigRejected =>
        l10n.failureServerXrayConfigRejected,
      ServerFailureReason.xrayConfigRolledBack =>
        l10n.failureServerXrayConfigRolledBack,
      ServerFailureReason.xrayNotServing => l10n.failureServerXrayNotServing,
      ServerFailureReason.xrayTlsCertificateFailed =>
        l10n.failureServerXrayTlsCertificateFailed,
      ServerFailureReason.dataVolumeNotRemoved =>
        l10n.failureServerDataVolumeNotRemoved,
      ServerFailureReason.protocolInUse => l10n.failureServerProtocolInUse,
      ServerFailureReason.migrationCaptureFailed =>
        l10n.failureServerMigrationCaptureFailed,
      ServerFailureReason.migrationRestoreFailed =>
        l10n.failureServerMigrationRestoreFailed,
      ServerFailureReason.migrationArchiveTooLarge =>
        l10n.failureServerMigrationArchiveTooLarge,
      ServerFailureReason.rebuildImageNotKept =>
        l10n.failureServerRebuildImageNotKept,
      ServerFailureReason.rebuildNotReady => l10n.failureServerRebuildNotReady,
      ServerFailureReason.resolverDown => l10n.failureServerResolverDown,
      ServerFailureReason.resolverUpstreamUnreachable =>
        l10n.failureServerResolverUpstreamUnreachable,
      ServerFailureReason.resolverRootsUnreachable =>
        l10n.failureServerResolverRootsUnreachable,
      ServerFailureReason.resolverForwardingUnreachable =>
        l10n.failureServerResolverForwardingUnreachable,
      ServerFailureReason.resolverRecursionUnreachable =>
        l10n.failureServerResolverRecursionUnreachable,
      ServerFailureReason.resolverDnssecRejected =>
        l10n.failureServerResolverDnssecRejected,
    },
    PatchFailure(:final reason, :final detail) => switch (reason) {
      PatchFailureReason.containerUnreachable =>
        l10n.failurePatchContainerUnreachable,
      PatchFailureReason.entrypointDamaged =>
        l10n.failurePatchEntrypointDamaged,
      PatchFailureReason.hostHasNoIpv6 => l10n.failurePatchHostHasNoIpv6,
      PatchFailureReason.dockerConfigUnreadable =>
        l10n.failurePatchDockerConfigUnreadable,
      PatchFailureReason.dockerConfigElsewhere =>
        l10n.failurePatchDockerConfigElsewhere,
      PatchFailureReason.runtimeNotDocker => l10n.failurePatchRuntimeNotDocker,
      PatchFailureReason.systemdMissing => l10n.failurePatchSystemdMissing,
      PatchFailureReason.hostAgentNotRunning =>
        l10n.failurePatchHostAgentNotRunning,
      PatchFailureReason.containerLacksIpv6Tools =>
        l10n.failurePatchContainerLacksIpv6Tools,
      PatchFailureReason.tunnelLacksIpv6 => l10n.failurePatchTunnelLacksIpv6,
      PatchFailureReason.portInUse => l10n.failurePatchPortInUse(detail),
      PatchFailureReason.congestionControlUnavailable =>
        l10n.failurePatchCongestionControlUnavailable,
      PatchFailureReason.journalUnavailable =>
        l10n.failurePatchJournalUnavailable,
      PatchFailureReason.journalCapped => l10n.failurePatchJournalCapped(
        detail,
      ),
      PatchFailureReason.trafficControlMissing =>
        l10n.failurePatchTrafficControlMissing,
      PatchFailureReason.addressNotOnHost => l10n.failurePatchAddressNotOnHost(
        detail,
      ),
      PatchFailureReason.containerLacksChainTools =>
        l10n.failurePatchContainerLacksChainTools,
      PatchFailureReason.chainExitNotChosen =>
        l10n.failurePatchChainExitNotChosen,
      PatchFailureReason.connectionRateUnavailable =>
        l10n.failurePatchConnectionRateUnavailable,
      PatchFailureReason.markCountingToolsMissing =>
        l10n.failurePatchMarkCountingToolsMissing,
      PatchFailureReason.markCountingUnavailable =>
        l10n.failurePatchMarkCountingUnavailable,
      PatchFailureReason.probeResponderNoProfile =>
        l10n.failurePatchProbeResponderNoProfile,
      PatchFailureReason.probeResponderUnavailable =>
        l10n.failurePatchProbeResponderUnavailable,
      PatchFailureReason.torUnavailable => l10n.failurePatchTorUnavailable,
      PatchFailureReason.torMissing => l10n.failurePatchTorMissing,
      PatchFailureReason.warpUnregistered => l10n.failurePatchWarpUnregistered,
      PatchFailureReason.warpUnavailable => l10n.failurePatchWarpUnavailable,
      PatchFailureReason.exitBanUnavailable =>
        l10n.failurePatchExitBanUnavailable,
      PatchFailureReason.warpBesideChain => l10n.failurePatchWarpBesideChain,
      PatchFailureReason.chainBesideWarp => l10n.failurePatchChainBesideWarp,
    },
    ConfigFailure(:final reason, :final detail) => switch (reason) {
      ConfigFailureReason.missing => l10n.failureConfigMissing,
      ConfigFailureReason.malformed => l10n.failureConfigMalformed,
      ConfigFailureReason.unsupportedProtocol =>
        detail.isEmpty
            ? l10n.failureConfigUnsupportedProtocol
            : l10n.failureConfigUnsupportedProtocolNamed(detail),
      ConfigFailureReason.ikev2Unavailable =>
        l10n.failureConfigIkev2Unavailable,
      ConfigFailureReason.systemTunnelAsProxy =>
        l10n.failureConfigSystemTunnelAsProxy,
      ConfigFailureReason.proxyIncomplete => l10n.failureConfigProxyIncomplete,
      ConfigFailureReason.ikev2ProfileUnsupported =>
        l10n.failureConfigIkev2ProfileUnsupported(detail),
      ConfigFailureReason.unsupportedXrayFeature =>
        l10n.failureConfigUnsupportedXrayFeature(detail),
      ConfigFailureReason.shadowsocksPlugin =>
        l10n.failureConfigShadowsocksPlugin(detail),
      ConfigFailureReason.xrayFeatureRemovedUpstream =>
        l10n.failureConfigXrayFeatureRemovedUpstream(detail),
      ConfigFailureReason.invalidXrayParameter =>
        l10n.failureConfigInvalidXrayParameter(detail),
      ConfigFailureReason.invalidAwgParameter =>
        l10n.failureConfigInvalidAwgParameter(detail),
      ConfigFailureReason.xrayRejected => l10n.failureConfigXrayRejected(
        detail,
      ),
      ConfigFailureReason.noAllowedAddresses =>
        l10n.failureConfigNoAllowedAddresses,
      ConfigFailureReason.unsupportedVersion =>
        l10n.failureConfigUnsupportedVersion,
      ConfigFailureReason.incompleteQrSequence =>
        l10n.failureConfigIncompleteQrSequence,
      ConfigFailureReason.subscriptionNotSupported =>
        l10n.failureConfigSubscriptionNotSupported,
      ConfigFailureReason.multiplePeers => l10n.failureConfigMultiplePeers,
      ConfigFailureReason.backupFile => l10n.failureConfigBackupFile,
      ConfigFailureReason.xraySetFile => l10n.failureConfigXraySetFile,
      ConfigFailureReason.backupLaterFormat =>
        l10n.failureConfigBackupLaterFormat,
      ConfigFailureReason.backupUnreadable =>
        l10n.failureConfigBackupUnreadable,
      ConfigFailureReason.chainExitMissing =>
        l10n.failureConfigChainExitMissing,
      ConfigFailureReason.chainBalanced => l10n.failureConfigChainBalanced,
      ConfigFailureReason.chainSplitsXray => l10n.failureConfigChainSplitsXray,
      ConfigFailureReason.chainStayUnreachable => l10n.failureConfigChainStay,
      ConfigFailureReason.chainEntryMissing =>
        l10n.failureConfigChainEntryMissing,
      ConfigFailureReason.rulesNeedTunnel => l10n.failureConfigRulesNeedTunnel,
      ConfigFailureReason.geoTablesMissing =>
        l10n.failureConfigGeoTablesMissing,
      ConfigFailureReason.geoSetUnknown => l10n.failureConfigGeoSetUnknown(
        detail,
      ),
      ConfigFailureReason.providerTableNotHanded =>
        l10n.failureConfigProviderTableNotHanded,
      ConfigFailureReason.providerTableMissing =>
        l10n.failureConfigProviderTableMissing,
      ConfigFailureReason.ruleListMissing => l10n.failureConfigRuleListMissing,
      ConfigFailureReason.ruleListNotHanded =>
        l10n.failureConfigRuleListNotHanded,
      ConfigFailureReason.providerRulesUnreadable =>
        l10n.failureConfigProviderRulesUnreadable,
      ConfigFailureReason.providerRulesReading =>
        l10n.failureConfigProviderRulesReading,
      ConfigFailureReason.settingsReading => l10n.failureConfigSettingsReading,
      ConfigFailureReason.passphraseRequired =>
        l10n.failureConfigPassphraseRequired,
      ConfigFailureReason.passphraseWrong => l10n.failureConfigPassphraseWrong,
      ConfigFailureReason.editChangedProtocol =>
        l10n.failureConfigEditChangedProtocol,
    },
    TunnelFailure(:final reason) => switch (reason) {
      TunnelFailureReason.permissionDenied =>
        l10n.failureTunnelPermissionDenied,
      TunnelFailureReason.serviceUnavailable =>
        l10n.failureTunnelServiceUnavailable,
      TunnelFailureReason.serviceImpostor => l10n.failureTunnelServiceImpostor,
      TunnelFailureReason.serviceOutdated => l10n.failureTunnelServiceOutdated,
      TunnelFailureReason.applicationOutdated =>
        l10n.failureTunnelApplicationOutdated,
      TunnelFailureReason.adapterFailed => l10n.failureTunnelAdapterFailed,
      TunnelFailureReason.adapterBlocked => l10n.failureTunnelAdapterBlocked,
      TunnelFailureReason.adapterServiceOff =>
        l10n.failureTunnelAdapterServiceOff,
      TunnelFailureReason.alreadyRunning => l10n.failureTunnelAlreadyRunning,
      TunnelFailureReason.permissionPending =>
        l10n.failureTunnelPermissionPending,
      TunnelFailureReason.startFailed => l10n.failureTunnelStartFailed,
      TunnelFailureReason.requestTooLarge => l10n.failureTunnelRequestTooLarge,
      TunnelFailureReason.channelMissing => l10n.failureTunnelChannelMissing,
      TunnelFailureReason.splitDriverFailed => l10n.failureTunnelDriverFailed,
      TunnelFailureReason.splitTunnelFailed => l10n.failureTunnelSplitFailed,
      TunnelFailureReason.splitDriverDeclined =>
        l10n.failureTunnelDriverDeclined,
      TunnelFailureReason.splitDriverExposed => l10n.failureTunnelDriverExposed,
      TunnelFailureReason.handshakeTimeout => l10n.failureTunnelHandshake,
      TunnelFailureReason.serverUnresolved =>
        l10n.failureTunnelServerUnresolved,
      TunnelFailureReason.noInternet => l10n.failureTunnelNoInternet,
      TunnelFailureReason.captivePortal => l10n.failureTunnelCaptivePortal,
      TunnelFailureReason.localNetworkDenied =>
        l10n.failureTunnelLocalNetworkDenied,
      TunnelFailureReason.pauseUnavailable =>
        l10n.failureTunnelPauseUnavailable,
      TunnelFailureReason.proxyUnderKillSwitch =>
        l10n.failureTunnelProxyUnderKillSwitch,
      TunnelFailureReason.proxyPortUnavailable =>
        l10n.failureTunnelProxyPortUnavailable,
      TunnelFailureReason.routingConflict => l10n.failureTunnelRoutingConflict,
      TunnelFailureReason.engineStopped => l10n.failureTunnelEngineStopped,
      TunnelFailureReason.ikeRefused => l10n.failureTunnelIkeRefused,
      TunnelFailureReason.ikeCredentials => l10n.failureTunnelIkeCredentials,
    },
    PlatformFailure(:final reason) => switch (reason) {
      PlatformFailureReason.channelMissing => l10n.failurePlatformUnsupported,
      PlatformFailureReason.callFailed => l10n.failurePlatformCallFailed,
      PlatformFailureReason.unexpected => l10n.failurePlatformUnexpected,
    },
    StorageFailure(:final reason) => switch (reason) {
      StorageFailureReason.keychainUnavailable =>
        l10n.failureStorageKeychainUnavailable,
      StorageFailureReason.unreadable => l10n.failureStorageUnreadable,
      StorageFailureReason.lost => l10n.failureStorageLost,
      StorageFailureReason.writeFailed => l10n.failureStorageWriteFailed,
      StorageFailureReason.deleteFailed => l10n.failureStorageDeleteFailed,
    },
    ProfileFailure(:final reason) => switch (reason) {
      ProfileFailureReason.sectionInherited =>
        l10n.failureProfileSectionInherited,
      ProfileFailureReason.gone => l10n.failureProfileGone,
      ProfileFailureReason.changedMeanwhile => l10n.failureProfileChanged,
    },
    SubscriptionFailure(:final said?) => said,
    SubscriptionFailure(:final reason) => switch (reason) {
      SubscriptionFailureReason.refused ||
      SubscriptionFailureReason.provider => l10n.failureSubscriptionRefused,
      SubscriptionFailureReason.unreachable =>
        l10n.failureSubscriptionUnreachable,
      SubscriptionFailureReason.tooLarge => l10n.failureSubscriptionTooLarge,
      SubscriptionFailureReason.empty => l10n.failureSubscriptionEmpty,
      SubscriptionFailureReason.notHttps => l10n.failureSubscriptionNotHttps,
      SubscriptionFailureReason.duplicate => l10n.failureSubscriptionDuplicate,
      SubscriptionFailureReason.sameAddress =>
        l10n.failureSubscriptionSameAddress,
      SubscriptionFailureReason.deviceLimit =>
        l10n.failureSubscriptionDeviceLimit,
      SubscriptionFailureReason.deviceIdRequired =>
        l10n.failureSubscriptionDeviceIdRequired,
    },
    GoogleFailure(:final reason) => switch (reason) {
      GoogleFailureReason.unreachable => l10n.failureGoogleUnreachable,
      GoogleFailureReason.clientRefused => l10n.failureGoogleClientRefused,
      GoogleFailureReason.denied => l10n.failureGoogleDenied,
      GoogleFailureReason.expired => l10n.failureGoogleExpired,
      GoogleFailureReason.refused => l10n.failureGoogleRefused,
    },
    PremiumFailure(:final reason) => switch (reason) {
      PremiumFailureReason.noKey => l10n.failurePremiumNoKey,
      PremiumFailureReason.keyRejected => l10n.failurePremiumKeyRejected,
      PremiumFailureReason.forbidden => l10n.failurePremiumForbidden,
      PremiumFailureReason.inactive => l10n.failurePremiumInactive,
      PremiumFailureReason.updateRequired => l10n.failurePremiumUpdateRequired,
      PremiumFailureReason.rateLimited => l10n.failurePremiumRateLimited,
      PremiumFailureReason.unreached => l10n.failurePremiumUnreached,
      PremiumFailureReason.unavailable => l10n.failurePremiumUnavailable,
      PremiumFailureReason.outcomeUnknown => l10n.failurePremiumOutcomeUnknown,
      PremiumFailureReason.notOffered => l10n.failurePremiumNotOffered,
    },
    FileFailure(:final reason) => switch (reason) {
      FileFailureReason.tooLarge => l10n.failureFileTooLarge,
      FileFailureReason.unreadable => l10n.failureFileUnreadable,
      FileFailureReason.notAPicture => l10n.failureFileNotAPicture,
      FileFailureReason.notAFont => l10n.failureFileNotAFont,
    },
    GeoTablesFailure(:final reason, :final detail) => switch (reason) {
      GeoTablesFailureReason.unreachable => l10n.failureGeoTablesUnreachable,
      GeoTablesFailureReason.refused => l10n.failureGeoTablesRefused,
      GeoTablesFailureReason.tooLarge => l10n.failureGeoTablesTooLarge,
      GeoTablesFailureReason.digestMismatch => l10n.failureGeoTablesDigest,
      GeoTablesFailureReason.malformed => l10n.failureGeoTablesMalformed,
      GeoTablesFailureReason.setsMissing => l10n.failureGeoTablesSetsMissing(
        detail,
      ),
      GeoTablesFailureReason.storageFailed => l10n.failureGeoTablesStorage,
      GeoTablesFailureReason.serviceRefused => l10n.failureGeoTablesService,
    },
    WebDavFailure(:final reason) => switch (reason) {
      WebDavFailureReason.unreachable => l10n.failureWebDavUnreachable,
      WebDavFailureReason.untrusted => l10n.failureWebDavUntrusted,
      WebDavFailureReason.certificateChanged =>
        l10n.failureWebDavCertificateChanged,
      WebDavFailureReason.insecure => l10n.failureWebDavInsecure,
      WebDavFailureReason.unauthorized => l10n.failureWebDavUnauthorized,
      WebDavFailureReason.folderMissing => l10n.failureWebDavFolderMissing,
      WebDavFailureReason.notWebDav => l10n.failureWebDavNotWebDav,
      WebDavFailureReason.noBackup => l10n.failureWebDavNoBackup,
      WebDavFailureReason.full => l10n.failureWebDavFull,
      WebDavFailureReason.refused => l10n.failureWebDavRefused,
      WebDavFailureReason.tooLarge => l10n.failureWebDavTooLarge,
      WebDavFailureReason.localNetworkDenied =>
        l10n.failureWebDavLocalNetworkDenied,
    },
    UpdateFailure(:final reason) => switch (reason) {
      UpdateFailureReason.unreachable => l10n.failureUpdateUnreachable,
      UpdateFailureReason.refused => l10n.failureUpdateRefused,
      UpdateFailureReason.unsigned => l10n.failureUpdateUnsigned,
      UpdateFailureReason.stale => l10n.failureUpdateStale,
      UpdateFailureReason.digestMismatch => l10n.failureUpdateDigest,
      UpdateFailureReason.noAsset => l10n.failureUpdateNoAsset,
      UpdateFailureReason.notPermitted => l10n.failureUpdateNotPermitted,
      UpdateFailureReason.cancelled => l10n.failureUpdateCancelled,
      UpdateFailureReason.installRefused => l10n.failureUpdateInstallRefused,
    },
    DpiEngineFailure(:final reason) => switch (reason) {
      DpiEngineFailureReason.declined => l10n.failureDpiEngineDeclined,
      DpiEngineFailureReason.exposed => l10n.failureTunnelDriverExposed,
      DpiEngineFailureReason.unsupported =>
        dpiEngineHasDriver
            ? l10n.failureDpiEngineUnsupported
            : l10n.failureDpiEngineUnsupportedLinux,
      DpiEngineFailureReason.unreachable => l10n.failureDpiEngineUnreachable,
      DpiEngineFailureReason.digestMismatch => l10n.failureDpiEngineDigest,
      DpiEngineFailureReason.blocked =>
        dpiEngineHasDriver
            ? l10n.failureDpiEngineBlocked
            : l10n.failureDpiEngineBlockedLinux,
      DpiEngineFailureReason.notInstalled => l10n.failureDpiEngineNotInstalled,
      DpiEngineFailureReason.busy => l10n.failureDpiEngineBusy,
      DpiEngineFailureReason.noInterface => l10n.failureDpiEngineNoInterface,
      DpiEngineFailureReason.unresolved => l10n.failureDpiEngineUnresolved,
      DpiEngineFailureReason.removeFailed => l10n.failureDpiEngineRemove,
      DpiEngineFailureReason.serviceUnavailable =>
        l10n.failureTunnelServiceUnavailable,
    },
  };
}
