import 'dart:math';

import 'package:meta/meta.dart';

import '../protocol/vpn_protocol.dart';
import '../traffic/dns_transport.dart';
import '../server/traffic_cover.dart';
import 'ipv6_mode.dart';
import 'session_terms.dart';

enum ConnectionStatus {
  disconnected,
  connecting,
  connected,
  disconnecting,
  failed;

  bool get isBusy =>
      this == ConnectionStatus.connecting ||
      this == ConnectionStatus.disconnecting;

  /// A failed attempt leaves nothing standing, so it counts as down.
  bool get isDown =>
      this == ConnectionStatus.disconnected || this == ConnectionStatus.failed;
}

/// What a [ConnectionStatus.connecting] is doing, [initial] beside any other
/// status.
enum ConnectingStage {
  initial,

  /// Re-establishing itself after a network change.
  reconnecting,

  /// Held by the service until the machine has a network. Windows only.
  waitingForNetwork,
}

/// Whether names stay inside a split tunnel. A tunnel owning its routes comes
/// up without the service's kill switch and DNS restriction, so its own filters
/// decide whether names reach the provider.
enum DnsGuard { off, active, failed }

/// Whether the local network is refused what it opens toward the machine.
/// Off while not asked for or no adapter is up. Desktop only.
enum InvisibilityState { off, active, failed }

/// Separate from [DnsGuard]: the adapter can fail to appear long after the
/// filters are in, and a rule that silently does nothing looks like one that works.
enum NameRoutingState {
  off,
  active,

  /// Acting, with some answers handed out before their route went in.
  degraded,
  failed,

  /// Failed by a route set that went in only partly, which the service lays
  /// again by itself.
  retrying,
}

/// winws2 beside a Windows session, [off] while the session asks for no
/// bypass.
enum DpiEngineState {
  off,
  starting,
  running,
  failed,

  /// An antivirus holds the component back.
  blocked,

  /// The session asks for it and nothing is installed.
  absent,
  unsupported,
}

/// A default of «past the tunnel» with no rule the other way leaves the tunnel
/// carrying nothing, which looks exactly like a broken VPN.
enum UnusedTunnel {
  no,

  carriesNothing,

  /// This engine cannot express it, so everything goes through the tunnel.
  choiceIgnored,
}

/// Answerable from neither [NameRoutingState] nor [DnsGuard]: a resolver rule
/// alone starts a resolver.
enum ResolverState {
  off,

  active,

  /// The network offered no resolver, so names meant past the tunnel are asked
  /// inside it. Not [failed]: the session works and it is the network's doing.
  noLocalResolver,

  failed,
}

/// What a name rule costs: a name known in advance costs a lookup, a name read
/// out of the connection costs terminating it here first.
enum NameSource {
  unknown,

  resolver,

  /// The device's encrypted resolver points elsewhere, so every connection is read.
  ignored,

  observed,

  sniffed,
}

/// What is actually blocking, as only the service can tell. It differs from the
/// chosen mode when WFP refuses the filters or the adapter never appears.
enum KillSwitchState {
  off,

  blocking,

  tunnel,

  waiting,

  /// The mode is on and the machine is open.
  failed,

  /// Only the strict mode's filters outlive the service. Needs action.
  orphaned,

  /// The saved mode was unreadable and what stood was left, the next mode sent
  /// decides it.
  kept,

  /// The filters stand and BFE switched them off: the mode is on and the
  /// machine is open.
  switchedOff;

  /// Filters of the service itself keep traffic outside a tunnel in.
  bool get closesNetwork =>
      this == blocking || this == orphaned || this == kept;
}

/// What a blocking set does not keep of its mode.
enum KillSwitchShortfall {
  none,

  /// Nothing blocks early in boot, before the filtering engine. Retried.
  bootTime,

  /// The set goes with the service until Windows restarts.
  service,

  /// The last change did not go in and the set before it blocks. Retried.
  outdated,

  /// The chosen programs are held, what they start is not. Retried.
  children,

  /// The same with no split tunneling driver to hold them. Not retried.
  driver,
}

/// Tells a failed attempt from a device with no internet, which would otherwise
/// spend the whole fallback chain and blame the provider.
enum NetworkReachability {
  /// Treated as «go ahead»: refusing to connect unconfirmed would be worse.
  unknown,

  validated,

  unvalidated,

  /// A captive portal: no server and no waiting will change it.
  portal;

  bool get isOffline => this == unvalidated || this == portal;
}

