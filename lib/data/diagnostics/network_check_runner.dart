import 'dart:async';
import 'dart:io';

import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/far_end.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/resolver_comparison.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../install/dns_configurator.dart';
import '../desktop/leak_probe.dart';
import '../desktop/system_proxy.dart';
import '../traffic/name_probe.dart';
import '../traffic/route_explainer.dart';
import '../traffic/tunnel_exit.dart';
import '../tunnel/tunnel_channel.dart';
import 'diagnostics_collector.dart';
import 'network_check.dart';

const AppLogger _logger = AppLogger('check');

/// Fixed and reserved by IANA, the name the engine's own probe asks too: a
/// name the user looked up never leaves for a check.
const String _amneziaDnsProbeName = 'example.com';

/// Asks a resolver through the live session, over UDP where [datagram] says.
typedef ResolverAsker = Future<bool?> Function(
  String address, {
  required bool datagram,
});

/// The session's own resolvers asked through its entrances, so the step reaches
/// no one the session does not ask already. The first is also asked over TCP,
/// which tells UDP missing from a resolver that is down.
@immutable
final class UdpAsker {
  const UdpAsker({required this.resolvers, required this.ask});

  /// Empty where the session does not name them: another one's would tell
  /// nothing of it.
  final List<String> resolvers;
  final ResolverAsker ask;
}

/// The session's AmneziaDNS asked through the live tunnel: whether it answers
/// at all, timed, then what it says about [_amneziaDnsProbeName].
@immutable
final class AmneziaDnsAsker {
  const AmneziaDnsAsker({required this.answers, required this.lookup});

  AmneziaDnsAsker.through(TunnelChannel channel)
    : answers = (() => channel.probeResolver(AmneziaDns.address)),
      lookup = (() async => (await channel.compareResolvers(
        _amneziaDnsProbeName,
        AmneziaDns.address,
      ))?.tunnel);

  /// For a session that does not name its resolver.
  AmneziaDnsAsker.unasked()
    : answers = (() async => null),
      lookup = (() async => null);

  final Future<bool?> Function() answers;
  final Future<ResolverSide?> Function() lookup;
}

/// The kill switch as the service holds it: echo requests to the session's
/// server from the address of the network under the tunnel, where nothing but
/// the service may reach it.
@immutable
final class KillSwitchAsker {
  const KillSwitchAsker({
    required this.server,
    required this.subnet,
    required this.probe,
    this.uplink = uplinkIn,
  });

  /// As the service names it, null before the session reached one.
  final InternetAddress? server;

  /// The network under the tunnel as the service names it.
  final String? subnet;

  final LeakProbe probe;
  final Future<Uplink?> Function(String subnet) uplink;
}

/// What the steps read. The window takes it from its providers, the console
/// from its documents and the service.
@immutable
final class NetworkCheckSources {
  const NetworkCheckSources({
    required this.connected,
    required this.policy,
    required this.proxyMode,
    required this.server,
    required this.ipv6Past,
    required this.routerKeepsStun,
    required this.sample,
    required this.chained,
    required this.window,
    this.silent,
    this.exitProbe,
    this.nameProbe,
    this.systemProxy,
    this.proxyPort,
    this.explain,
    this.amneziaDns,
    this.udp,
    this.killSwitch,
  });

  final bool connected;

  /// The effective policy, key-bound rules laid over the device's.
  final TrafficPolicy policy;

  final bool proxyMode;
  final Server? server;

  /// Null where a live session's mode was not read.
  final bool? ipv6Past;
  final bool routerKeepsStun;

  /// Read after the other steps, since they are what it counts.
  final FutureOr<TunnelStatistics> Function() sample;
  final bool chained;
  final Duration window;

  /// The window watches the counters over time, the console sees one sample
  /// and leaves it out.
  final bool Function()? silent;

  final ExitProbe? exitProbe;
  final NameProbe? nameProbe;

  /// Null where there is no system proxy to read.
  final SystemProxyCheck? systemProxy;

  /// The port of this app's own proxy mode while it is on.
  final int? proxyPort;

  final Future<RouteReport> Function(RouteTarget target)? explain;

  /// Null where the session asks another resolver.
  final AmneziaDnsAsker? amneziaDns;

  /// Null where the session is not XRay's.
  final UdpAsker? udp;

