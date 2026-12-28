/// Domain failures. The user-facing text lives in ARB, resolved by type and
/// reason. Failures are values: equal kind and reason means equal failure.
sealed class AppFailure {
  const AppFailure();

  /// For logs only, a person reads the ARB text.
  Enum get reason;

  /// Whether the world said no, not an assumption of this build failing.
  /// Picks the log level, and the diagnostics snapshot lists unexpected ones.
  bool get expected;

  @override
  String toString() => '$runtimeType.${reason.name}';
}

enum SshFailureReason {
  authentication,
  privateKeyUnreadable,

  /// An intact key of a kind nothing here reads (DSA, Ed448, old `.ppk`,
  /// PKCS#5 v1): one `ssh-keygen` away from working.
  privateKeyFormatUnsupported,

  /// A key still closed by its passphrase reached a session.
  privateKeyClosed,
  timeout,

  /// Only when opening a connection. On a working session the same socket
  /// error is [connectionLost].
  unreachable,

  /// The command may have carried on on the server without us.
  connectionLost,
  hostKeyRejected,

  /// A host never seen before, its key not yet trusted by a person.
  hostKeyUnconfirmed,

  /// No common algorithm: SHA-1 kex, `ssh-rsa` host keys and CBC are off unless
  /// asked for, as in OpenSSH 8.8+.
  algorithmsUnsupported,
  sudoRequired,
  sudoMissing,
  sudoPasswordRequired,
  homeDirectoryUnreadable,

  /// The account would not take or accept our key, the machine is reached by
  /// password.
  accessKeyRefused,
  packageManagerBusy,

  /// Signed in, but sshd runs nothing until the account's password is changed.
  passwordExpired,

  /// The same of the jump host, which then refuses to forward.
  jumpPasswordExpired,

  /// The server's own words, when it gave any, are [SshFailure.said].
  newPasswordRejected,
  commandFailed,
}

final class SshFailure extends AppFailure {
  const SshFailure(this.reason, {this.said});

  @override
  final SshFailureReason reason;

  /// What the server printed, shown as it came.
  final String? said;

  @override
  bool get expected => switch (reason) {
    SshFailureReason.authentication ||
    SshFailureReason.privateKeyUnreadable ||
    SshFailureReason.privateKeyFormatUnsupported ||
    SshFailureReason.timeout ||
    SshFailureReason.unreachable ||
    SshFailureReason.connectionLost ||
    SshFailureReason.hostKeyRejected ||
    SshFailureReason.hostKeyUnconfirmed ||
    SshFailureReason.algorithmsUnsupported ||
    SshFailureReason.sudoRequired ||
    SshFailureReason.sudoMissing ||
    SshFailureReason.sudoPasswordRequired ||
    SshFailureReason.homeDirectoryUnreadable ||
    SshFailureReason.accessKeyRefused ||
    SshFailureReason.packageManagerBusy ||
    SshFailureReason.passwordExpired ||
    SshFailureReason.jumpPasswordExpired ||
    SshFailureReason.newPasswordRejected => true,

    SshFailureReason.privateKeyClosed ||
    SshFailureReason.commandFailed => false,
  };

  @override
  bool operator ==(Object other) =>
      other is SshFailure && other.reason == reason && other.said == said;

  @override
  int get hashCode => Object.hash(SshFailure, reason, said);
}

enum ServerFailureReason {
  portInUse,
  dockerMissing,
  dockerNotRunning,
  dockerFailed,
  dockerPullRateLimit,

  /// Docker Hub refuses every address of a sanctioned region.
  dockerRegionBlocked,

  /// No image of the container builds on the server's processor.
  imageArchitecture,
  dockerCgroups,
  kernelTooOld,
  containerMissing,

  /// The stored container is on the server but not up.
  containerStopped,

  /// The other generation of AmneziaWG runs where the stored one was
  /// expected, as `amnezia-awg2` after `amnezia-awg`.
  containerReplaced,

  /// `docker run` refused because a container of ours already has the name.
  containerNameTaken,

  /// A move to another machine reached the source's own Docker by another
  /// address.
  sameMachine,

  /// The configure script said `[!] ERROR:` and stopped, its line is logged.
  containerRefused,

  /// A file on the server is not what the screen read before writing over it.
  changedElsewhere,

  /// The container runs, but the service inside never bound its port: its
  /// `start.sh` crashed, so `docker exec -d` left no listener behind.
  serviceNotListening,

  /// An address outside the subnet is not masqueraded, so the config would
  /// connect and carry nothing.
  subnetExhausted,

  /// The obfuscation set is already rolled back.
  obfuscationRejected,

  /// The container runs, its WireGuard-family interface does not.
  tunnelNotStarted,

  /// The issued peer is in the file but not on the interface.
  peerNotApplied,
  insufficientDiskSpace,
  unsupportedDistribution,

  /// Neither Linux nor FreeBSD, as `uname -s` names it.
  unsupportedSystem,

  /// A FreeBSD host runs AmneziaWG without Docker, and nothing else.
  needsDocker,

  /// `pkg` has no `amnezia-kmod` for this release or processor.
  freeBsdPackagesMissing,
  freeBsdPackagesFailed,

  /// `kldload if_amn` refused: a jail, or a VPS that shares its kernel.
  kernelModuleRefused,