/// Another VPN on the machine whose routes outrank the session's: the longest
/// prefix wins, and its routes are longer than the default route a tunnel lays.
@immutable
final class ForeignTunnel {
  const ForeignTunnel({required this.name, this.description});

  final String name;

  final String? description;

  String get label => description ?? name;

  @override
  bool operator ==(Object other) =>
      other is ForeignTunnel &&
      other.name == name &&
      other.description == description;

  @override
  int get hashCode => Object.hash(name, description);
}

/// The resolver a session's engine runs, as its config words name it.
typedef ReportedResolver = ({
  String? address,
  DnsTransport? transport,
  bool systemDns,
});

/// What the running config says it is. Without [serverId] it was raised past
/// every window: over RPC by hand, or by a client of another make.
@immutable
final class RunningSession {
  const RunningSession({
    this.serverId,
    this.container,
    this.variant,
    this.name,
    this.protocol,
    this.nameIsAddress = false,
    this.ipv6,
    this.resolver,
    this.baseServerId,
    this.baseContainer,
    this.movedByNetwork = false,
    this.terms,
  });

  final String? serverId;
  final String? container;

  /// The stored form of the way in, null for the chosen one and where the
  /// platform names none.
  final String? variant;
  final String? name;
  final VpnProtocol? protocol;

  /// Judged by the service, which sees the server's address in the config.
  final bool nameIsAddress;

  /// What the engine holds after any live change, null where it says nothing.
  final Ipv6Mode? ipv6;
  final ReportedResolver? resolver;

  /// The server a network's rule moved the session from, null while it stands
  /// there.
  final String? baseServerId;

  /// The container of [baseServerId], which may be the session's own server
  /// entered another way.
  final String? baseContainer;

  /// A network's rule raised the session, so its container is the chosen one,
  /// unlike a way in a fallback took.
  final bool movedByNetwork;

  /// Null where the config or the platform names none.
  final SessionTerms? terms;

  /// By server alone: a fallback raises another container of the same server.
  bool belongsTo(String? serverId) =>
      this.serverId != null && this.serverId == serverId;

  @override
  bool operator ==(Object other) =>
      other is RunningSession &&
      other.serverId == serverId &&
      other.container == container &&
      other.variant == variant &&
      other.name == name &&
      other.protocol == protocol &&
      other.nameIsAddress == nameIsAddress &&
      other.ipv6 == ipv6 &&
      other.resolver == resolver &&
      other.baseServerId == baseServerId &&
      other.baseContainer == baseContainer &&
      other.movedByNetwork == movedByNetwork &&
      other.terms == terms;

  @override
  int get hashCode => Object.hash(
    serverId,
    container,
    variant,
    name,
    protocol,
    nameIsAddress,
    ipv6,
    resolver,
    baseServerId,
    baseContainer,
    movedByNetwork,
    terms,
  );
}

/// Why the second channel does or does not carry an Android session.
/// The server answers on one link at a time, so [sending] alone is no fault.
enum SecondChannelTraffic { attached, sending, answered }

const Duration _secondChannelAnsweredWithin = Duration(minutes: 1);

enum SecondChannelState {
  off,
  waiting,
  using,

  /// The system holds the link back: data saver or a background restriction.
  blocked,

  /// The link's packets are smaller than the interface the session was built
  /// with.
  tooSmall,

  /// The session came up with no place for a second link.
  noRoom,

  /// The system refused the link on every retry. A new link tries again.
  refused,

  /// The metered budget of the session is spent: the link waits for the
  /// main network to fail.
  budget,

  /// The link's network has no route to the server over IPv4.
  noPathIpv4,

  /// The link's network has no route to the server over IPv6.
  noPathIpv6;

  static SecondChannelState fromWire(Object? wire) => switch (wire) {
    'waiting' || 'offered' => waiting,
    'using' => using,
    'blocked' => blocked,
    'tooSmall' => tooSmall,
    'noRoom' => noRoom,
    'refused' => refused,
    'budget' => budget,
    'noPathIpv4' => noPathIpv4,
    'noPathIpv6' => noPathIpv6,
    _ => off,
  };
}

/// What the engine did with a strict split asked for, which the saved choice
/// does not say. Android only.
enum StrictSplitState {
  off,
  active,

  /// The system cannot name a connection's application below Android 10.
  unsupported,

  /// In force, but the system has named no connection's application this
  /// session, so every listed app is refused.
  blind;

  static StrictSplitState fromWire(Object? wire) => switch (wire) {
    'active' => active,
    'unsupported' => unsupported,
    'blind' => blind,
    _ => off,
  };
}

