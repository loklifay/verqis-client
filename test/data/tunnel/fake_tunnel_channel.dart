import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/diagnostics/platform_diagnostics.dart';
import 'package:verqis_client/data/tunnel/platform_logs.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/xray_probe_answers.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel.dart';
import 'package:verqis_client/data/tunnel/xray_rejection.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/dual_path_mode.dart';
import 'package:verqis_client/domain/connection/failure_layers.dart';
import 'package:verqis_client/domain/connection/live_answer.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/server/port_range.dart';
import 'package:verqis_client/domain/server/traffic_cover.dart';
import 'package:verqis_client/domain/settings/port_holder.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/domain/traffic/dns_transport.dart';
import 'package:verqis_client/domain/traffic/resolver_check.dart';
import 'package:verqis_client/domain/traffic/resolver_comparison.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';

/// In-memory tunnel: the test decides what the platform reports and when.
final class FakeTunnelChannel implements TunnelChannel {
  final StreamController<TunnelStatus> _status =
      StreamController<TunnelStatus>.broadcast();
  final StreamController<TunnelStatistics> _statistics =
      StreamController<TunnelStatistics>.broadcast();

  final List<Map<String, Object?>> startedWith = <Map<String, Object?>>[];
  int stopCalls = 0;

  /// How many of [stopCalls] asked to leave the network open.
  int openingStops = 0;

  /// How many of [stopCalls] said a start into another server follows.
  int switchingStops = 0;
  int interimStops = 0;
  int statusRequests = 0;
  AppFailure? startFailure;
  AppFailure? stopFailure;

  /// Each pause asked for, and whether it left the network open.
  final List<({DateTime until, bool openNetwork})> paused =
      <({DateTime until, bool openNetwork})>[];
  int pauseResumes = 0;
  AppFailure? pauseFailure;

  /// Bands a live session was told to hop in, newest last, null stops hopping.
  final List<PortHoppingPlan?> hopPlans = <PortHoppingPlan?>[];

  /// What a start waits on after it is recorded.
  Future<void>? startHeld;

  @override
  Future<void> start(Map<String, Object?> config) async {
    startedWith.add(config);
    await startHeld;
    final failure = startFailure;
    if (failure != null) throw failure;
  }

  @override
  Future<void> stop({
    bool openNetwork = false,
    bool switching = false,
    bool interim = false,
  }) async {
    stopCalls++;
    if (interim) interimStops++;
    if (openNetwork) openingStops++;
    if (switching) switchingStops++;
    final failure = stopFailure;
    if (failure != null) throw failure;
  }

  @override
  Future<void> pause(DateTime until, {required bool openNetwork}) async {
    final failure = pauseFailure;
    if (failure != null) throw failure;
    paused.add((until: until, openNetwork: openNetwork));
  }

  @override
  Future<void> resumeNow() async => pauseResumes++;

  @override
  Future<void> setPortHopping(PortHoppingPlan? plan) async =>
      hopPlans.add(plan);

  /// Every cover profile a live session got, newest last, beside its targets.
  final List<(TrafficCover?, List<String>)> covers =
      <(TrafficCover?, List<String>)>[];

  @override
  Future<void> setTrafficCover(
    TrafficCover? cover,
    List<String> targets,
  ) async => covers.add((cover, targets));

  /// How many times a live session was told to forget the names it learned.
  int autoBypassClears = 0;

  @override
  Future<void> forgetAutoBypass() async => autoBypassClears++;

  /// The names a live session was told to forget one at a time.
  final List<String> autoBypassForgotten = [];

  @override
  Future<void> forgetAutoBypassName(String name) async =>
      autoBypassForgotten.add(name);

  /// How many times a refused second channel was asked again.
  int secondChannelRetries = 0;

  @override
  Future<void> retrySecondChannel() async => secondChannelRetries++;

  /// What the engine answers about a route, and every question it was asked.
  RouteExplanation? routeAnswer;
  final List<({String name, List<String> addresses, String? app})>
  routeQuestions = <({String name, List<String> addresses, String? app})>[];

  @override
  Future<RouteExplanation?> explainRoute(
    String name,
    List<String> addresses, {
    String? app,
  }) async {
    routeQuestions.add((name: name, addresses: addresses, app: app));
    return routeAnswer;
  }

  /// Whether a live session takes a new config, and every config it was given.
  bool reconfigureAnswer = false;

  /// How a taken config was taken, and why a refused one waits.
  bool reconfigureDropsFlows = false;
  LiveWait? reconfigureWaitsFor;

