import 'package:meta/meta.dart';

import '../../domain/diagnostics/diagnostics_snapshot.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../domain/traffic/route_explanation.dart';
import '../../shared/format/session_duration.dart';
import '../traffic/route_explainer.dart';
import '../traffic/tunnel_exit.dart';

enum CheckVerdict { passed, warning, failed, skipped }

enum ServerCheck {
  noSession,
  answering,

  /// Older than [diagnosticsHandshakeGrace].
  stale,

  /// Bytes go out and nothing comes back.
  silent;

  CheckVerdict get verdict => switch (this) {
    ServerCheck.noSession => CheckVerdict.skipped,
    ServerCheck.answering => CheckVerdict.passed,
    ServerCheck.stale || ServerCheck.silent => CheckVerdict.failed,
  };
}

enum ExitCheck {
  noSession,

  proxyMode,

  noServer,

  /// Nothing is wired, as in tests.
  notAsked,
  noAccess,
  behindBastion,
  throughServer,
  pastTunnel,
  pastByPolicy,
  unanswered;

  static ExitCheck of(TunnelExit exit) => switch (exit) {
    TunnelExit.throughServer => ExitCheck.throughServer,
    TunnelExit.pastTunnel => ExitCheck.pastTunnel,
    TunnelExit.pastByPolicy => ExitCheck.pastByPolicy,
    TunnelExit.noAccess => ExitCheck.noAccess,
    TunnelExit.behindBastion => ExitCheck.behindBastion,
    TunnelExit.unanswered => ExitCheck.unanswered,
  };

  CheckVerdict get verdict => switch (this) {
    ExitCheck.throughServer => CheckVerdict.passed,
    ExitCheck.pastTunnel => CheckVerdict.failed,
    ExitCheck.unanswered => CheckVerdict.warning,
    ExitCheck.noSession ||
    ExitCheck.proxyMode ||
    ExitCheck.noServer ||
    ExitCheck.notAsked ||
    ExitCheck.noAccess ||
    ExitCheck.behindBastion ||
    ExitCheck.pastByPolicy => CheckVerdict.skipped,
  };
}

enum NamesCheck {
  noSession,
  notAsked,
  resolve,
  fail;

  CheckVerdict get verdict => switch (this) {
    NamesCheck.resolve => CheckVerdict.passed,
    NamesCheck.fail => CheckVerdict.failed,
    NamesCheck.noSession || NamesCheck.notAsked => CheckVerdict.skipped,
  };
}

/// Whether the entrances of an XRay session carry UDP: calls, games and QUIC
/// need it, a page loads without it.
enum UdpCheck {
  /// No XRay session: the WireGuard family is UDP itself.
  notUsed,
  notAsked,
  carried,

  /// A question over TCP was answered and none over UDP.
  dropped,

  /// Nothing answered over either, which says nothing about UDP.
  unanswered;

  CheckVerdict get verdict => switch (this) {
    UdpCheck.carried => CheckVerdict.passed,
    UdpCheck.dropped => CheckVerdict.failed,
    UdpCheck.notUsed ||
    UdpCheck.notAsked ||
    UdpCheck.unanswered => CheckVerdict.skipped,
  };
}

enum AmneziaDnsOutcome {
  /// The session asks another resolver.
  notUsed,
  notAsked,
  resolves,

  /// SERVFAIL: AmneziaDNS is there, and the resolvers it forwards to are not.
  upstreamFailing,

  /// Another code or no address: its refusal list may cover the name asked.
  failing,
  silent,
}

@immutable
final class AmneziaDnsCheck {
  const AmneziaDnsCheck(this.outcome, {this.elapsed, this.rcode});

  static const AmneziaDnsCheck notUsed = AmneziaDnsCheck(
    AmneziaDnsOutcome.notUsed,
  );

  final AmneziaDnsOutcome outcome;

  /// Until the first response, upstream included where the cache was cold.
  final Duration? elapsed;
  final int? rcode;