  /// ipfw, pfSense or OPNsense own the rules a NAT would have to join.
  firewallForeign,

  /// `/etc/pf.conf` is someone's own, without the two `amnezia/*` anchors.
  pfConfigForeign,

  /// `awg0` exists and is not ours.
  tunnelInterfaceTaken,

  /// `S4` above what `if_amn` takes, nothing was written.
  freeBsdTransportJunkTooLarge,

  /// NixOS: `sshd_config` is a read-only store link, and the next rebuild would
  /// revert an edit.
  sshConfigDeclared,

  /// The timer that undoes an edit of sshd by itself would not stand, or would
  /// not stand down: nothing is changed, or it goes back within minutes.
  sshGuardFailed,

  /// `sshd -t` refused the configuration with our edit, which is taken back.
  sshConfigInvalid,

  /// `sshd -T` printed nothing to read, as where `sudo` asks for a password.
  sshConfigUnreadable,

  /// A `Match` block or a file read before ours still lets passwords in, so
  /// our edit is taken back.
  passwordLoginStillOn,

  /// NixOS: the daemon is a system module, so one started over SSH would have
  /// no unit.
  dockerNotDeclared,

  /// NixOS: the packages are the configuration's, changed by `nixos-rebuild`.
  packagesDeclared,

  /// The package manager refused the index update or the upgrade.
  packagesUpdateFailed,

  /// No `/dev/net/tun`: the container runs, the tunnel inside it cannot.
  tunDeviceMissing,

  /// The core in the container cannot make post-quantum keys: an image older
  /// than the one we install.
  xrayCoreTooOld,

  /// The core in the container takes an XHTTP uplink sent as OPTIONS for a
  /// CORS preflight and never reads it.
  xrayCoreTooOldForUplinkMethod,

  /// The core in the container frames what it keeps on Google Drive the old
  /// way, and the device's core reads only the new one.
  xrayCoreTooOldForGoogleDrive,

  /// The REALITY site's certificate chain is too short for the ML-DSA-65
  /// signature.
  xrayMldsa65SiteTooShort,

  /// REALITY got no handshake out of the site, so no client would get through.
  xrayRealitySiteRefused,

  /// The owner's domain does not lead to this server, or not only to it.
  xrayOwnSiteDomainElsewhere,

  /// The certificate authority did not reach the domain on 443, or refused it.
  xrayOwnSiteRefused,

  /// The certificate authority has issued too much for the domain lately.
  xrayOwnSiteLimited,

  /// The container takes no web server: too old, or without the network.
  xrayOwnSiteUnsupported,

  /// The chosen files hold no `index.html` to open the site with.
  xrayOwnSiteNoIndex,

  /// The pages would not fit into the archive a migration carries.
  xrayOwnSiteTooLarge,

  /// The core refused the new `server.json` in a test run, the old one stays.
  xrayConfigRejected,

  /// The core did not come up on the new `server.json`, the old one is back.
  xrayConfigRolledBack,

  /// Neither the new `server.json` nor the old one brought the core up.
  xrayNotServing,

  /// The container could not make or read its TLS certificate.
  xrayTlsCertificateFailed,

  /// The data volume outlived the container, and a new install would come up
  /// with the keys of every revoked access.
  dataVolumeNotRemoved,

  /// Another record still names the protocol, nothing was touched.
  protocolInUse,

  /// Nothing has been installed yet, the old machine still answers.
  migrationCaptureFailed,

  /// The new machine is installed but not restored, the old one is intact.
  migrationRestoreFailed,

  /// At that size the container carries a log or cache, not an identity.
  migrationArchiveTooLarge,

  /// A rebuild could not keep the image it replaces, so it would have nothing
  /// to go back to. Nothing was touched.
  rebuildImageNotKept,

  /// A container built again came up without its tunnel or service.
  rebuildNotReady,

  /// AmneziaDNS does not answer even the names it holds itself.
  resolverDown,

  /// AmneziaDNS answers its own names and none from upstream: the machine
  /// cannot reach the upstream resolvers over TLS.
  resolverUpstreamUnreachable,

  /// AmneziaDNS asking the root servers itself got no answer from the server.
  resolverRootsUnreachable,

  /// The forwarding AmneziaDNS would go back to from recursion got no answer
  /// from the server.
  resolverForwardingUnreachable,

  /// The same at an install, over a data volume that kept recursion.
  resolverRecursionUnreachable,

  /// AmneziaDNS gets answers and refuses them by DNSSEC.
  resolverDnssecRejected,
}

final class ServerFailure extends AppFailure {
  const ServerFailure(this.reason);

  @override
  final ServerFailureReason reason;