  /// Holds the answer until the test completes it.
  Completer<bool>? reconfigureHeld;
  final List<Map<String, Object?>> reconfiguredWith = [];

  @override
  Future<LiveAnswer> reconfigure(Map<String, Object?> config) async {
    reconfiguredWith.add(config);
    final held = reconfigureHeld;
    final applied = held == null ? reconfigureAnswer : await held.future;
    return LiveAnswer(
      applied: applied,
      flowsDropped: applied && reconfigureDropsFlows,
      waitsFor: applied ? null : reconfigureWaitsFor,
    );
  }

  final List<Map<String, DateTime>> forgottenLetThrough = [];

  @override
  Future<void> forgetAppsLetThrough(Map<String, DateTime> taken) async {
    forgottenLetThrough.add(taken);
  }

  /// What a resolver probe answers, and every address it was asked about.
  bool? resolverAnswer;
  final List<String> resolverQuestions = [];

  /// What a resolver probe waits on after it is recorded.
  Future<void>? resolverHeld;

  /// The same for a probe that insists on UDP.
  bool? datagramAnswer;
  final List<String> datagramQuestions = [];

  /// What [shareAddresses] answers.
  List<ProxyAddress> shareAddressesAnswer = const [];

  @override
  Future<List<ProxyAddress>> shareAddresses() async => shareAddressesAnswer;

  /// What [admitProxyGuest] let in and [revokeProxyGuest] has not ended.
  final List<ProxyInvitation> invitations = [];

  /// A port that lets nobody in.
  bool refusesGuests = false;

  @override
  Future<bool> admitProxyGuest(ProxyInvitation invitation) async {
    if (refusesGuests) return false;
    invitations.add(invitation);
    return true;
  }

  @override
  Future<bool> revokeProxyGuest(String id) async {
    final held = invitations.length;
    invitations.removeWhere((invitation) => invitation.id == id);
    return invitations.length < held;
  }

  /// What [portHolder] answers, by port.
  Map<int, PortHolder> portHolders = const {};

  @override
  Future<PortHolder?> portHolder(int port) async => portHolders[port];

  /// What [recentNames] answers.
  List<String>? recentNamesAnswer;

  @override
  Future<List<String>?> recentNames() async => recentNamesAnswer;

  Map<String, AppFailure> resolverFailures = const {};

  @override
  Future<bool?> probeResolver(String address, {bool datagram = false}) async {
    if (datagram) {
      datagramQuestions.add(address);
      return datagramAnswer;
    }
    resolverQuestions.add(address);
    await resolverHeld;
    if (resolverFailures[address] case final failure?) throw failure;
    return resolverAnswer;
  }

  /// What a resolver check answers by address, null for one the engine cannot
  /// ask, and everything it was asked.
  Map<String, ResolverCheck> resolverChecks = const {};
  final List<(String, DnsTransport)> checkQuestions = [];

  /// Keeps every answer of [checkResolver] back until it completes.
  Future<void>? checkHeld;

  @override
  Future<ResolverCheck?> checkResolver(
    String address,
    DnsTransport transport, {
    Future<void>? until,
  }) async {
    checkQuestions.add((address, transport));
    await checkHeld;
    return resolverChecks[address];
  }

  /// What a resolver comparison answers, and every name and tunnel resolver
  /// it was asked about.
  ResolverComparison? comparisonAnswer;
  final List<(String, String)> comparisonQuestions = [];

  @override
  Future<ResolverComparison?> compareResolvers(
    String name,
    String tunnelResolver,
  ) async {
    comparisonQuestions.add((name, tunnelResolver));
    return comparisonAnswer;
  }

  /// What an XRay probe answers for every document or throws, and every
  /// document it was asked about.
  ProbeResult xrayAnswer = const ProbeSilence();

  /// Answers a document of its own instead of [xrayAnswer] where it says so.
  ProbeResult? Function(String document)? xrayAnswerOf;
  AppFailure? xrayFailure;
  final List<String> xrayProbes = <String>[];

  /// One per call.
  final List<Duration> xrayTimeouts = <Duration>[];

  /// One per call: whether it asked past a live session.
  final List<bool> xrayAroundTunnel = <bool>[];

  int networkRulesHeld = 0;

  @override
  Future<void> holdNetworkRules() async => networkRulesHeld++;

  int sessionsForgotten = 0;
  AppFailure? forgetFailure;

  @override
  Future<void> forgetSession() async {
    sessionsForgotten++;
    if (forgetFailure case final failure?) throw failure;
  }

  final List<Set<String>> serversForgotten = [];