  bool get unresolved => switch (outcome) {
    AmneziaDnsOutcome.upstreamFailing ||
    AmneziaDnsOutcome.failing ||
    AmneziaDnsOutcome.silent => true,
    AmneziaDnsOutcome.notUsed ||
    AmneziaDnsOutcome.notAsked ||
    AmneziaDnsOutcome.resolves => false,
  };
}

/// What WinINet tells browsers to go through, read on Windows only.
enum ProxyCheck {
  unsupported,
  none,

  /// The port of this app's own proxy mode.
  own,

  inUse,

  /// A loopback proxy nothing listens on.
  dead;

  CheckVerdict get verdict => switch (this) {
    ProxyCheck.none || ProxyCheck.own => CheckVerdict.passed,
    ProxyCheck.inUse => CheckVerdict.warning,
    ProxyCheck.dead => CheckVerdict.failed,
    ProxyCheck.unsupported => CheckVerdict.skipped,
  };
}

/// Whether the kill switch keeps an ordinary program from the server past the
/// tunnel, the one destination with a route there. Windows and Linux: Android
/// leaves it to the system.
enum KillSwitchCheck {
  unsupported,
  off,
  noSession,
  proxyMode,

  /// No server address, no network under the tunnel, or no probe to send.
  notAsked,
  holds,
  leaks,

  /// Nothing came back and nothing was refused.
  unanswered;

  CheckVerdict get verdict => switch (this) {
    KillSwitchCheck.holds => CheckVerdict.passed,
    KillSwitchCheck.leaks => CheckVerdict.failed,
    KillSwitchCheck.unsupported ||
    KillSwitchCheck.off ||
    KillSwitchCheck.noSession ||
    KillSwitchCheck.proxyMode ||
    KillSwitchCheck.notAsked ||
    KillSwitchCheck.unanswered => CheckVerdict.skipped,
  };
}

/// Where a STUN binding request of a page in the tunnel leaves from: an
/// address it reaches past the tunnel learns the device's own.
enum WebRtcCheck {
  noSession,

  /// Applications that never asked the port go straight out.
  proxyMode,

  /// The page went past as well, so nothing is hidden from it.
  defaultPast,

  ipv6Past,

  /// The live session's IPv6 mode was not read, so nothing past the rules is
  /// known to stay inside.
  ipv6Unknown,

  pastByRules,

  /// The Android router sends binding requests into the tunnel.
  kept,

  inTunnel;

  /// An address rule is a route on Android, whose packets the router never
  /// reads, so only name and country rules can be [kept]. [ipv6Past] null is a
  /// live session whose mode was not read.
  static WebRtcCheck of({
    required bool connected,
    required bool proxyMode,
    required TrafficPolicy policy,
    required bool? ipv6Past,
    required bool routerKeepsStun,
  }) {
    if (!connected) return WebRtcCheck.noSession;
    if (proxyMode) return WebRtcCheck.proxyMode;
    if (policy.defaultInForce.leavesTunnel) {
      return WebRtcCheck.defaultPast;
    }
    if (ipv6Past ?? false) return WebRtcCheck.ipv6Past;
    final past = [
      for (final rule in policy.rulesInForce)
        if (rule.direction.leavesTunnel) rule,
    ];
    final kept =
        routerKeepsStun &&
        policy.stunInTunnel &&
        past.every((rule) => rule.kind != RuleKind.ip);
    if (past.isNotEmpty && !kept) return WebRtcCheck.pastByRules;
    if (ipv6Past == null) return WebRtcCheck.ipv6Unknown;
    return past.isEmpty ? WebRtcCheck.inTunnel : WebRtcCheck.kept;
  }