  @override
  bool get expected => switch (reason) {
    ServerFailureReason.portInUse ||
    ServerFailureReason.dockerMissing ||
    ServerFailureReason.dockerNotRunning ||
    ServerFailureReason.dockerPullRateLimit ||
    ServerFailureReason.dockerRegionBlocked ||
    ServerFailureReason.imageArchitecture ||
    ServerFailureReason.dockerCgroups ||
    ServerFailureReason.kernelTooOld ||
    ServerFailureReason.containerMissing ||
    ServerFailureReason.containerStopped ||
    ServerFailureReason.containerReplaced ||
    ServerFailureReason.containerNameTaken ||
    ServerFailureReason.sameMachine ||
    ServerFailureReason.subnetExhausted ||
    ServerFailureReason.obfuscationRejected ||
    ServerFailureReason.tunnelNotStarted ||
    ServerFailureReason.peerNotApplied ||
    ServerFailureReason.insufficientDiskSpace ||
    ServerFailureReason.unsupportedDistribution ||
    ServerFailureReason.unsupportedSystem ||
    ServerFailureReason.needsDocker ||
    ServerFailureReason.freeBsdPackagesMissing ||
    ServerFailureReason.kernelModuleRefused ||
    ServerFailureReason.firewallForeign ||
    ServerFailureReason.pfConfigForeign ||
    ServerFailureReason.tunnelInterfaceTaken ||
    ServerFailureReason.freeBsdTransportJunkTooLarge ||
    ServerFailureReason.dockerNotDeclared ||
    ServerFailureReason.packagesDeclared ||
    ServerFailureReason.sshConfigDeclared ||
    ServerFailureReason.sshConfigInvalid ||
    ServerFailureReason.sshConfigUnreadable ||
    ServerFailureReason.passwordLoginStillOn ||
    ServerFailureReason.tunDeviceMissing ||
    ServerFailureReason.xrayCoreTooOld ||
    ServerFailureReason.xrayCoreTooOldForUplinkMethod ||
    ServerFailureReason.xrayCoreTooOldForGoogleDrive ||
    ServerFailureReason.xrayMldsa65SiteTooShort ||
    ServerFailureReason.xrayRealitySiteRefused ||
    ServerFailureReason.xrayOwnSiteDomainElsewhere ||
    ServerFailureReason.xrayOwnSiteRefused ||
    ServerFailureReason.xrayOwnSiteLimited ||
    ServerFailureReason.xrayOwnSiteUnsupported ||
    ServerFailureReason.xrayOwnSiteNoIndex ||
    ServerFailureReason.xrayOwnSiteTooLarge ||
    ServerFailureReason.resolverUpstreamUnreachable ||
    ServerFailureReason.resolverRootsUnreachable ||
    ServerFailureReason.resolverForwardingUnreachable ||
    ServerFailureReason.resolverRecursionUnreachable ||
    ServerFailureReason.resolverDnssecRejected ||
    ServerFailureReason.changedElsewhere ||
    ServerFailureReason.dataVolumeNotRemoved ||
    ServerFailureReason.protocolInUse => true,

    ServerFailureReason.dockerFailed ||
    ServerFailureReason.freeBsdPackagesFailed ||
    ServerFailureReason.packagesUpdateFailed ||
    ServerFailureReason.containerRefused ||
    ServerFailureReason.serviceNotListening ||
    ServerFailureReason.xrayConfigRejected ||
    ServerFailureReason.xrayConfigRolledBack ||
    ServerFailureReason.xrayNotServing ||
    ServerFailureReason.xrayTlsCertificateFailed ||
    ServerFailureReason.migrationCaptureFailed ||
    ServerFailureReason.migrationRestoreFailed ||
    ServerFailureReason.migrationArchiveTooLarge ||
    ServerFailureReason.rebuildImageNotKept ||
    ServerFailureReason.rebuildNotReady ||
    ServerFailureReason.sshGuardFailed ||
    ServerFailureReason.resolverDown => false,
  };

  @override
  bool operator ==(Object other) =>
      other is ServerFailure && other.reason == reason;

  @override
  int get hashCode => Object.hash(ServerFailure, reason);
}

/// Why a patch could not be applied or asked about, mostly told before
/// anything is done.
enum PatchFailureReason {
  /// Nothing is known, which is not the same as the patch being absent.
  containerUnreachable,

  /// Our entrypoint is in place and the original it runs is gone. A guessed
  /// stock entrypoint would be unverifiable.
  entrypointDamaged,

  hostHasNoIpv6,

  /// `daemon.json` exists and is not JSON, a blind merge would replace it.
  dockerConfigUnreadable,

  systemdMissing,

  /// The host-agent container is down, so nothing re-applies the host half
  /// after a reboot.
  hostAgentNotRunning,

  /// podman behind a `docker` shim, the patch relies on Docker's own rules.
  runtimeNotDocker,

  /// `dockerd` reads another settings file (NixOS), so the merge changes
  /// nothing.
  dockerConfigElsewhere,

  containerLacksIpv6Tools,

  /// The record says the IPv6 patch is on, and the interface has no address of
  /// the family.
  tunnelLacksIpv6,

  portInUse,

  congestionControlUnavailable,

  /// No systemd on the machine, or its journal did not come back.
  journalUnavailable,

  /// The machine's owner set a limit, which is the detail.
  journalCapped,

  /// No `tc` in the image, so no steady rate.
  trafficControlMissing,

  /// The kernel would accept a rule for an address not up on the machine, and
  /// the tunnel would carry nothing.
  addressNotOnHost,

  /// No `awg-quick` or `ip rule` in the image for the chain's second interface.
  containerLacksChainTools,

  /// Applying without an exit would leave a patch that looks on and moves
  /// nothing.
  chainExitNotChosen,

  /// No `hashlimit`, or no chain Docker leaves alone to put it in.
  connectionRateUnavailable,

  /// `iptables` or `tc` is missing from the XRay container.
  markCountingToolsMissing,