  @override
  Future<void> forgetServers(Set<String> serverIds) async {
    serversForgotten.add(serverIds);
    if (forgetFailure case final failure?) throw failure;
  }

  final List<bool> serverNameHides = [];

  /// While pending, a [hideServerName] is taken and not yet answered.
  Completer<void>? serverNameHeld;

  @override
  Future<void> hideServerName({required bool hidden}) async {
    serverNameHides.add(hidden);
    await serverNameHeld?.future;
  }

  final List<List<Object?>> networkServersSent = <List<Object?>>[];

  /// While pending, every [setNetworkServers] is taken and not yet answered.
  Completer<void>? networkServersHeld;

  /// What the session answers a [setNetworkServers] made now with: false
  /// where none up took them.
  bool networkServersTaken = true;

  @override
  Future<bool> setNetworkServers(List<Object?> entries) async {
    networkServersSent.add(entries);
    final taken = networkServersTaken;
    await networkServersHeld?.future;
    return taken;
  }

  final List<List<Object?>> serverCircleSent = [];

  /// What the session answers a [setServerCircle] made now with.
  bool serverCircleTaken = true;

  /// Holds the answer to a [setServerCircle] back until completed.
  Completer<void>? serverCircleHeld;

  @override
  Future<bool> setServerCircle(List<Object?> entries) async {
    serverCircleSent.add(entries);
    final taken = serverCircleTaken;
    await serverCircleHeld?.future;
    return taken;
  }

  /// Null leaves the name to the network, as a platform that cannot ask.
  List<InternetAddress>? serverAddresses;

  @override
  Future<List<InternetAddress>> resolveServer(
    String host,
    List<String> resolvers,
  ) async =>
      serverAddresses ??
      (throw const TunnelFailure(TunnelFailureReason.channelMissing));

  @override
  Future<List<ProbeResult>> probeXray(
    List<String> documents, {
    required Duration timeout,
    bool aroundTunnel = false,
    Future<void>? until,
  }) async {
    xrayProbes.addAll(documents);
    xrayTimeouts.add(timeout);
    xrayAroundTunnel.add(aroundTunnel);
    if (xrayFailure case final failure?) throw failure;
    return [
      for (final document in documents)
        xrayAnswerOf?.call(document) ?? xrayAnswer,
    ];
  }

  /// What the server is like from the device, silent on every door unless told.
  /// [reachFailure] is a platform that cannot look.
  Map<String, ServerDoor> doors = const {};
  ServerGreeting? greeting;
  AppFailure? reachFailure;
  final List<bool> reachAroundTunnel = <bool>[];

  @override
  Future<ServerReach> reachServer({
    List<String> doors = const <String>[],
    String? document,
    required Duration timeout,
    bool aroundTunnel = false,
  }) async {
    reachAroundTunnel.add(aroundTunnel);
    if (reachFailure case final failure?) throw failure;
    return ServerReach(
      doors: [for (final door in doors) this.doors[door] ?? ServerDoor.silent],
      greeting: document == null ? null : greeting,
    );
  }

  /// What every freeze check answers, and the hosts it was asked for.
  FreezeVerdict freezeVerdict = FreezeVerdict.held;
  final List<String> freezeHosts = <String>[];
  final List<String> freezeDocuments = <String>[];

  /// Answers a document of its own instead of [freezeVerdict] where it says so.
  FreezeVerdict? Function(String document)? freezeVerdictOf;

  /// While set, every freeze check waits for its own answer here.
  bool holdFreezeChecks = false;
  final List<Completer<FreezeVerdict>> heldFreezeChecks =
      <Completer<FreezeVerdict>>[];

  @override
  Future<List<FreezeVerdict>> checkXrayFreeze(
    List<String> documents, {
    required String host,
    required Duration timeout,
    bool aroundTunnel = false,
  }) async {
    freezeHosts.add(host);
    freezeDocuments.addAll(documents);
    if (xrayFailure case final failure?) throw failure;
    var verdict = freezeVerdict;
    if (holdFreezeChecks) {
      final held = Completer<FreezeVerdict>();
      heldFreezeChecks.add(held);
      verdict = await held.future;
    }
    return [
      for (final document in documents)
        freezeVerdictOf?.call(document) ?? verdict,
    ];
  }

  /// What the core says about a document, and every document it was asked about.
  XrayRejection? xrayRejection;
  AppFailure? validationFailure;
  final List<String> validatedDocuments = <String>[];

  @override
  Future<XrayRejection?> validateXray(String document) async {
    validatedDocuments.add(document);
    if (validationFailure case final failure?) throw failure;
    return xrayRejection;
  }