/// What the session does with the apps blocked outright, which the saved
/// list does not say.
enum AppBlockState {
  off,
  active,

  /// Android below 10 cannot name a connection's application, nor can a desktop
  /// kernel without cgroup2 mark a program's sockets.
  unsupported,

  /// Asked for and not installed: nothing is blocked.
  failed;

  static AppBlockState fromWire(Object? wire) => switch (wire) {
    'active' => active,
    'unsupported' => unsupported,
    'failed' => failed,
    _ => off,
  };
}

/// An active block that left out the programs it could not name: [named] of
/// [asked] are off the network. Desktop only.
typedef AppBlockShortfall = ({int named, int asked});

enum PostQuantumState {
  /// Another protocol, an imported config, or a server without the peer.
  off,
  negotiating,

  /// An ephemeral key with a preshared key derived from ML-KEM.
  active,

  /// Asked, failed, and runs on the installation keys.
  fallback,

  /// XRay: the newest REALITY handshake agreed on X25519MLKEM768.
  keyShareHybrid,

  /// XRay: the newest REALITY handshake agreed on a classical group.
  keyShareClassical;

  static PostQuantumState fromCode(int code) => switch (code) {
    1 => PostQuantumState.negotiating,
    2 => PostQuantumState.active,
    3 => PostQuantumState.fallback,
    4 => PostQuantumState.keyShareHybrid,
    5 => PostQuantumState.keyShareClassical,
    _ => PostQuantumState.off,
  };
}

/// How the flows past the tunnel that came to nothing failed, each counted once:
/// the shape of what blocks on this network, never a name.
@immutable
final class PastTunnelFailures {
  const PastTunnelFailures({
    this.unopened = 0,
    this.reset = 0,
    this.silent = 0,
    this.frozen = 0,
    this.injected = 0,
  });

  static const PastTunnelFailures none = PastTunnelFailures();

  /// The connection never opened: an address, not a handshake.
  final int unopened;

  /// Closed before a byte came back.
  final int reset;

  final int silent;
  final int frozen;
  final int injected;

  bool get isEmpty => this == none;

  @override
  bool operator ==(Object other) =>
      other is PastTunnelFailures &&
      other.unopened == unopened &&
      other.reset == reset &&
      other.silent == silent &&
      other.frozen == frozen &&
      other.injected == injected;

  @override
  int get hashCode => Object.hash(unopened, reset, silent, frozen, injected);
}

/// What became of the flows one engine sent past the tunnel, on one [path]
/// (`4t`, `6t`, `4u`, `6u`) under one set. [mark] is the client's mark of a
/// climb rung, or `policy`, `rule` or `content`. Counts only.
@immutable
final class DpiStage {
  const DpiStage({
    required this.engine,
    required this.path,
    required this.mark,
    this.decided = 0,
    this.unopened = 0,
    this.treated = 0,
    this.short = const {},
    this.answered = 0,
    this.silent = 0,
    this.reset = 0,
    this.frozen = 0,
    this.injected = 0,
  });

  final String engine;
  final String path;
  final String mark;

  final int decided;
  final int unopened;

  /// Handshakes written under the set, and of them those that got less of it
  /// than asked, by why.
  final int treated;
  final Map<String, int> short;

  final int answered;
  final int silent;
  final int reset;
  final int frozen;
  final int injected;

  int get shortTotal => short.values.fold(0, (sum, count) => sum + count);

  bool get isEmpty =>
      decided +
          unopened +
          treated +
          shortTotal +
          answered +
          silent +
          reset +
          frozen +
          injected ==
      0;

  @override
  bool operator ==(Object other) =>
      other is DpiStage &&
      other.engine == engine &&
      other.path == path &&
      other.mark == mark &&
      other.decided == decided &&
      other.unopened == unopened &&
      other.treated == treated &&
      other.short.length == short.length &&
      short.entries.every((entry) => other.short[entry.key] == entry.value) &&
      other.answered == answered &&
      other.silent == silent &&
      other.reset == reset &&
      other.frozen == frozen &&
      other.injected == injected;

  @override
  int get hashCode => Object.hash(
    engine,
    path,
    mark,
    decided,
    unopened,
    treated,
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in short.entries)
        Object.hash(key, value),
    ]),
    answered,
    silent,
    reset,
    frozen,
    injected,
  );
}