  /// `iptables` or `tc` would not install, or the kernel refused `CONNMARK`,
  /// `connmark` or `fw`.
  markCountingUnavailable,

  /// The tunnel mimics nothing, so there is no probe to answer in kind.
  probeResponderNoProfile,

  /// No `string` match or no `REDIRECT` target in the container's iptables.
  probeResponderUnavailable,

  /// The same, for catching `.onion` lookups, or no tunnel interface.
  torUnavailable,

  /// `tor` would not install in the container.
  torMissing,

  /// Cloudflare refused or did not answer the WARP registration, the detail
  /// is its HTTP status.
  warpUnregistered,

  /// No `awg-quick`, `dnsmasq` or `ipset` in the container, or its firewall
  /// cannot match a lookup by name or an address by set.
  warpUnavailable,

  /// The container's firewall cannot match a name inside a connection.
  exitBanUnavailable,

  /// Both would route the same accesses' traffic by mark through a second
  /// interface, and either would take what the other meant to carry.
  warpBesideChain,

  /// The same, asked from the chain's side.
  chainBesideWarp,
}

final class PatchFailure extends AppFailure {
  const PatchFailure(this.reason, {this.detail = ''});

  @override
  final PatchFailureReason reason;

  /// An identifier or number the reason is about (the taken port), never a
  /// translated word. Empty otherwise.
  final String detail;

  @override
  bool get expected => switch (reason) {
    PatchFailureReason.containerUnreachable ||
    PatchFailureReason.hostHasNoIpv6 ||
    PatchFailureReason.dockerConfigUnreadable ||
    PatchFailureReason.dockerConfigElsewhere ||
    PatchFailureReason.runtimeNotDocker ||
    PatchFailureReason.systemdMissing ||
    PatchFailureReason.hostAgentNotRunning ||
    PatchFailureReason.containerLacksIpv6Tools ||
    PatchFailureReason.tunnelLacksIpv6 ||
    PatchFailureReason.portInUse ||
    PatchFailureReason.congestionControlUnavailable ||
    PatchFailureReason.journalUnavailable ||
    PatchFailureReason.journalCapped ||
    PatchFailureReason.trafficControlMissing ||
    PatchFailureReason.addressNotOnHost ||
    PatchFailureReason.containerLacksChainTools ||
    PatchFailureReason.chainExitNotChosen ||
    PatchFailureReason.connectionRateUnavailable ||
    PatchFailureReason.markCountingToolsMissing ||
    PatchFailureReason.markCountingUnavailable ||
    PatchFailureReason.probeResponderNoProfile ||
    PatchFailureReason.probeResponderUnavailable ||
    PatchFailureReason.torUnavailable ||
    PatchFailureReason.torMissing ||
    PatchFailureReason.warpUnregistered ||
    PatchFailureReason.warpUnavailable ||
    PatchFailureReason.exitBanUnavailable ||
    PatchFailureReason.warpBesideChain ||
    PatchFailureReason.chainBesideWarp => true,

    PatchFailureReason.entrypointDamaged => false,
  };

  @override
  bool operator ==(Object other) =>
      other is PatchFailure && other.reason == reason && other.detail == detail;

  @override
  int get hashCode => Object.hash(PatchFailure, reason, detail);

  @override
  String toString() =>
      detail.isEmpty ? super.toString() : '${super.toString()}($detail)';
}

enum ConfigFailureReason {
  missing,
  malformed,
  unsupportedProtocol,

  /// The three tunnels read no addresses as everything, nothing and a refusal,
  /// so the client refuses first.
  noAllowedAddresses,
  unsupportedVersion,
  incompleteQrSequence,
  subscriptionNotSupported,

  /// Both tunnels raise one peer, the rest would be dropped or mixed in.
  multiplePeers,
  backupFile,
  xraySetFile,

  /// Written by a later build, whose format this one cannot read.
  backupLaterFormat,

  /// Not a backup, or one cut short.
  backupUnreadable,

  /// Told at import: at connect the core would say it from inside the service,
  /// after the screen that could act on it is gone.
  unsupportedXrayFeature,

  /// Removed from xray-core itself, not merely unregistered in this build.
  xrayFeatureRemovedUpstream,

  /// A SIP003 plugin, named in the detail: no build of XRay runs one.
  shadowsocksPlugin,

  /// A REALITY field the engine would refuse, in a document that parsed.
  invalidXrayParameter,

  /// An AmneziaWG value the engine would fail the whole set on,
  /// [ConfigFailure.detail] is its key.
  invalidAwgParameter,

  /// The core would not build the document, [ConfigFailure.detail] is the
  /// section it refused.
  xrayRejected,

  /// The chain's exit is gone, and the entry alone would see every
  /// destination.
  chainExitMissing,

  /// The server chosen to go through is gone, cannot connect or is of
  /// another family.
  chainEntryMissing,

  /// A balancer would send traffic past the chain's other end.
  chainBalanced,

  /// XRay servers of one chain with another family between them: an engine
  /// process runs one core.
  chainSplitsXray,

  /// Addresses set to leave from a server of a chain that cannot let them out.
  chainStayUnreachable,

  /// A serverless session got a rule into a tunnel.
  rulesNeedTunnel,

  /// A country rule would silently stop applying.
  geoTablesMissing,

  /// A rule names a set the installed tables do not, and the core would refuse
  /// the whole config over it. The detail is its name.
  geoSetUnknown,

