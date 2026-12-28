import 'package:pigeon/pigeon.dart';

/// The band a live session may move its entrance inside, in seconds.
class PortHoppingCall {
  PortHoppingCall({
    required this.from,
    required this.to,
    required this.minPeriodSeconds,
    required this.maxPeriodSeconds,
    required this.settleForSeconds,
  });

  int from;
  int to;
  int minPeriodSeconds;
  int maxPeriodSeconds;
  int settleForSeconds;
}

/// What a live session made of a config. [flowsDropped]: it raised its way out
/// anew. [waitsFor]: the desktop service's word for why it needs a reconnect.
class ReconfigureAnswer {
  ReconfigureAnswer({
    required this.applied,
    required this.flowsDropped,
    this.waitsFor,
  });

  bool applied;
  bool flowsDropped;
  String? waitsFor;
}

/// One network a neighbour reaches the phone on. [transport] is the desktop
/// service's word for it.
class NeighbourAddressCall {
  NeighbourAddressCall({required this.address, required this.transport});

  String address;
  String transport;
}

/// An invitation to the shared proxy port of the live session, kept in memory
/// only, [lifetimeMillis] is 0 for as long as the session is up.
class ProxyGuestCall {
  ProxyGuestCall({
    required this.id,
    required this.user,
    required this.password,
    required this.lifetimeMillis,
    required this.localNetwork,
  });

  String id;
  String user;
  String password;
  int lifetimeMillis;
  bool localNetwork;
}

/// What a live session sends when it is otherwise quiet: sizes in bytes,
/// periods in milliseconds.
class TrafficCoverCall {
  TrafficCoverCall({
    required this.mode,
    required this.minSize,
    required this.maxSize,
    required this.minPeriodMillis,
    required this.maxPeriodMillis,
    required this.quietForMillis,
    required this.targets,
  });

  String mode;
  int minSize;
  int maxSize;
  int minPeriodMillis;
  int maxPeriodMillis;
  int quietForMillis;
  List<String> targets;
}

/// The log of the tunnel side, apart by where it comes from: who wrote it, the
/// application's own file, and what the system buffer holds past it.
class PlatformLogsMessage {
  PlatformLogsMessage({
    required this.header,
    required this.own,
    required this.ownBytes,
    required this.system,
    required this.cutOlder,
  });

  String header;
  String own;

  /// The size of [own] in UTF-8.
  int ownBytes;
  String system;

  /// Lines of the file left out to keep [own] within the size limit.
  bool cutOlder;
}

/// The commands of `TunnelPlugin`. The status and the counters stay event
/// channels of maps: the desktop service sends the same keys, and one parser
/// reads both.
@HostApi()
abstract class TunnelHostApi {
  /// [config] is the JSON document both engines read.
  @async
  void start(String config);

  /// [switching]: a start follows, and the network stays held closed until
  /// it is up.
  void stop(bool switching);

  void pause(int untilMillis);

  void resumeNow();

  /// Null stops a session where it stands.
  void setPortHopping(PortHoppingCall? plan);

  /// Null covers nothing.
  void setTrafficCover(TrafficCoverCall? cover);

  void setDualPath(String mode);

  /// A second channel the system refused on every retry is asked once more.
  void retrySecondChannel();

  void forgetAutoBypass();

  /// One name off the live session's list, the rest stay.
  void forgetAutoBypassName(String name);

  /// Null when no session is there to answer, else the JSON of the engine,
  /// which with an [app] also says what the session does with its flows.
  @async
  String? explainRoute(String name, List<String> addresses, String? app);

  /// Whether a resolver at [address] answers through the tunnel, over UDP
  /// where [datagram] insists. Null when no session is up or its engine cannot
  /// ask.
  @async
  bool? probeResolver(String address, bool datagram);

  /// At which stage the resolver at [address] fails over [transport], `plain`,
  /// `tls` or `https`, asked through the tunnel, as the JSON of the
  /// engine's verdict. Null when no session is up or its engine cannot ask.
  @async
  String? checkResolver(String address, String transport);