/// [receivedBytes]/[sentBytes] are exchanged with the server, the bypass pair
/// left past the tunnel, and nothing adds them. The bypass pair is zero where
/// nothing classifies flows.
@immutable
final class TunnelStatistics {
  const TunnelStatistics({
    this.receivedBytes = 0,
    this.sentBytes = 0,
    this.bypassReceivedBytes = 0,
    this.bypassSentBytes = 0,
    this.selectorReceivedBytes = 0,
    this.selectorSentBytes = 0,
    this.receivedBytesPerSecond = 0,
    this.sentBytesPerSecond = 0,
    this.lastHandshake,
    this.nameSource = NameSource.unknown,
    this.slowFlows = 0,
    this.unnamedFlows = 0,
    this.crowdedFlows = 0,
    this.unsolicitedFlows = 0,
    this.pastTunnelFailures = PastTunnelFailures.none,
    this.hopPort = 0,
    this.hops = 0,
    this.hopReverts = 0,
    this.hopRejected = 0,
    this.channels = 0,
    this.secondChannelMetered = false,
    this.primaryChannelSentBytes = 0,
    this.primaryChannelReceivedBytes = 0,
    this.secondChannelSentBytes = 0,
    this.secondChannelReceivedBytes = 0,
    this.secondChannelFailures = 0,
    this.secondChannelLastReceived,
    this.channelRebuilds = 0,
    this.brokenChannels = 0,
    this.secondChannel = SecondChannelState.off,
    this.secondChannelHeld = Duration.zero,
    this.interfaceMtu = 0,
    this.interfaceMtuIpv4 = 0,
    this.interfaceMtuIpv6 = 0,
    this.soleInterfaceMtu = 0,
    this.coverBytes = 0,
    this.coverReach = CoverReach.unknown,
    this.postQuantum = PostQuantumState.off,
    this.resolverQueries = 0,
    this.resolverBypassed = 0,
    this.resolverFailed = 0,
    this.resolverSpare = 0,
    this.resolverServerFailures,
    this.resolverRefusals,
    this.dpiTreated = 0,
    this.dpiShort = 0,
    this.dpiLastShort = '',
    this.dpiStages = const [],
    this.strictSplit = StrictSplitState.off,
    this.appBlock = AppBlockState.off,
    this.appBlockRefused = const {},
    this.strictSplitRefused = 0,
    this.autoBypassNames = const [],
    this.stalledNames = const [],
    this.sampledAt,
  });

  /// Copies every other field, which a rebuild at the call site silently drops.
  TunnelStatistics withRates({required int received, required int sent}) =>
      TunnelStatistics(
        receivedBytes: receivedBytes,
        sentBytes: sentBytes,
        bypassReceivedBytes: bypassReceivedBytes,
        bypassSentBytes: bypassSentBytes,
        selectorReceivedBytes: selectorReceivedBytes,
        selectorSentBytes: selectorSentBytes,
        receivedBytesPerSecond: received,
        sentBytesPerSecond: sent,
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
        hopRejected: hopRejected,
        channels: channels,
        secondChannelMetered: secondChannelMetered,
        primaryChannelSentBytes: primaryChannelSentBytes,
        primaryChannelReceivedBytes: primaryChannelReceivedBytes,
        secondChannelSentBytes: secondChannelSentBytes,
        secondChannelReceivedBytes: secondChannelReceivedBytes,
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
        coverBytes: coverBytes,
        coverReach: coverReach,
        postQuantum: postQuantum,
        resolverQueries: resolverQueries,
        resolverBypassed: resolverBypassed,
        resolverFailed: resolverFailed,
        resolverSpare: resolverSpare,
        resolverServerFailures: resolverServerFailures,
        resolverRefusals: resolverRefusals,
        dpiTreated: dpiTreated,
        dpiShort: dpiShort,
        dpiLastShort: dpiLastShort,
        dpiStages: dpiStages,
        strictSplit: strictSplit,
        appBlock: appBlock,
        appBlockRefused: appBlockRefused,
        strictSplitRefused: strictSplitRefused,
        autoBypassNames: autoBypassNames,
        stalledNames: stalledNames,
        sampledAt: sampledAt,
      );

  static const TunnelStatistics idle = TunnelStatistics();

  final int receivedBytes;
  final int sentBytes;
  final int bypassReceivedBytes;
  final int bypassSentBytes;

  /// Of [receivedBytes] and [sentBytes], what the servers of selectors carried.
  final int selectorReceivedBytes;
  final int selectorSentBytes;

  /// What says whether the session's own server answers.
  int get ownReceivedBytes => max(0, receivedBytes - selectorReceivedBytes);
  int get ownSentBytes => max(0, sentBytes - selectorSentBytes);