  CheckVerdict get verdict => switch (this) {
    WebRtcCheck.kept || WebRtcCheck.inTunnel => CheckVerdict.passed,
    WebRtcCheck.proxyMode ||
    WebRtcCheck.ipv6Past ||
    WebRtcCheck.pastByRules => CheckVerdict.warning,
    WebRtcCheck.noSession ||
    WebRtcCheck.defaultPast ||
    WebRtcCheck.ipv6Unknown => CheckVerdict.skipped,
  };
}

@immutable
final class RuleListCheck {
  const RuleListCheck({
    required this.place,
    required this.name,
    required this.source,
    required this.stale,
  });

  /// One-based, the shared text names a category only by this.
  final int place;
  final String name;
  final RuleSource source;
  final bool stale;

  CheckVerdict get verdict {
    if (source.updatedAt == null) return CheckVerdict.failed;
    if (source.failure != null || stale) return CheckVerdict.warning;
    return CheckVerdict.passed;
  }
}

sealed class RouteCheck {
  const RouteCheck();

  CheckVerdict get verdict;
}

final class RouteNotAsked extends RouteCheck {
  const RouteNotAsked();

  @override
  CheckVerdict get verdict => CheckVerdict.skipped;
}

final class RouteNoSession extends RouteCheck {
  const RouteNoSession();

  @override
  CheckVerdict get verdict => CheckVerdict.skipped;
}

final class RouteFailed extends RouteCheck {
  const RouteFailed();

  @override
  CheckVerdict get verdict => CheckVerdict.failed;
}

final class RouteAnswered extends RouteCheck {
  const RouteAnswered(this.report);

  final RouteReport report;

  @override
  CheckVerdict get verdict {
    if (report.explanation == null) return CheckVerdict.skipped;
    if (report.unresolved) return CheckVerdict.warning;
    return CheckVerdict.passed;
  }
}

/// A step still under way is null.
@immutable
final class NetworkCheck {
  const NetworkCheck({
    required this.startedAt,
    required this.lists,
    this.server,
    this.handshakeAge,
    this.exit,
    this.names,
    this.amneziaDns,
    this.udp,
    this.proxy,
    this.killSwitch,
    this.route,
    this.webRtc,
  });

  final DateTime startedAt;

  /// Judged last, from counters that include what the other steps sent.
  final ServerCheck? server;

  final Duration? handshakeAge;

  final ExitCheck? exit;
  final NamesCheck? names;
  final AmneziaDnsCheck? amneziaDns;
  final UdpCheck? udp;
  final ProxyCheck? proxy;
  final KillSwitchCheck? killSwitch;
  final List<RuleListCheck> lists;
  final RouteCheck? route;
  final WebRtcCheck? webRtc;

  bool get complete =>
      server != null &&
      exit != null &&
      names != null &&
      amneziaDns != null &&
      udp != null &&
      proxy != null &&
      killSwitch != null &&
      route != null &&
      webRtc != null;

  /// The system lookup does not say which resolver answered it: a cache or a
  /// route past the tunnel can as well.
  bool get systemResolves =>
      names == NamesCheck.resolve && (amneziaDns?.unresolved ?? false);

  CheckVerdict? get amneziaDnsVerdict => switch (amneziaDns?.outcome) {
    null => null,
    AmneziaDnsOutcome.resolves => CheckVerdict.passed,
    AmneziaDnsOutcome.notUsed ||
    AmneziaDnsOutcome.notAsked => CheckVerdict.skipped,
    _ => systemResolves ? CheckVerdict.warning : CheckVerdict.failed,
  };

  CheckVerdict get listsVerdict {
    if (lists.isEmpty) return CheckVerdict.skipped;
    final verdicts = lists.map((list) => list.verdict).toSet();
    if (verdicts.contains(CheckVerdict.failed)) return CheckVerdict.failed;
    if (verdicts.contains(CheckVerdict.warning)) return CheckVerdict.warning;
    return CheckVerdict.passed;
  }