  /// The desktop service lacks a provider's table the session names and
  /// could not be handed it.
  providerTableNotHanded,

  /// A provider's table the session names is neither on this device nor
  /// could be fetched again.
  providerTableMissing,

  /// A fetched list, or the table the XRay core reads in its place, the
  /// session names is not on this device.
  ruleListMissing,

  /// The desktop service lacks a fetched list the session names and could not
  /// be handed it.
  ruleListNotHanded,

  /// The accepted provider rule sets could not be read while the server's
  /// own or its subscription's is on. [ConfigFailure.detail] is the server's
  /// id.
  providerRulesUnreadable,

  /// As [providerRulesUnreadable], while the sets are still being read: a
  /// config built now would carry none of them.
  providerRulesReading,

  /// The settings profiles are still being read: a config built now would
  /// carry the standard settings.
  settingsReading,

  passphraseRequired,
  passphraseWrong,

  /// An edited file turned AmneziaWG into WireGuard or back: that is another
  /// container, which an import adds rather than an edit swaps.
  editChangedProtocol,

  /// Android before 13, or a device without IPsec tunnels.
  ikev2Unavailable,

  /// The system raises the interface, so there is no engine to listen on a port.
  systemTunnelAsProxy,

  /// The proxy mode is on without a user or a password.
  proxyIncomplete,

  /// A strongSwan profile of a kind Android's own client does not raise.
  /// [ConfigFailure.detail] is its type.
  ikev2ProfileUnsupported,
}

final class ConfigFailure extends AppFailure {
  const ConfigFailure(this.reason, {this.detail = ''});

  @override
  final ConfigFailureReason reason;

  /// An identifier the reason is about (an XRay transport), never a translated
  /// word. Empty otherwise.
  final String detail;

  @override
  bool get expected => switch (reason) {
    ConfigFailureReason.missing ||
    ConfigFailureReason.malformed ||
    ConfigFailureReason.unsupportedProtocol ||
    ConfigFailureReason.noAllowedAddresses ||
    ConfigFailureReason.unsupportedVersion ||
    ConfigFailureReason.incompleteQrSequence ||
    ConfigFailureReason.subscriptionNotSupported ||
    ConfigFailureReason.multiplePeers ||
    ConfigFailureReason.backupFile ||
    ConfigFailureReason.xraySetFile ||
    ConfigFailureReason.backupLaterFormat ||
    ConfigFailureReason.backupUnreadable ||
    ConfigFailureReason.unsupportedXrayFeature ||
    ConfigFailureReason.xrayFeatureRemovedUpstream ||
    ConfigFailureReason.shadowsocksPlugin ||
    ConfigFailureReason.invalidXrayParameter ||
    ConfigFailureReason.invalidAwgParameter ||
    ConfigFailureReason.xrayRejected ||
    ConfigFailureReason.geoTablesMissing ||
    ConfigFailureReason.geoSetUnknown ||
    ConfigFailureReason.providerTableNotHanded ||
    ConfigFailureReason.providerTableMissing ||
    ConfigFailureReason.ruleListMissing ||
    ConfigFailureReason.ruleListNotHanded ||
    ConfigFailureReason.providerRulesUnreadable ||
    ConfigFailureReason.providerRulesReading ||
    ConfigFailureReason.settingsReading ||
    ConfigFailureReason.passphraseRequired ||
    ConfigFailureReason.passphraseWrong ||
    ConfigFailureReason.editChangedProtocol ||
    ConfigFailureReason.ikev2Unavailable ||
    ConfigFailureReason.systemTunnelAsProxy ||
    ConfigFailureReason.proxyIncomplete ||
    ConfigFailureReason.ikev2ProfileUnsupported => true,

    ConfigFailureReason.chainExitMissing ||
    ConfigFailureReason.chainEntryMissing ||
    ConfigFailureReason.chainBalanced ||
    ConfigFailureReason.chainSplitsXray ||
    ConfigFailureReason.chainStayUnreachable ||
    ConfigFailureReason.rulesNeedTunnel => false,
  };

  @override
  bool operator ==(Object other) =>
      other is ConfigFailure &&
      other.reason == reason &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(ConfigFailure, reason, detail);

  @override
  String toString() =>
      detail.isEmpty ? super.toString() : '${super.toString()}($detail)';
}

enum TunnelFailureReason {
  permissionDenied,
  serviceUnavailable,
  serviceOutdated,

  /// The service is past this copy, left running by an update of the files.
  applicationOutdated,

  /// Something that is not the service holds the pipe, the session is
  /// withheld.
  serviceImpostor,

  /// Usually another VPN raising an adapter at the same moment.
  adapterFailed,

  /// A Windows policy forbids installing devices, the adapter among them.
  adapterBlocked,

  /// The Windows service that finishes a new adapter is disabled.
  adapterServiceOff,
  alreadyRunning,

  /// Android: a start is already waiting for the person to allow the VPN.
  permissionPending,
  startFailed,

  /// The session settings are longer than the service takes, not sent.
  requestTooLarge,
  channelMissing,

  /// The driver failed under a session, which the service took down.
  splitTunnelFailed,

  /// Installing or removing the driver did not take, the service log says why.
  splitDriverFailed,

  splitDriverDeclined,