  final int receivedBytesPerSecond;
  final int sentBytesPerSecond;

  /// When the platform read the counters, on a monotonic clock whose origin is
  /// its own: only the samples of one stream compare. Null from an older service.
  final Duration? sampledAt;

  /// Null before the first handshake and on protocols without one.
  final DateTime? lastHandshake;

  final NameSource nameSource;

  /// The whole list, so a missed sample loses no name.
  final List<String> autoBypassNames;

  /// The sites this session moved into the tunnel, oldest first.
  final List<String> stalledNames;

  /// Connections that had to be terminated and read to be named.
  final int slowFlows;

  /// Unnamed even after being read, they take the default direction.
  final int unnamedFlows;

  /// Connections a rule silently skipped for lack of room to name them.
  final int crowdedFlows;

  /// Inbound conversations nothing on this device opened: the proof a forwarded
  /// port was reached.
  final int unsolicitedFlows;

  final PastTunnelFailures pastTunnelFailures;

  /// Zero where nothing answers or nothing is reported. Read back from the
  /// engine, which outlives this process.
  final int hopPort;

  /// Moves this session, moves taken back after going quiet, and entrances struck
  /// off for going quiet twice.
  final int hops;
  final int hopReverts;
  final int hopRejected;

  /// Zero where the platform does not report it.
  final int channels;

  /// While there are two links every datagram leaves twice.
  final bool secondChannelMetered;

  /// Copies that actually crossed each link, so they exceed the encrypted totals
  /// by the price of the second channel.
  final int primaryChannelSentBytes;
  final int primaryChannelReceivedBytes;
  final int secondChannelSentBytes;
  final int secondChannelReceivedBytes;

  /// Sends the second link refused. Silence on it is no fault by itself: the
  /// server may answer on the first.
  final int secondChannelFailures;
  final DateTime? secondChannelLastReceived;

  /// Links raised again after refusing read after read, and links given up on,
  /// both channels together: a link in use is not a path that carries.
  final int channelRebuilds;
  final int brokenChannels;
  final SecondChannelState secondChannel;

  /// How long this session has held the second link up: what the radio paid,
  /// beside [secondChannelSentBytes], which is all extra.
  final Duration secondChannelHeld;

  /// Counted on datagrams before the engine reads them, so it observes the
  /// link and does not prove the session on it.
  SecondChannelTraffic secondChannelTrafficAt(DateTime now) {
    if (secondChannelSentBytes == 0) return SecondChannelTraffic.attached;
    final heard = secondChannelLastReceived;
    return heard != null && now.difference(heard) < _secondChannelAnsweredWithin
        ? SecondChannelTraffic.answered
        : SecondChannelTraffic.sending;
  }

  /// Paired with the size on the entry link alone. Zero where the platform
  /// reports neither.
  final int interfaceMtu;
  final int soleInterfaceMtu;

  /// The size of each family where automatic sizing on Windows set them apart.
  /// Zero otherwise, [interfaceMtu] says it for both.
  final int interfaceMtuIpv4;
  final int interfaceMtuIpv6;

  /// Already subtracted from [receivedBytes] and [sentBytes], or the main
  /// screen's speed would read the generator.
  final int coverBytes;
  final CoverReach coverReach;

  final PostQuantumState postQuantum;

  final StrictSplitState strictSplit;

  /// Android only, the desktop service says it in its status.
  final AppBlockState appBlock;

  /// Flows refused this session by the blocked package that owned them, only
  /// the packages something was refused for. Android only, never stored.
  final Map<String, int> appBlockRefused;

  /// Flows the strict split refused this session. Android only.
  final int strictSplitRefused;

  /// What our resolver did, zero where none is raised: names answered, sent past
  /// the tunnel, left unanswered, and answered by a resolver other than the
  /// first configured.
  final int resolverQueries;
  final int resolverBypassed;
  final int resolverFailed;
  final int resolverSpare;

  /// Names every resolver asked answered SERVFAIL or REFUSED, apart from
  /// [resolverFailed]. Null where the desktop service does not count them.
  final int? resolverServerFailures;
  final int? resolverRefusals;

  /// Handshakes the bypass wrote under a strategy, those that got less of it
  /// than asked, and why the last did, as the router names it. Android only.
  final int dpiTreated;
  final int dpiShort;
  final String dpiLastShort;

  /// The same handshakes and the flows around them by engine, path and set.
  /// Android only.
  final List<DpiStage> dpiStages;
}
