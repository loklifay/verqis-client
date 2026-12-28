import 'dart:io';

import 'package:meta/meta.dart';

import '../../domain/connection/connection_state.dart';
import '../../domain/network/trusted_network.dart';
import '../../domain/settings/port_holder.dart';
import '../../domain/settings/proxy_profile.dart';
import '../../domain/traffic/dns_transport.dart';
import '../../domain/traffic/local_network_route.dart';
import '../../domain/traffic/resolver_check.dart';
import '../../domain/traffic/resolver_comparison.dart';
import '../../domain/traffic/route_explanation.dart';
import '../../domain/connection/dual_path_mode.dart';
import '../../domain/connection/failure_layers.dart';
import '../../domain/connection/live_answer.dart';
import '../../domain/server/port_range.dart';
import '../../domain/server/traffic_cover.dart';
import '../diagnostics/platform_diagnostics.dart';
import 'platform_logs.dart';
import 'probe_result.dart';
import 'xray_probe_answers.dart';
import 'xray_rejection.dart';

/// [connectedFor] comes from the service, which outlives the UI process and
/// alone knows when the session began.
@immutable
final class TunnelStatus {
  const TunnelStatus({
    required this.status,
    this.connectedFor = Duration.zero,
    this.stage = ConnectingStage.initial,
    this.dnsGuard = DnsGuard.off,
    this.nameRouting = NameRoutingState.off,
    this.resolver = ResolverState.off,
    this.settling = false,
    this.killSwitch = KillSwitchState.off,
    this.killSwitchShortfall = KillSwitchShortfall.none,
    this.invisibility = InvisibilityState.off,
    this.appBlock = AppBlockState.off,
    this.appBlockShortfall,
    this.network = NetworkReachability.unknown,
    this.pauseLeft,
    this.killSwitchLifted = false,
    this.killSwitchTrialLeft,
    this.retryLeft,
    this.retryWait,
    this.networkHeld = false,
    this.systemAlwaysOn,
    this.systemLockdown,
    this.downInTrustedNetwork = false,
    this.downForPortal = false,
    this.stopAsked = false,
    this.stops = 0,
    this.unsaved = false,
    this.unanswered = false,
    this.starved = false,
    this.localNetworksBehind = false,
    this.appsBehind = false,
    this.currentNetwork,
    this.proxy = ProxySession.none,
    this.foreignTunnels = const <ForeignTunnel>[],
    this.unreachableGateways = const <LocalNetworkRoute>[],
    this.dpiEngine = DpiEngineState.off,
    this.session,
    this.killSwitchPrograms = 0,
    this.configDigest,
    this.entry,
    this.appsLetThrough = const <String, DateTime>{},
  });

  static const TunnelStatus disconnected = TunnelStatus(
    status: ConnectionStatus.disconnected,
  );

  final ConnectionStatus status;
  final Duration connectedFor;

  final ConnectingStage stage;

  /// Always [DnsGuard.off] off Windows.
  final DnsGuard dnsGuard;

  final NameRoutingState nameRouting;

  /// Always [ResolverState.off] off Windows or when the session asked for none.
  final ResolverState resolver;

  /// A session still laying its routes and resolver, which may read connected
  /// before it carries anything. Desktop only.
  final bool settling;

  /// Whether the session carries traffic.
  bool get isUp => status == ConnectionStatus.connected && !settling;

  /// Always [KillSwitchState.off] off Windows.
  final KillSwitchState killSwitch;

  final KillSwitchShortfall killSwitchShortfall;

  /// The programs a strict set holds when it holds only the chosen ones, zero
  /// when it holds the whole machine or nothing.
  final int killSwitchPrograms;

  final InvisibilityState invisibility;

  /// The desktop service's, Android says it with the statistics.
  final AppBlockState appBlock;

  /// Null while every listed program is blocked, and off the desktop.
  final AppBlockShortfall? appBlockShortfall;