  /// Null where the kill switch is not this app's to check.
  final KillSwitchAsker? killSwitch;
}

/// [report] is told each step as it answers. Returns the finished check.
Future<NetworkCheck> runNetworkCheck(
  NetworkCheckSources sources, {
  required DateTime now,
  RouteTarget? target,
  void Function(NetworkCheck check)? report,
}) async {
  var check = NetworkCheck(
    startedAt: now,
    lists: [
      for (final (index, group) in sources.policy.groups.indexed)
        if (group.source case final source? when group.enabled)
          RuleListCheck(
            place: index + 1,
            name: group.name,
            source: source,
            stale: source.isStale(now),
          ),
    ],
    webRtc: WebRtcCheck.of(
      connected: sources.connected,
      proxyMode: sources.proxyMode,
      policy: sources.policy,
      ipv6Past: sources.ipv6Past,
      routerKeepsStun: sources.routerKeepsStun,
    ),
  );
  report?.call(check);

  void update(NetworkCheck Function(NetworkCheck check) change) {
    check = change(check);
    report?.call(check);
  }

  await Future.wait([
    _exit(sources)
        .then((exit) => update((check) => check.copyWith(exit: exit))),
    _names(sources)
        .then((names) => update((check) => check.copyWith(names: names))),
    _amneziaDns(sources).then(
      (amneziaDns) => update((check) => check.copyWith(amneziaDns: amneziaDns)),
    ),
    _udp(sources).then((udp) => update((check) => check.copyWith(udp: udp))),
    _proxy(sources)
        .then((proxy) => update((check) => check.copyWith(proxy: proxy))),
    _killSwitch(sources).then(
      (killSwitch) => update((check) => check.copyWith(killSwitch: killSwitch)),
    ),
    _route(
      sources,
      target,
    ).then((route) => update((check) => check.copyWith(route: route))),
  ]);
  final judged = await _withServer(check, sources);
  update((_) => judged);
  return check;
}

Future<NetworkCheck> _withServer(
  NetworkCheck check,
  NetworkCheckSources sources,
) async {
  if (!sources.connected) return check.copyWith(server: ServerCheck.noSession);
  final sample = await sources.sample();
  final now = DateTime.now();
  final handshake = sample.lastHandshake;
  final age = handshake == null ? null : now.difference(handshake);
  final ServerCheck server;
  if (sources.silent?.call() ?? false) {
    server = ServerCheck.silent;
  } else if (age != null) {
    server = age > diagnosticsHandshakeGrace
        ? ServerCheck.stale
        : ServerCheck.answering;
  } else {
    server =
        farEndAnswered(sample, chained: sources.chained, window: sources.window)
        ? ServerCheck.answering
        : ServerCheck.silent;
  }
  return check.copyWith(server: server, handshakeAge: age);
}

Future<ExitCheck> _exit(NetworkCheckSources sources) async {
  if (!sources.connected) return ExitCheck.noSession;
  if (sources.proxyMode) return ExitCheck.proxyMode;
  final server = sources.server;
  if (server == null || server.isLocalSession) return ExitCheck.noServer;
  final probe = sources.exitProbe;
  if (probe == null) return ExitCheck.notAsked;
  return ExitCheck.of(await probe(server));
}

Future<NamesCheck> _names(NetworkCheckSources sources) async {
  if (!sources.connected) return NamesCheck.noSession;
  final probe = sources.nameProbe;
  if (probe == null) return NamesCheck.notAsked;
  return await probe() ? NamesCheck.resolve : NamesCheck.fail;
}