  /// The helper's folder is writable by this account, so the prompt would
  /// elevate whatever file is there by then.
  splitDriverExposed,

  /// Nothing to come back to, or the app is the always-on VPN and the system
  /// would raise the tunnel again within seconds.
  pauseUnavailable,

  /// The kill switch permits only the tunnel, and a proxy session holds none.
  proxyUnderKillSwitch,

  proxyPortUnavailable,

  /// Another program's routes or rules sit in the routing tables or at the
  /// rule priorities the Linux service lays the tunnel's in.
  routingConflict,

  /// The server never answered a handshake: a config it no longer knows or a
  /// blocked port.
  handshakeTimeout,

  /// Neither the encrypted resolvers nor the network found the server's name.
  serverUnresolved,

  /// [handshakeTimeout] over a network nothing outside answers either.
  noInternet,

  /// [handshakeTimeout] over a network held at a sign-in page.
  captivePortal,

  /// The engine process died under a tunnel up or coming up. The automatic
  /// connection counts it, since a config can cause it every time.
  engineStopped,

  /// The IKEv2 server would not take the device's identity, credentials or
  /// proposals.
  ikeRefused,

  /// The client certificate would not open, or its key is not RSA.
  ikeCredentials,

  /// The server is in the LAN, which Android 17 shuts to the app without
  /// the local network permission.
  localNetworkDenied,
}

final class TunnelFailure extends AppFailure {
  const TunnelFailure(this.reason);

  @override
  final TunnelFailureReason reason;

  @override
  bool get expected => switch (reason) {
    TunnelFailureReason.permissionDenied ||
    TunnelFailureReason.serviceUnavailable ||
    TunnelFailureReason.serviceOutdated ||
    TunnelFailureReason.applicationOutdated ||
    TunnelFailureReason.adapterFailed ||
    TunnelFailureReason.adapterBlocked ||
    TunnelFailureReason.adapterServiceOff ||
    TunnelFailureReason.channelMissing ||
    TunnelFailureReason.requestTooLarge ||
    TunnelFailureReason.splitDriverDeclined ||
    TunnelFailureReason.splitDriverExposed ||
    TunnelFailureReason.pauseUnavailable ||
    TunnelFailureReason.proxyUnderKillSwitch ||
    TunnelFailureReason.proxyPortUnavailable ||
    TunnelFailureReason.routingConflict ||
    TunnelFailureReason.handshakeTimeout ||
    TunnelFailureReason.serverUnresolved ||
    TunnelFailureReason.noInternet ||
    TunnelFailureReason.captivePortal ||
    TunnelFailureReason.ikeRefused ||
    TunnelFailureReason.ikeCredentials ||
    TunnelFailureReason.localNetworkDenied => true,

    TunnelFailureReason.serviceImpostor ||
    TunnelFailureReason.alreadyRunning ||
    TunnelFailureReason.permissionPending ||
    TunnelFailureReason.startFailed ||
    TunnelFailureReason.splitDriverFailed ||
    TunnelFailureReason.splitTunnelFailed ||
    TunnelFailureReason.engineStopped => false,
  };

  @override
  bool operator ==(Object other) =>
      other is TunnelFailure && other.reason == reason;

  @override
  int get hashCode => Object.hash(TunnelFailure, reason);
}

/// A refusal of this device's own proxy settings, which every other server
/// would meet as well.
bool refusesProxySettings(AppFailure? failure) => switch (failure) {
  ConfigFailure(reason: ConfigFailureReason.proxyIncomplete) ||
  TunnelFailure(
    reason: TunnelFailureReason.proxyUnderKillSwitch ||
        TunnelFailureReason.proxyPortUnavailable,
  ) => true,
  _ => false,
};

enum PlatformFailureReason {
  channelMissing,
  callFailed,

  /// An error the app has no name for, only the log says which.
  unexpected,
}

final class PlatformFailure extends AppFailure {
  const PlatformFailure(this.reason);

  @override
  final PlatformFailureReason reason;

  @override
  bool get expected => switch (reason) {
    PlatformFailureReason.channelMissing => true,

    PlatformFailureReason.callFailed ||
    PlatformFailureReason.unexpected => false,
  };

  @override
  bool operator ==(Object other) =>
      other is PlatformFailure && other.reason == reason;

  @override
  int get hashCode => Object.hash(PlatformFailure, reason);
}

enum StorageFailureReason {
  /// The keychain did not answer, the data and maybe the key are intact.
  keychainUnavailable,

  /// The file did not open, parse or decrypt, and is left alone.
  unreadable,

  /// The key is gone from a keychain that answers, only a reset moves on.
  lost,
  writeFailed,
  deleteFailed,
}

final class StorageFailure extends AppFailure {
  const StorageFailure(this.reason, {this.detail});

  @override
  final StorageFailureReason reason;

  /// A code from the system, never a path. Two failures of one reason are
  /// equal whatever it says.
  final String? detail;

  @override
  bool get expected => switch (reason) {
    StorageFailureReason.keychainUnavailable ||
    StorageFailureReason.unreadable ||
    StorageFailureReason.lost ||
    StorageFailureReason.writeFailed ||
    StorageFailureReason.deleteFailed => false,
  };

  @override
  bool operator ==(Object other) =>
      other is StorageFailure && other.reason == reason;

  @override
  int get hashCode => Object.hash(StorageFailure, reason);
}