  /// Asked of the platform, even while the tunnel is down: a fallback chain
  /// must know the device is offline before it blames a server.
  final NetworkReachability network;

  /// How long until a paused tunnel comes back by itself, as of this status:
  /// the platform's timer does not follow the wall clock. Beside [status], as
  /// to everything acting on a tunnel a pause is a disconnect.
  final Duration? pauseLeft;

  /// Whether the kill switch is off until the next connection, after a pause
  /// or an exhausted fallback. Asked of the service, or a client started
  /// meanwhile would say «strict» over an open machine. Windows only.
  final bool killSwitchLifted;

  /// How long until a trial of the strict kill switch ends by itself, read as
  /// [pauseLeft] is. Desktop only.
  final Duration? killSwitchTrialLeft;

  /// How long until the desktop service raises a tunnel that is down again, out
  /// of [retryWait], read as [pauseLeft] is.
  final Duration? retryLeft;
  final Duration? retryWait;

  /// Whether the soft kill switch keeps the network closed after a session that
  /// broke, until a stop or the next session. Desktop only.
  final bool networkHeld;

  /// The one state a pause cannot survive: the system restarts an always-on
  /// VPN within seconds. Android only, null where no running service could
  /// read it, which is not «off».
  final bool? systemAlwaysOn;

  /// Whether the system blocks connections without the VPN, read as
  /// [systemAlwaysOn] is.
  final bool? systemLockdown;

  /// Whether a network rule holds the tunnel down, beside [status] as
  /// [pauseLeft] is.
  final bool downInTrustedNetwork;

  /// Down so the sign-in page of the network can open, raised again once the
  /// network lets traffic through.
  final bool downForPortal;

  /// A [ConnectionStatus.disconnected] that somebody asked for, from this
  /// process or another, as opposed to a tunnel that went down by itself.
  final bool stopAsked;

  /// The stops asked for since the desktop service started, interim ones
  /// apart. A change while a session lowered for an errand is down means
  /// somebody stopped it meanwhile. Zero where nothing counts them.
  final int stops;

  /// A setting the desktop service holds but could not write down, after a
  /// retry too: its next boot would act on the one before.
  final bool unsaved;

  /// A connected session the service reconnected and still heard nothing
  /// back from.
  final bool unanswered;

  /// A live XRay session whose server answers too little of what it is asked,
  /// for as long as the engine judges so.
  final bool starved;

  /// A live Android session whose local networks moved while the system
  /// refused every rebuild of its interface, so the bypass still routes the
  /// ones it was built for.
  final bool localNetworksBehind;

  /// The same for a listed application installed since the interface was built.
  final bool appsBehind;

  /// The reading the service decided its rules on, so no second reading can
  /// disagree with them. Null elsewhere, Android asks the system channel.
  final ObservedNetwork? currentNetwork;

  /// [ProxySession.none] for a session that raised an interface.
  final ProxySession proxy;

  /// Other tunnels whose routes take this session's traffic. Windows only.
  final List<ForeignTunnel> foreignTunnels;

  /// Networks behind a gateway no adapter of this machine stands next to, so
  /// no route was laid for them. Desktop only.
  final List<LocalNetworkRoute> unreachableGateways;

  /// Windows only.
  final DpiEngineState dpiEngine;

  /// Null where the platform names none: Android, an older service, or no
  /// session at all.
  final RunningSession? session;

  /// The digest of the settings the session was raised with, whoever raised
  /// it, null while disconnected.
  final String? configDigest;

  /// The server address the session leaves the machine for, the one
  /// destination past the tunnel. Desktop only, null before it reached one.
  final InternetAddress? entry;

  /// Blocked apps the Android service let through from its notification and
  /// the client has not taken yet, to the end of each pause.
  final Map<String, DateTime> appsLetThrough;
}

/// Failures arrive as `AppFailure`, from the futures and on [status]. No
/// platform exception crosses it.
abstract interface class TunnelChannel {
  Future<void> start(Map<String, Object?> config);