/// A response of any kind says the service is there, only the second question
/// tells a working upstream from a SERVFAIL.
Future<AmneziaDnsCheck> _amneziaDns(NetworkCheckSources sources) async {
  final asker = sources.amneziaDns;
  if (!sources.connected || asker == null) return AmneziaDnsCheck.notUsed;
  try {
    final watch = Stopwatch()..start();
    final answered = await asker.answers();
    final elapsed = watch.elapsed;
    if (answered == null) {
      return const AmneziaDnsCheck(AmneziaDnsOutcome.notAsked);
    }
    if (!answered) return const AmneziaDnsCheck(AmneziaDnsOutcome.silent);
    final side = await asker.lookup();
    return switch (side) {
      null => const AmneziaDnsCheck(AmneziaDnsOutcome.notAsked),
      ResolverSide(status: ResolverStatus.silent) => const AmneziaDnsCheck(
        AmneziaDnsOutcome.silent,
      ),
      ResolverSide(status: ResolverStatus.failed || ResolverStatus.none) =>
        const AmneziaDnsCheck(AmneziaDnsOutcome.notAsked),
      ResolverSide(resolved: true) => AmneziaDnsCheck(
        AmneziaDnsOutcome.resolves,
        elapsed: elapsed,
        rcode: rcodeSuccess,
      ),
      ResolverSide(:final rcode) when rcode == rcodeServerFailure =>
        AmneziaDnsCheck(
          AmneziaDnsOutcome.upstreamFailing,
          elapsed: elapsed,
          rcode: rcode,
        ),
      ResolverSide(:final rcode) => AmneziaDnsCheck(
        AmneziaDnsOutcome.failing,
        elapsed: elapsed,
        rcode: rcode,
      ),
    };
  } on AppFailure catch (failure) {
    _logger.failure('AmneziaDNS could not be asked', failure);
    return const AmneziaDnsCheck(AmneziaDnsOutcome.notAsked);
  }
}

/// All asked together: each waits seconds for silence.
Future<UdpCheck> _udp(NetworkCheckSources sources) async {
  final asker = sources.udp;
  if (!sources.connected || asker == null) return UdpCheck.notUsed;
  if (asker.resolvers.isEmpty) return UdpCheck.notAsked;
  try {
    final answers = await Future.wait([
      asker.ask(asker.resolvers.first, datagram: false),
      for (final resolver in asker.resolvers)
        asker.ask(resolver, datagram: true),
    ]);
    final [stream, ...datagrams] = answers;
    if (datagrams.contains(true)) return UdpCheck.carried;
    if (stream == null || datagrams.contains(null)) return UdpCheck.notAsked;
    return stream ? UdpCheck.dropped : UdpCheck.unanswered;
  } on AppFailure catch (failure) {
    _logger.failure('UDP through the server could not be asked', failure);
    return UdpCheck.notAsked;
  }
}

Future<ProxyCheck> _proxy(NetworkCheckSources sources) async {
  final check = sources.systemProxy;
  if (check == null) return ProxyCheck.unsupported;
  final own = sources.proxyPort;
  return switch (await check()) {
    NoSystemProxy() => ProxyCheck.none,
    DeadSystemProxy() => ProxyCheck.dead,
    SystemProxyInUse(:final isOnly) when own != null && isOnly(own) =>
      ProxyCheck.own,
    SystemProxyInUse() => ProxyCheck.inUse,
  };
}

/// Only while the kill switch is on: off, a request that leaves is no leak.
Future<KillSwitchCheck> _killSwitch(NetworkCheckSources sources) async {
  final asker = sources.killSwitch;
  if (asker == null) return KillSwitchCheck.unsupported;
  if (sources.policy.killSwitch == KillSwitchMode.off) {
    return KillSwitchCheck.off;
  }
  if (!sources.connected) return KillSwitchCheck.noSession;
  if (sources.proxyMode) return KillSwitchCheck.proxyMode;
  final server = asker.server;
  final subnet = asker.subnet;
  if (server == null || subnet == null) return KillSwitchCheck.notAsked;
  final Uplink? uplink;
  try {
    uplink = await asker.uplink(subnet);
  } on SocketException catch (error) {
    _logger.warning('The adapters could not be listed', error);
    return KillSwitchCheck.notAsked;
  }
  if (uplink == null) return KillSwitchCheck.notAsked;
  return switch (await asker.probe(server, uplink)) {
    LeakProbeOutcome.refused => KillSwitchCheck.holds,
    LeakProbeOutcome.left => KillSwitchCheck.leaks,
    LeakProbeOutcome.unanswered => KillSwitchCheck.unanswered,
    LeakProbeOutcome.unavailable => KillSwitchCheck.notAsked,
  };
}

Future<RouteCheck> _route(
  NetworkCheckSources sources,
  RouteTarget? target,
) async {
  if (target == null) return const RouteNotAsked();
  if (!sources.connected) return const RouteNoSession();
  final explain = sources.explain;
  if (explain == null) return const RouteFailed();
  try {
    return RouteAnswered(await explain(target));
  } on AppFailure catch (failure) {
    _logger.failure('The engine could not be asked', failure);
    return const RouteFailed();
  }
}