  NetworkCheck copyWith({
    ServerCheck? server,
    Duration? handshakeAge,
    ExitCheck? exit,
    NamesCheck? names,
    AmneziaDnsCheck? amneziaDns,
    UdpCheck? udp,
    ProxyCheck? proxy,
    KillSwitchCheck? killSwitch,
    RouteCheck? route,
    WebRtcCheck? webRtc,
  }) => NetworkCheck(
    startedAt: startedAt,
    lists: lists,
    server: server ?? this.server,
    handshakeAge: handshakeAge ?? this.handshakeAge,
    exit: exit ?? this.exit,
    names: names ?? this.names,
    amneziaDns: amneziaDns ?? this.amneziaDns,
    udp: udp ?? this.udp,
    proxy: proxy ?? this.proxy,
    killSwitch: killSwitch ?? this.killSwitch,
    route: route ?? this.route,
    webRtc: webRtc ?? this.webRtc,
  );

  /// English on every locale, like [DiagnosticsTopic.title], and without the
  /// name asked about or any rule value, so it stays shareable.
  List<String> get lines => [
    diagnosticsRow('Checked', diagnosticsStamp(startedAt)),
    diagnosticsRow('Server', _server),
    diagnosticsRow('Exit', _exit),
    diagnosticsRow('Names', _names),
    if (amneziaDns?.outcome != AmneziaDnsOutcome.notUsed)
      diagnosticsRow('AmneziaDNS', _amneziaDns),
    if (udp != UdpCheck.notUsed) diagnosticsRow('UDP', _udp),
    if (proxy != ProxyCheck.unsupported) diagnosticsRow('System proxy', _proxy),
    if (killSwitch != KillSwitchCheck.unsupported)
      diagnosticsRow('Kill switch', _killSwitch),
    diagnosticsRow('WebRTC', _webRtc),
    diagnosticsRow('Rule lists', _listsSummary),
    for (final list in lists) '  #${list.place}  ${_list(list)}',
    diagnosticsRow('Route', _route),
  ];

  String get text => ['Verqis network check', ...lines].join('\n');

  String get _server => switch (server) {
    null => _running,
    ServerCheck.noSession => _noSession,
    ServerCheck.answering => switch (handshakeAge) {
      final Duration age => 'answering, handshake ${_ago(age)}',
      null => 'answering',
    },
    ServerCheck.stale =>
      'stopped answering, handshake ${_ago(handshakeAge ?? Duration.zero)}',
    ServerCheck.silent => 'nothing comes back',
  };

  String get _exit => switch (exit) {
    null => _running,
    ExitCheck.noSession => _noSession,
    ExitCheck.proxyMode => 'not asked: proxy mode',
    ExitCheck.noServer => 'not asked: a session without a server',
    ExitCheck.notAsked => 'not asked',
    ExitCheck.noAccess => 'not asked: no SSH access',
    ExitCheck.behindBastion => 'not asked: behind a bastion',
    ExitCheck.throughServer => 'through the server',
    ExitCheck.pastTunnel => 'past the tunnel',
    ExitCheck.pastByPolicy =>
      'not asked: the policy sends the server past the tunnel',
    ExitCheck.unanswered => 'the server did not answer',
  };

  String get _names => switch (names) {
    null => _running,
    NamesCheck.noSession => _noSession,
    NamesCheck.notAsked => 'not asked',
    NamesCheck.resolve => 'resolve',
    NamesCheck.fail => 'do not resolve',
  };

  String get _amneziaDns {
    final check = amneziaDns;
    final said = switch (check?.outcome) {
      null => _running,
      AmneziaDnsOutcome.notUsed || AmneziaDnsOutcome.notAsked => 'not asked',
      AmneziaDnsOutcome.resolves => 'resolves',
      AmneziaDnsOutcome.upstreamFailing => 'SERVFAIL: its upstream fails',
      AmneziaDnsOutcome.failing => 'answers rcode ${check?.rcode}, no address',
      AmneziaDnsOutcome.silent => 'does not answer',
    };
    return [
      said,
      if (check?.elapsed case final Duration elapsed)
        '${elapsed.inMilliseconds} ms',
      if (systemResolves) 'names still resolve through the system resolver',
    ].join(', ');
  }