  /// Every mode a live session was told to hold its links by, newest last.
  final List<DualPathMode> dualPaths = <DualPathMode>[];

  @override
  Future<void> setDualPath(DualPathMode mode) async => dualPaths.add(mode);

  @override
  Future<void> requestStatus() async {
    statusRequests++;
    if (statusFailure case final failure?) throw failure;
  }

  AppFailure? statusFailure;

  @override
  Stream<TunnelStatus> get status => _status.stream;

  @override
  Stream<TunnelStatistics> get statistics => _statistics.stream;

  /// Whether anything is asking for samples, as the Android service reads it.
  bool get hasStatisticsListener => _statistics.hasListener;

  void emitStatus(
    ConnectionStatus status, {
    Duration connectedFor = Duration.zero,
    ConnectingStage stage = ConnectingStage.initial,
    DnsGuard dnsGuard = DnsGuard.off,
    NameRoutingState nameRouting = NameRoutingState.off,
    ResolverState resolver = ResolverState.off,
    bool settling = false,
    KillSwitchState killSwitch = KillSwitchState.off,
    KillSwitchShortfall killSwitchShortfall = KillSwitchShortfall.none,
    int killSwitchPrograms = 0,
    NetworkReachability network = NetworkReachability.unknown,
    Duration? pauseLeft,
    bool killSwitchLifted = false,
    Duration? killSwitchTrialLeft,
    Duration? retryLeft,
    Duration? retryWait,
    bool networkHeld = false,
    bool? systemAlwaysOn,
    bool? systemLockdown,
    bool downInTrustedNetwork = false,
    bool stopAsked = false,
    int stops = 0,
    bool unanswered = false,
    bool starved = false,
    bool localNetworksBehind = false,
    bool appsBehind = false,
    ObservedNetwork? currentNetwork,
    List<ForeignTunnel> foreignTunnels = const <ForeignTunnel>[],
    RunningSession? session,
    String? configDigest,
    ProxySession proxy = ProxySession.none,
    Map<String, DateTime> appsLetThrough = const <String, DateTime>{},
  }) => _status.add(
    TunnelStatus(
      status: status,
      connectedFor: connectedFor,
      stage: stage,
      dnsGuard: dnsGuard,
      nameRouting: nameRouting,
      resolver: resolver,
      settling: settling,
      killSwitch: killSwitch,
      killSwitchShortfall: killSwitchShortfall,
      killSwitchPrograms: killSwitchPrograms,
      network: network,
      pauseLeft: pauseLeft,
      killSwitchLifted: killSwitchLifted,
      killSwitchTrialLeft: killSwitchTrialLeft,
      retryLeft: retryLeft,
      retryWait: retryWait,
      networkHeld: networkHeld,
      systemAlwaysOn: systemAlwaysOn,
      systemLockdown: systemLockdown,
      downInTrustedNetwork: downInTrustedNetwork,
      stopAsked: stopAsked,
      stops: stops,
      unanswered: unanswered,
      starved: starved,
      localNetworksBehind: localNetworksBehind,
      appsBehind: appsBehind,
      currentNetwork: currentNetwork,
      foreignTunnels: foreignTunnels,
      session: session,
      configDigest: configDigest,
      proxy: proxy,
      appsLetThrough: appsLetThrough,
    ),
  );

  void emitFailure(AppFailure failure) => _status.addError(failure);