  /// The phone's address on each network a neighbour could reach a shared
  /// proxy port through, as a sharing session names them, with or without one.
  List<NeighbourAddressCall> shareAddresses();

  /// True once the live session's port lets the guest in, false where it takes
  /// none or refused this one.
  @async
  bool admitProxyGuest(ProxyGuestCall guest);

  /// Ends an invitation with everything open on it.
  @async
  bool revokeProxyGuest(String id);

  /// What the session resolved last, newest first, kept in memory only. Null
  /// when no session is up or its engine sees no names.
  @async
  List<String>? recentNames();

  /// What the resolver at [tunnelResolver], asked through the tunnel, and the
  /// network's own, asked past it, say about [name]. The JSON of both sides,
  /// null when no session is up or its engine cannot ask.
  @async
  String? compareResolvers(String name, String tunnelResolver);

  /// What the running session made of [config]. One not applied changes
  /// nothing, and so does no session.
  @async
  ReconfigureAnswer reconfigure(String config);

  /// Blocked apps to the Unix milliseconds of the pause the service gave
  /// them, which the client has taken into its settings.
  void forgetAppsLetThrough(Map<String, int> taken);

  /// A JSON array of answers in the order of [documents], shaped as the desktop
  /// service's `xray.probe`, with at most [atOnce] cores together. [aroundTunnel]
  /// needs a live XRay session. [freezeHost] is asked past the freeze threshold.
  @async
  String probeXray(
    List<String> documents,
    int timeoutMillis,
    int atOnce,
    bool aroundTunnel,
    String? freezeHost,
    int batch,
  );

  /// How far a connection to a server gets, as the JSON of the desktop service's
  /// `server.reach`: each of [doors], a host and port, and the greeting of the
  /// entrance of [document]. [aroundTunnel] needs a live XRay session.
  @async
  String reachServer(
    List<String> doors,
    String? document,
    int timeoutMillis,
    bool aroundTunnel,
  );

  /// Ends the [probeXray] call numbered [batch], which then fails. One over or
  /// unknown is left alone. Asynchronous so it runs after that call has begun.
  @async
  void cancelXrayProbe(int batch);

  /// A hand on the tunnel: no network rule moves it until the device is on
  /// another network.
  void holdNetworkRules();

  /// Drops what the system keeps to raise a tunnel without the app: the last
  /// config, the server the tile names and the provisioned IKEv2 profile.
  @async
  void forgetSession();

  /// Drops the last config when it raises one of [serverIds] or returns to
  /// one, with the pause and the return owed to it. A session up keeps it.
  @async
  void forgetServers(List<String> serverIds);

  /// The streamer mode for what shows the server without the app: the
  /// notification, the tile, the widget and the config they raise from.
  @async
  void hideServerName(bool hidden);

  /// The servers of networks changed under a live session, as the JSON array
  /// the config carries them in. True once the service holding the session
  /// took them, false where none did, or none answered in time.
  @async
  bool setNetworkServers(String entries);

  /// The circle «Change server» in the notification steps through, changed
  /// under a live session, as the JSON array the config carries it in. True
  /// once the service holding the session took it.
  @async
  bool setServerCircle(String entries);

  /// The server's addresses from encrypted resolvers, [resolvers] first, then
  /// the engines' own. An error when none of them answered.
  @async
  List<String> resolveServer(String host, List<String> resolvers);

  /// Null for a document the core builds, else the JSON of the rejection.
  @async
  String? validateXray(String document);

  void requestStatus();

  /// [untilMillis] is the epoch past which nothing is written, 0 for no end.
  /// [limitBytes] bounds the log file, both its parts together, 0 for the
  /// default.
  void setSaveLogs(bool enabled, int untilMillis, int limitBytes);

  bool isSavingLogs();

  @async
  PlatformLogsMessage getLogs();

  @async
  void clearLogs();

  @async
  String diagnostics();

  /// `Build.VERSION.RELEASE`: Dart sees only the build id.
  String systemRelease();

  /// Whether a notification can be promoted to the status bar, API 36.1.
  bool liveUpdatesSupported();
}