  String get _udp => switch (udp) {
    null => _running,
    UdpCheck.notUsed || UdpCheck.notAsked => 'not asked',
    UdpCheck.carried => 'carried through the server',
    UdpCheck.dropped => 'not carried: only TCP answered',
    UdpCheck.unanswered =>
      'not told: the resolver did not answer over TCP either',
  };

  String get _proxy => switch (proxy) {
    null => _running,
    ProxyCheck.unsupported => 'not asked',
    ProxyCheck.none => 'none',
    ProxyCheck.own => 'the proxy mode of this app',
    ProxyCheck.inUse => 'another program',
    ProxyCheck.dead => 'nothing listens on its port',
  };

  String get _killSwitch => switch (killSwitch) {
    null => _running,
    KillSwitchCheck.unsupported || KillSwitchCheck.notAsked => 'not asked',
    KillSwitchCheck.off => 'not asked: it is off',
    KillSwitchCheck.noSession => _noSession,
    KillSwitchCheck.proxyMode => 'not asked: proxy mode',
    KillSwitchCheck.holds =>
      'holds: the server is out of reach past the tunnel',
    KillSwitchCheck.leaks => 'leaks: a request past the tunnel was answered',
    KillSwitchCheck.unanswered =>
      'not told: nothing answered and nothing was refused',
  };

  String get _webRtc => switch (webRtc) {
    null => _running,
    WebRtcCheck.noSession => _noSession,
    WebRtcCheck.proxyMode =>
      'proxy mode: past the port unless a browser is told',
    WebRtcCheck.defaultPast => 'not asked: the default goes past the tunnel',
    WebRtcCheck.ipv6Past => 'IPv6 goes past the tunnel',
    WebRtcCheck.ipv6Unknown => 'not told: the running session was not read',
    WebRtcCheck.pastByRules => 'rules send addresses past the tunnel',
    WebRtcCheck.kept => 'kept inside the tunnel by the router',
    WebRtcCheck.inTunnel => 'inside the tunnel',
  };

  String get _listsSummary {
    if (lists.isEmpty) return 'none';
    final fresh = lists.where((list) => list.verdict == CheckVerdict.passed);
    return '${fresh.length} of ${lists.length} fresh';
  }

  String _list(RuleListCheck list) {
    final source = list.source;
    final arrived = source.updatedAt;
    final parts = [
      if (arrived == null)
        'never arrived'
      else
        'arrived ${diagnosticsStamp(arrived)}',
      if (source.failure case final RuleSourceFailure failure)
        'last fetch ${failure.name}',
      if (list.stale && arrived != null) 'due again',
    ];
    return parts.join(', ');
  }

  String get _route => switch (route) {
    null => _running,
    RouteNotAsked() => 'not asked',
    RouteNoSession() => _noSession,
    RouteFailed() => 'the engine could not be asked',
    RouteAnswered(:final report) => describeRoute(report),
  };

  static String describeRoute(RouteReport report) {
    final explanation = report.explanation;
    if (explanation == null) return 'no engine to ask';
    if (report.unresolved) return 'the name did not resolve';
    final answers = <String>{
      for (final finding in report.findings) _finding(finding.verdict),
    };
    return '${explanation.engine.name}: ${answers.join('; ')}';
  }

  static String _finding(RouteVerdict verdict) {
    final why = switch (verdict.ruleKind) {
      final kind? => 'a ${kind.name} rule',
      null => verdict.reason.name,
    };
    return '${verdict.direction.name} by $why';
  }

  static String _ago(Duration age) =>
      '${formatSessionDuration(age.isNegative ? Duration.zero : age)} ago';
}

const String _noSession = 'no session';
const String _running = 'running';