  void emitStatistics({
    required int receivedBytes,
    required int sentBytes,
    int bypassReceivedBytes = 0,
    int bypassSentBytes = 0,
    int selectorReceivedBytes = 0,
    int selectorSentBytes = 0,
    DateTime? lastHandshake,
    NameSource nameSource = NameSource.unknown,
    int slowFlows = 0,
    int unnamedFlows = 0,
    int crowdedFlows = 0,
    int unsolicitedFlows = 0,
    PastTunnelFailures pastTunnelFailures = PastTunnelFailures.none,
    int hopPort = 0,
    int hops = 0,
    int hopReverts = 0,
    int channels = 0,
    bool secondChannelMetered = false,
    int primaryChannelSentBytes = 0,
    int secondChannelSentBytes = 0,
    int secondChannelFailures = 0,
    DateTime? secondChannelLastReceived,
    int channelRebuilds = 0,
    int brokenChannels = 0,
    SecondChannelState secondChannel = SecondChannelState.off,
    Duration secondChannelHeld = Duration.zero,
    int interfaceMtu = 0,
    int interfaceMtuIpv4 = 0,
    int interfaceMtuIpv6 = 0,
    int soleInterfaceMtu = 0,
    PostQuantumState postQuantum = PostQuantumState.off,
    int resolverQueries = 0,
    int resolverFailed = 0,
    int resolverSpare = 0,
    int dpiTreated = 0,
    int dpiShort = 0,
    String dpiLastShort = '',
    List<DpiStage> dpiStages = const [],
    StrictSplitState strictSplit = StrictSplitState.off,
    Duration? sampledAt,
  }) => _statistics.add(
    TunnelStatistics(
      receivedBytes: receivedBytes,
      sentBytes: sentBytes,
      sampledAt: sampledAt,
      bypassReceivedBytes: bypassReceivedBytes,
      bypassSentBytes: bypassSentBytes,
      selectorReceivedBytes: selectorReceivedBytes,
      selectorSentBytes: selectorSentBytes,
      lastHandshake: lastHandshake,
      nameSource: nameSource,
      slowFlows: slowFlows,
      unnamedFlows: unnamedFlows,
      crowdedFlows: crowdedFlows,
      unsolicitedFlows: unsolicitedFlows,
      pastTunnelFailures: pastTunnelFailures,
      hopPort: hopPort,
      hops: hops,
      hopReverts: hopReverts,
      channels: channels,
      secondChannelMetered: secondChannelMetered,
      primaryChannelSentBytes: primaryChannelSentBytes,
      secondChannelSentBytes: secondChannelSentBytes,
      secondChannelFailures: secondChannelFailures,
      secondChannelLastReceived: secondChannelLastReceived,
      channelRebuilds: channelRebuilds,
      brokenChannels: brokenChannels,
      secondChannel: secondChannel,
      secondChannelHeld: secondChannelHeld,
      interfaceMtu: interfaceMtu,
      interfaceMtuIpv4: interfaceMtuIpv4,
      interfaceMtuIpv6: interfaceMtuIpv6,
      soleInterfaceMtu: soleInterfaceMtu,
      postQuantum: postQuantum,
      resolverQueries: resolverQueries,
      resolverFailed: resolverFailed,
      resolverSpare: resolverSpare,
      dpiTreated: dpiTreated,
      dpiShort: dpiShort,
      dpiLastShort: dpiLastShort,
      dpiStages: dpiStages,
      strictSplit: strictSplit,
    ),
  );

  Future<void> dispose() async {
    await _status.close();
    await _statistics.close();
  }

  /// What the platform would answer about its own log.
  String logText = '';
  int logReads = 0;

  /// What its system buffer would hold past that log.
  String systemLogText = '';
  bool savingLogs = false;
  int logsCleared = 0;

  /// Thrown by the next clear, after the log has been emptied.
  AppFailure? clearFailure;

  /// Holds the next answer about the log until the test completes it.
  Completer<void>? logsHeld;

  /// Thrown by every read of the log while set.
  AppFailure? logsFailure;

  /// The deadline the last switch carried.
  DateTime? savingLogsUntil;
  int? savingLogsLimit;

  @override
  bool boundsLogSize = false;

  @override
  Future<void> setSaveLogs({
    required bool enabled,
    required DateTime? until,
    required int sizeLimit,
  }) async {
    savingLogs = enabled;
    savingLogsUntil = until;
    savingLogsLimit = sizeLimit;
  }

  @override
  Future<bool> isSavingLogs() async => savingLogs;

  @override
  Future<PlatformLogs> logs() async {
    logReads++;
    final own = logText;
    final system = systemLogText;
    if (logsHeld case final held?) {
      logsHeld = null;
      await held.future;
    }
    if (logsFailure case final failure?) throw failure;
    return PlatformLogs(
      own: own,
      ownBytes: boundsLogSize ? utf8.encode(own).length : null,
      system: system,
    );
  }

  @override
  Future<void> clearLogs() async {
    logsCleared++;
    logText = '';
    systemLogText = '';
    if (clearFailure case final failure?) throw failure;
  }

  final List<DateTime> logsExpired = <DateTime>[];

  @override
  Future<void> expireLogs(DateTime until) async {
    logsExpired.add(until);
    if (clearFailure case final failure?) throw failure;
  }

  /// The platform half of a snapshot, none by default like the test machine.
  PlatformDiagnostics platformDiagnostics = PlatformDiagnostics.none;

  /// Thrown by [diagnostics] instead of an answer, when set.
  Object? diagnosticsError;

  @override
  Future<PlatformDiagnostics> diagnostics() async {
    if (diagnosticsError case final Object error) throw error;
    return platformDiagnostics;
  }
}