enum ProfileFailureReason {
  /// Under a profile, a section it takes from the standard settings.
  sectionInherited,

  /// The profile being edited was deleted meanwhile.
  gone,

  /// A section of the draft was stored by somebody else meanwhile.
  changedMeanwhile,
}

final class ProfileFailure extends AppFailure {
  const ProfileFailure(this.reason);

  @override
  final ProfileFailureReason reason;

  @override
  bool get expected => true;

  @override
  bool operator ==(Object other) =>
      other is ProfileFailure && other.reason == reason;

  @override
  int get hashCode => Object.hash(ProfileFailure, reason);
}

enum FileFailureReason {
  /// Refused before the bytes are in memory.
  tooLarge,

  unreadable,

  /// Read, but no picture decodes from it.
  notAPicture,

  notAFont,
}

final class FileFailure extends AppFailure {
  const FileFailure(this.reason);

  @override
  final FileFailureReason reason;

  @override
  bool get expected => switch (reason) {
    FileFailureReason.tooLarge ||
    FileFailureReason.unreadable ||
    FileFailureReason.notAPicture ||
    FileFailureReason.notAFont => true,
  };

  @override
  bool operator ==(Object other) =>
      other is FileFailure && other.reason == reason;

  @override
  int get hashCode => Object.hash(FileFailure, reason);
}

enum SubscriptionFailureReason {
  /// Not `https`, a redirect off it, or an answer other than 200.
  refused,
  unreachable,
  tooLarge,

  /// It answered, but no server could be read out of it.
  empty,

  notHttps,

  duplicate,

  /// The fallback given is the address itself.
  sameAddress,

  /// The provider answered with its own reason instead of servers.
  provider,

  /// The provider counts devices and this one is past its limit.
  deviceLimit,

  /// The provider counts devices and got no device id.
  deviceIdRequired,
}

/// The servers already laid in stay when an update fails.
final class SubscriptionFailure extends AppFailure {
  const SubscriptionFailure(this.reason, {this.said, this.askAfter});

  @override
  final SubscriptionFailureReason reason;

  /// The provider's own words for [SubscriptionFailureReason.provider],
  /// shown as they came.
  final String? said;

  /// The provider's `retry-after`: nothing unattended asks before it.
  final DateTime? askAfter;

  @override
  bool get expected => true;

  @override
  bool operator ==(Object other) =>
      other is SubscriptionFailure &&
      other.reason == reason &&
      other.said == said &&
      other.askAfter == askAfter;

  @override
  int get hashCode => Object.hash(SubscriptionFailure, reason, said, askAfter);
}

enum PremiumFailureReason {
  noKey,

  /// Another key is the advice.
  keyRejected,

  /// The gateway said no at the device limit: another key would not help, and
  /// the advice is the opposite of [keyRejected].
  forbidden,

  /// The gateway found no active subscription for the key: renewal is the
  /// advice.
  inactive,

  /// The gateway asks for a newer app than this one.
  updateRequired,

  /// Too many requests, or a CAPTCHA this app does not show: later is the
  /// advice.
  rateLimited,

  /// No route reached the gateway, or something else answered in its place.
  unreached,

  /// The gateway answered in a shape not read here.
  unavailable,

  /// An issue reached the gateway and no answer came back, so a device slot
  /// may be spent: the advice is the device count, not another try.
  outcomeUnknown,

  /// This build carries no gateway key: no try will ever reach it.
  notOffered,
}

final class PremiumFailure extends AppFailure {
  const PremiumFailure(this.reason);

  @override
  final PremiumFailureReason reason;

  @override
  bool get expected => true;

  @override
  bool operator ==(Object other) =>
      other is PremiumFailure && other.reason == reason;

  @override
  int get hashCode => Object.hash(PremiumFailure, reason);
}

/// Signing in to Google for XDRIVE and making its folder.
enum GoogleFailureReason {
  unreachable,

  /// The client id or secret is not the owner's «TVs and Limited Input
  /// devices» client.
  clientRefused,

  denied,

  /// The code ran out before anybody entered it.
  expired,

  /// Anything else Google said no to.
  refused,
}

final class GoogleFailure extends AppFailure {
  const GoogleFailure(this.reason);

  @override
  final GoogleFailureReason reason;

  @override
  bool get expected => true;

  @override
  bool operator ==(Object other) =>
      other is GoogleFailure && other.reason == reason;

  @override
  int get hashCode => Object.hash(GoogleFailure, reason);
}

/// Why downloaded geo tables were not installed, the previous ones stay.
enum GeoTablesFailureReason {
  unreachable,

  /// A non-OK status, a redirect off HTTPS, or an unknown release address.
  refused,
  tooLarge,

  digestMismatch,

  malformed,

  /// A declared country, or a set the previous tables carried and a rule uses.
  setsMissing,
  storageFailed,

  /// Desktop engines read the service's copy, so tables it refused are unseen.
  serviceRefused,
}

final class GeoTablesFailure extends AppFailure {
  const GeoTablesFailure(this.reason, {this.detail = ''});

  @override
  final GeoTablesFailureReason reason;

  /// Comma-separated set codes for [GeoTablesFailureReason.setsMissing],
  /// empty otherwise.
  final String detail;