  /// [openNetwork] lifts the strict mode until the next start or stop, after a
  /// fallback chain ran out. [switching]: a start into another server follows,
  /// so the network stays closed. [interim]: not counted in the stops.
  Future<void> stop({
    bool openNetwork = false,
    bool switching = false,
    bool interim = false,
  });

  /// The side that outlives this process raises it again at [until].
  /// [openNetwork] lifts the strict kill switch meanwhile, ignored where the
  /// kill switch is not this app's.
  Future<void> pause(DateTime until, {required bool openNetwork});

  /// Ends the pause the way its timer would, by raising the tunnel now.
  Future<void> resumeNow();

  /// For a live session, null stops hopping. The config carries the same plan,
  /// since the side keeping the cadence outlives this process.
  Future<void> setPortHopping(PortHoppingPlan? plan);

  /// For a live session, null stops it. [targets] come from the profile: which
  /// tunnel address answers an echo depends on the server's subnet.
  Future<void> setTrafficCover(TrafficCover? cover, List<String> targets);

  /// The running half of clearing the list, the next connection carries the
  /// list in its config.
  Future<void> forgetAutoBypass();

  /// [forgetAutoBypass] for one name, the rest of the list stays live.
  Future<void> forgetAutoBypassName(String name);

  /// Asks again for a second channel the system refused on every retry,
  /// without rebuilding the session. Android only.
  Future<void> retrySecondChannel();

  /// Null where no session is up or its engine cannot say. Either argument may
  /// be empty. An [app] — a package on Android, an executable path on the
  /// desktop — asks what the session does with that app's flows as well.
  Future<RouteExplanation?> explainRoute(
    String name,
    List<String> addresses, {
    String? app,
  });

  /// Whether a resolver at [address] answers through the live tunnel, asked
  /// past this device's rules. [datagram] insists on UDP, which an XRay session
  /// skips for TCP. Null with no session or where the engine cannot ask.
  Future<bool?> probeResolver(String address, {bool datagram = false});

  /// At which stage the resolver at [address] fails over [transport] through
  /// the live tunnel, never asked again in the open. Null where the engine
  /// cannot ask and after [until], which only the desktop heeds.
  Future<ResolverCheck?> checkResolver(
    String address,
    DnsTransport transport, {
    Future<void>? until,
  });

  /// This device's address on each network a neighbour could reach a shared
  /// proxy port through, the likeliest first. Asked before a sharing session
  /// is up.
  Future<List<ProxyAddress>> shareAddresses();

  /// Lets a guest in at the shared port of the live session, false where the
  /// port refused or takes none. Asked only where [ProxySession.guests] is set.
  Future<bool> admitProxyGuest(ProxyInvitation invitation);

  /// Ends the invitation [id] with everything open on it, false where nobody
  /// of that id is let in.
  Future<bool> revokeProxyGuest(String id);

  /// Who listens on local TCP [port], null where nothing does or the platform
  /// cannot see other programs' sockets.
  Future<PortHolder?> portHolder(int port);

  /// What the session resolved last, newest first, from the engine's memory,
  /// null where no session is up or its engine sees no names.
  Future<List<String>?> recentNames();

  /// What [tunnelResolver], asked through the live tunnel past this device's
  /// rules, and the network's own resolver, asked past the tunnel, say about
  /// [name]. Null with no session or where the engine cannot ask.
  Future<ResolverComparison?> compareResolvers(
    String name,
    String tunnelResolver,
  );

  /// What the running session made of [config]. One not applied changes
  /// nothing: the platform takes a config whole or not at all.
  Future<LiveAnswer> reconfigure(Map<String, Object?> config);

  /// The [TunnelStatus.appsLetThrough] the client has taken, which the
  /// session now learns from its config. Android only.
  Future<void> forgetAppsLetThrough(Map<String, DateTime> taken);

  /// A hand on the tunnel: no network rule moves it until the device is on
  /// another network.
  Future<void> holdNetworkRules();

  /// Drops what the platform keeps to raise a tunnel without the app: the
  /// service's rules, session, invisibility wish and kill switch mode on the
  /// desktop, the last config, tile server and IKEv2 profile on Android.
  Future<void> forgetSession();

  /// Drops what the platform keeps to raise a tunnel without the app when it
  /// raises one of [serverIds] or returns to one: the session, its pause and
  /// the return owed to it. A session up keeps it.
  Future<void> forgetServers(Set<String> serverIds);

  /// Whether what shows the server without the app hides its name from now on,
  /// with a session or none. Android only.
  Future<void> hideServerName({required bool hidden});

  /// The servers of networks changed under a live session, in the shape the
  /// config carries them, the session itself is not touched. False where no
  /// session took them.
  Future<bool> setNetworkServers(List<Object?> entries);

  /// The circle the notification's «Change server» steps through, in the
  /// shape the config carries it, changed under a live session. False where
  /// no session took it, and always on a platform without that notification.
  Future<bool> setServerCircle(List<Object?> entries);

  /// The server's addresses as a session finds them, encrypted resolvers first:
  /// [resolvers], then the engines' own. Throws where nothing could ask, which
  /// leaves the name to the network's resolver.
  Future<List<InternetAddress>> resolveServer(
    String host,
    List<String> resolvers,
  );

  /// One answer per document in their order, each asked under [timeout].
  /// Throws where this platform could not ask. [aroundTunnel] asks past a live
  /// XRay session. [until] ends the batches, the rest is `cancelled`.
  Future<List<ProbeResult>> probeXray(
    List<String> documents, {
    required Duration timeout,
    bool aroundTunnel = false,
    Future<void>? until,
  });

  /// The same cores as [probeXray], each asked for [host] with a request
  /// padded past the 16-24 KB where a filter freezes a connection to a
  /// foreign host. Throws where this platform could not ask.
  Future<List<FreezeVerdict>> checkXrayFreeze(
    List<String> documents, {
    required String host,
    required Duration timeout,
    bool aroundTunnel = false,
  });

  /// Whether each of [doors], a host and port, opens over TCP, and what the first
  /// server [document] dials answers to its TLS greeting, each step under
  /// [timeout]. Throws where this platform could not ask.
  Future<ServerReach> reachServer({
    List<String> doors = const <String>[],
    String? document,
    required Duration timeout,
    bool aroundTunnel = false,
  });

  /// Starts nothing. Null where the core takes all of [document], throws where
  /// this platform could not ask.
  Future<XrayRejection?> validateXray(String document);

  /// For a live session: the room for the link is reserved when it is raised,
  /// while when to use it changes often. Android only.
  Future<void> setDualPath(DualPathMode mode);

  Future<void> requestStatus();

  Stream<TunnelStatus> get status;

  Stream<TunnelStatistics> get statistics;

  /// Off by default: a tunnel's log records where its user went. Nothing is
  /// written past [until], also by a process that outlives the window, and a
  /// file the tunnel keeps stays within [sizeLimit] bytes.
  Future<void> setSaveLogs({
    required bool enabled,
    required DateTime? until,
    required int sizeLimit,
  });

  /// Whether [setSaveLogs]'s size limit bounds anything: only a log file of
  /// the tunnel's own, not the service's fixed ring.
  bool get boundsLogSize;

  Future<bool> isSavingLogs();

  /// Oldest first.
  Future<PlatformLogs> logs();

  Future<void> clearLogs();

  /// Drops a log whose lifetime ended at [until]. The service keeps the lines
  /// it wrote since, as its log never stops.
  Future<void> expireLogs(DateTime until);

  /// [PlatformDiagnostics.none] where nothing answered, so the snapshot says
  /// why its machine sections are empty.
  Future<PlatformDiagnostics> diagnostics();
}