  @override
  bool get expected => switch (reason) {
    GeoTablesFailureReason.unreachable ||
    GeoTablesFailureReason.refused ||
    GeoTablesFailureReason.tooLarge => true,

    GeoTablesFailureReason.digestMismatch ||
    GeoTablesFailureReason.malformed ||
    GeoTablesFailureReason.setsMissing ||
    GeoTablesFailureReason.storageFailed ||
    GeoTablesFailureReason.serviceRefused => false,
  };

  @override
  bool operator ==(Object other) =>
      other is GeoTablesFailure &&
      other.reason == reason &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(GeoTablesFailure, reason, detail);

  @override
  String toString() =>
      detail.isEmpty ? super.toString() : '${super.toString()}($detail)';
}

enum WebDavFailureReason {
  unreachable,

  /// Not trusted by the system and not the one confirmed by hand.
  untrusted,

  /// Not trusted by the system and no longer the one confirmed by hand.
  certificateChanged,

  /// Plain HTTP to a non-local address would send the password in the clear.
  insecure,

  /// 401 or 403.
  unauthorized,

  folderMissing,

  notWebDav,

  noBackup,

  /// 507.
  full,

  /// Any other answer, a redirect included.
  refused,
  tooLarge,

  /// The storage is in the LAN, which Android 17 shuts to the app without the
  /// local network permission.
  localNetworkDenied,
}

final class WebDavFailure extends AppFailure {
  const WebDavFailure(this.reason, {this.certificate = ''});

  @override
  final WebDavFailureReason reason;

  /// SHA-256 of the presented certificate for the two certificate reasons,
  /// empty otherwise.
  final String certificate;

  @override
  bool get expected => switch (reason) {
    WebDavFailureReason.unreachable ||
    WebDavFailureReason.untrusted ||
    WebDavFailureReason.certificateChanged ||
    WebDavFailureReason.insecure ||
    WebDavFailureReason.unauthorized ||
    WebDavFailureReason.folderMissing ||
    WebDavFailureReason.notWebDav ||
    WebDavFailureReason.noBackup ||
    WebDavFailureReason.full ||
    WebDavFailureReason.refused ||
    WebDavFailureReason.tooLarge ||
    WebDavFailureReason.localNetworkDenied => true,
  };

  @override
  bool operator ==(Object other) =>
      other is WebDavFailure &&
      other.reason == reason &&
      other.certificate == certificate;

  @override
  int get hashCode => Object.hash(WebDavFailure, reason, certificate);
}

enum UpdateFailureReason {
  unreachable,

  /// A non-OK status, a redirect off HTTPS, or an answer past its ceiling.
  refused,

  /// The manifest is not signed by the release key.
  unsigned,

  /// The manifest was signed before one already seen: an old one served in
  /// place of the latest.
  stale,

  /// The file is not the one the signed manifest names.
  digestMismatch,

  noAsset,

  /// Android: installing packages is not allowed for this application.
  notPermitted,

  cancelled,

  installRefused,
}

final class UpdateFailure extends AppFailure {
  const UpdateFailure(this.reason);

  @override
  final UpdateFailureReason reason;

  @override
  bool get expected => switch (reason) {
    UpdateFailureReason.unreachable ||
    UpdateFailureReason.refused ||
    UpdateFailureReason.notPermitted ||
    UpdateFailureReason.cancelled => true,
    UpdateFailureReason.unsigned ||
    UpdateFailureReason.stale ||
    UpdateFailureReason.digestMismatch ||
    UpdateFailureReason.noAsset ||
    UpdateFailureReason.installRefused => false,
  };

  @override
  bool operator ==(Object other) =>
      other is UpdateFailure && other.reason == reason;

  @override
  int get hashCode => Object.hash(UpdateFailure, reason);
}

/// Why the Windows DPI bypass component could not be had, mirrors the
/// service's words.
enum DpiEngineFailureReason {
  /// The UAC prompt was answered no.
  declined,

  /// The helper would run from a folder this account can write to.
  exposed,

  /// WinDivert has no signed driver for arm64, zapret2 builds nfqws2 for
  /// some processors only.
  unsupported,

  unreachable,

  /// The archive holds files other than the pinned ones.
  digestMismatch,

  /// An antivirus refused or took a file.
  blocked,

  notInstalled,
  busy,

  /// No network interface to write past the tunnel on.
  noInterface,

  unresolved,
  removeFailed,
  serviceUnavailable,
}

final class DpiEngineFailure extends AppFailure {
  const DpiEngineFailure(this.reason);

  @override
  final DpiEngineFailureReason reason;

  @override
  bool get expected => switch (reason) {
    DpiEngineFailureReason.digestMismatch ||
    DpiEngineFailureReason.removeFailed => false,
    DpiEngineFailureReason.declined ||
    DpiEngineFailureReason.exposed ||
    DpiEngineFailureReason.unsupported ||
    DpiEngineFailureReason.unreachable ||
    DpiEngineFailureReason.blocked ||
    DpiEngineFailureReason.notInstalled ||
    DpiEngineFailureReason.busy ||
    DpiEngineFailureReason.noInterface ||
    DpiEngineFailureReason.unresolved ||
    DpiEngineFailureReason.serviceUnavailable => true,
  };

  @override
  bool operator ==(Object other) =>
      other is DpiEngineFailure && other.reason == reason;

  @override
  int get hashCode => Object.hash(DpiEngineFailure, reason);
}
