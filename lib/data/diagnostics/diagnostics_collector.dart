import 'package:meta/meta.dart';

import '../../domain/connection/connection_state.dart';
import '../../domain/connection/connection_fallback.dart';
import '../../domain/connection/connection_variant.dart';
import '../../domain/connection/failure_layers.dart';
import '../../domain/connection/dual_path_mode.dart';
import '../../domain/connection/handshake_threshold.dart';
import '../../domain/connection/ipv6_mode.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/diagnostics/diagnostics_snapshot.dart';
import '../../domain/diagnostics/install_run.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/multihop.dart';
import '../../domain/server/server.dart';
import '../../domain/server/traffic_cover.dart';
import '../../domain/traffic/dpi_service.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../domain/traffic/key_bound_rules.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../geo/geo_tables.dart';
import '../traffic/dpi_engine_status.dart';
import '../traffic/dpi_presets.dart';
import '../../shared/format/session_duration.dart';
import '../ssh/access_key.dart';
import '../tunnel/platform_logs.dart';
import 'network_check.dart';
import 'platform_diagnostics.dart';
import 'server_speed.dart';

/// Log lines of the whole snapshot, shared between sources rather than split
/// per source, since one of them is usually empty.
const int _diagnosticsLogBudget = 400;

/// A live session renews its handshake every two minutes, as the desktop
/// service assumes too.
const Duration diagnosticsHandshakeGrace = Duration(minutes: 3);

/// A plain value rather than providers, so the assembly is testable off-device.
@immutable
final class DiagnosticsInput {
  const DiagnosticsInput({
    required this.collectedAt,
    required this.appVersion,
    required this.appAbi,
    required this.system,
    required this.locale,
    required this.platform,
    required this.platformAbsence,
    required this.policy,
    required this.servers,
    required this.activeServer,
    required this.onDesktop,
    required this.loggingEnabled,
    required this.appLog,
    required this.platformLogs,
    this.loggingSince,
    this.unexpectedFailures = const <UnexpectedFailure>[],
    this.unexpectedFailureCount = 0,
    this.geoTables,
    this.geoChosen = const <String>[],
    this.geoCountriesInUse = const <String>{},
    this.geoCategoriesInUse = const <String>{},
    this.geoInService,
    this.geoBackground,
    this.requestedMtu,
    this.bypassLocalNetwork = false,
    this.ipv6 = Ipv6Mode.block,
    this.dualPath = DualPathMode.off,
    this.reconnectOnNetworkChange = true,
    this.fallback = FallbackState.idle,
    this.fallbackEnabled = false,
    this.threshold = const HandshakeThreshold(),
    this.lastGood,
    this.chainExit,
    this.tunnelSilent = false,
    this.namesFailingEpisodes = 0,
    this.failureLook,
    this.networkCheck,
    this.serverSpeed,
    this.dpi = const DpiDiagnostics(),
    this.manualInstalls,
    this.sample = TunnelStatistics.idle,
  });

  final DateTime collectedAt;
  final String appVersion;

  /// On arm64 Windows this is x64 under emulation.
  final String appAbi;

  /// The only host description when no platform half answered.
  final String system;

  final String locale;

  final PlatformDiagnostics platform;

  /// Why platform sections are empty, in one sentence.
  final String platformAbsence;

  /// Null unless the container is the entry of a chain.
  final MultihopExit? chainExit;

  /// Up and carrying nothing back. Only a chain gets there unnoticed.
  final bool tunnelSilent;

  /// Times this session names failed while the tunnel carried.
  final int namesFailingEpisodes;

  /// The last look at why a way in failed, null when none ran.
  final ({ConnectionVariant variant, FailureLayers layers})? failureLook;

  /// Null when none ran since the application started.
  final NetworkCheck? networkCheck;

  /// Null when none ran since the application started.
  final ServerSpeedRun? serverSpeed;

  final DpiDiagnostics dpi;

  final TrafficPolicy policy;
  final List<Server> servers;
  final Server? activeServer;

  final bool onDesktop;

  final bool loggingEnabled;

  /// An empty log reads differently a minute after the switch than a day.
  final DateTime? loggingSince;
  final String appLog;

  /// Null when the platform did not hand its log over.
  final PlatformLogs? platformLogs;

  /// Newest last. Collected even with logging off, since a failure kind names
  /// no address or host.
  final List<UnexpectedFailure> unexpectedFailures;
  final int unexpectedFailureCount;

  final GeoTablesManifest? geoTables;

  final List<String> geoChosen;
  final Set<String> geoCountriesInUse;
  final Set<String> geoCategoriesInUse;

  /// The service's digests, compared on this side.
  final ({String geoip, String geosite})? geoInService;

  /// Null while the background update is off.
  final ({DateTime? checkedAt, DateTime? attemptedAt, String? failure})?
  geoBackground;

  /// The counters as last sampled, idle without a sample. Every printed row
  /// picks its own field, since a sample also holds names and packages.
  final TunnelStatistics sample;

  final int? requestedMtu;

  final bool bypassLocalNetwork;
  final Ipv6Mode ipv6;

  final DualPathMode dualPath;

  final bool reconnectOnNetworkChange;

  /// Kept in the controller until the next attempt, the window in which a
  /// snapshot asks why nothing came up.
  final FallbackState fallback;
  final bool fallbackEnabled;

  final HandshakeThreshold threshold;

  final ConnectionVariant? lastGood;

  /// Setup runs started by hand, newest first. Null where no such log is kept.
  final List<InstallRun>? manualInstalls;
}

DiagnosticsSnapshot buildDiagnostics(DiagnosticsInput input) =>
    DiagnosticsSnapshot(
      collectedAt: input.collectedAt,
      sections: [
        _versions(input),
        _fromPlatform(input, DiagnosticsTopic.service),
        _tunnel(input, input.sample),
        _sessions(input),
        _fallback(input),
        _networkCheck(input),
        _serverSpeed(input),
        _killSwitch(input),
        _dns(input),
        _splitTunnel(input),
        _network(input),
        _policy(input),
        _dpi(input),
        _geo(input),
        _servers(input),
        _failures(input),
        _crashes(input),
        _logs(input),
      ],
    );

/// Missing, it says why: an empty section looks like a broken collector.
DiagnosticsSection _fromPlatform(
  DiagnosticsInput input,
  DiagnosticsTopic topic,
) => input.platform.has(topic)
    ? DiagnosticsSection(topic, input.platform.lines(topic))
    : DiagnosticsSection.absent(topic, _missing(input));

/// A platform that answered without the section is not one that failed to.
String _missing(DiagnosticsInput input) =>
    input.platform.answered ? _notHere : input.platformAbsence;

List<String> _withPlatform(
  DiagnosticsInput input,
  DiagnosticsTopic topic,
  List<String> own,
) => [
  ...own,
  if (input.platform.has(topic))
    ...input.platform.lines(topic)
  else
    _missing(input),
];

DiagnosticsSection _versions(DiagnosticsInput input) =>
    DiagnosticsSection(DiagnosticsTopic.versions, [
      diagnosticsRow('Application', input.appVersion),
      diagnosticsRow('Application ABI', input.appAbi),
      diagnosticsRow('Locale', input.locale),
      if (input.platform.has(DiagnosticsTopic.versions))
        ...input.platform.lines(DiagnosticsTopic.versions)
      else
        diagnosticsRow('System', input.system),
    ]);

DiagnosticsSection _tunnel(
  DiagnosticsInput input,
  TunnelStatistics sample,
) => DiagnosticsSection(DiagnosticsTopic.tunnel, [
  if (input.platform.has(DiagnosticsTopic.tunnel))
    ...input.platform.lines(DiagnosticsTopic.tunnel)
  else
    _missing(input),
  if (_completesHandshakes(input))
    diagnosticsRow('Last handshake', _handshake(input)),
  diagnosticsRow(
    'Requested MTU',
    input.requestedMtu ?? 'whatever the config carries',
  ),
  if (sample.interfaceMtu > 0)
    diagnosticsRow('Interface MTU', '${sample.interfaceMtu}'),
  diagnosticsRow(
    'Traffic',
    '${sample.receivedBytes} in, ${sample.sentBytes} out',
  ),
  if (sample.bypassReceivedBytes > 0 || sample.bypassSentBytes > 0)
    diagnosticsRow(
      'Past the tunnel',
      '${sample.bypassReceivedBytes} in, ${sample.bypassSentBytes} out',
    ),
  diagnosticsRow('Reconnect', _onOff(input.reconnectOnNetworkChange)),
  if (input.chainExit case final MultihopExit exit) ...[
    diagnosticsRow('Chain', _chain(input, exit)),
    diagnosticsRow('Silence', _onOff(input.tunnelSilent)),
  ],
  if (sample.hopPort > 0) diagnosticsRow('Entrance', '${sample.hopPort}'),
  if (sample.hops > 0)
    diagnosticsRow(
      'Hops',
      '${sample.hops}, ${sample.hopReverts} taken back, '
          '${sample.hopRejected} entrances struck off',
    ),
  if (sample.coverReach != CoverReach.unknown || sample.coverBytes > 0)
    diagnosticsRow(
      'Traffic cover',
      '${sample.coverReach.name}, ${sample.coverBytes} bytes',
    ),
  if (sample.postQuantum != PostQuantumState.off)
    diagnosticsRow('Post-quantum', sample.postQuantum.name),
  if (sample.resolverQueries > 0)
    diagnosticsRow(
      'Resolver',
      '${sample.resolverQueries} answered, '
          '${sample.resolverBypassed} past the tunnel, '
          '${sample.resolverFailed} unanswered, '
          '${sample.resolverServerFailures ?? 'unknown'} SERVFAIL, '
          '${sample.resolverRefusals ?? 'unknown'} REFUSED, '
          '${sample.resolverSpare} by a spare',
    ),
  if (input.namesFailingEpisodes > 0)
    diagnosticsRow(
      'Names failing',
      '${input.namesFailingEpisodes} times while the tunnel carried',
    ),
  if (sample.channelRebuilds > 0 || sample.brokenChannels > 0)
    diagnosticsRow(
      'Links raised',
      '${sample.channelRebuilds} times, ${sample.brokenChannels} given up on',
    ),
  if (input.dualPath != DualPathMode.off) ...[
    diagnosticsRow(
      'Second channel',
      '${input.dualPath.wire}, ${sample.channels} attached'
          '${sample.secondChannelMetered ? ', metered' : ''}',
    ),
    if (sample.secondChannelHeld > Duration.zero)
      diagnosticsRow(
        'Second held',
        formatSessionDuration(sample.secondChannelHeld),
      ),
    if (sample.secondChannelSentBytes > 0) ...[
      diagnosticsRow(
        'Sent per channel',
        '${sample.primaryChannelSentBytes} + '
            '${sample.secondChannelSentBytes} bytes',
      ),
      diagnosticsRow(
        'Received per channel',
        '${sample.primaryChannelReceivedBytes} + '
            '${sample.secondChannelReceivedBytes} bytes',
      ),
      diagnosticsRow(
        'Second shows',
        '${sample.secondChannelTrafficAt(input.collectedAt).name} (datagrams, before decryption)',
      ),
      diagnosticsRow('Second heard', switch (sample.secondChannelLastReceived) {
        null => 'nothing yet',
        final heard => _ago(input.collectedAt.difference(heard)),
      }),
      if (sample.secondChannelFailures > 0)
        diagnosticsRow(
          'Second refused',
          '${sample.secondChannelFailures} sends',
        ),
    ],
    if (sample.soleInterfaceMtu > sample.interfaceMtu &&
        sample.interfaceMtu > 0)
      diagnosticsRow(
        'Packet size',
        '${sample.interfaceMtu} rather than ${sample.soleInterfaceMtu}',
      ),
  ],
]);

/// The other engines report no handshake at all, so «none completed» there
/// would read as a dead peer.
bool _completesHandshakes(DiagnosticsInput input) =>
    switch (input.activeServer?.defaultContainer?.container?.protocol) {
      VpnProtocol.awg || VpnProtocol.wireGuard || null => true,
      _ => false,
    };

/// Only a handshake shows the far end agreed: a session the device slept
/// through is gone at the server while this side still says «connected».
String _handshake(DiagnosticsInput input) {
  final handshake = input.sample.lastHandshake;
  if (handshake == null) return 'none completed';

  final age = input.collectedAt.difference(handshake);
  final ago = _ago(age);
  return age > diagnosticsHandshakeGrace
      ? '$ago, the peer has stopped answering'
      : ago;
}

String _ago(Duration age) =>
    '${formatSessionDuration(age.isNegative ? Duration.zero : age)} ago';

/// A way in is named by list place and protocol, never by server name or
/// address.
DiagnosticsSection _fallback(DiagnosticsInput input) {
  final chain = input.fallback;
  return DiagnosticsSection(DiagnosticsTopic.fallback, [
    diagnosticsRow('Chain', _onOff(input.fallbackEnabled)),
    diagnosticsRow('Outcome', _outcome(chain)),
    if (chain.refetch case final refetch?)
      diagnosticsRow('Subscription', _refetch(refetch)),
    diagnosticsRow('Ways in', _count(chain.total)),
    diagnosticsRow('Handshake limit', _limit(input.threshold)),
    diagnosticsRow('Last worked', switch (input.lastGood) {
      final ConnectionVariant variant => _wayIn(variant, input.servers),
      null => 'nothing yet',
    }),
    for (final (index, tried) in chain.tried.indexed)
      '  ${index + 1}  ${_wayIn(tried.variant, input.servers).padRight(26)}'
          '${_failure(tried.failure)}',
    if (input.failureLook case (:final variant, :final layers)) ...[
      diagnosticsRow('Looked at', _wayIn(variant, input.servers)),
      for (final MapEntry(:key, :value) in layers.facts.entries)
        '  ${diagnosticsRow(key, value)}',
    ],
  ]);
}

DiagnosticsSection _networkCheck(DiagnosticsInput input) =>
    switch (input.networkCheck) {
      final NetworkCheck check => DiagnosticsSection(
        DiagnosticsTopic.networkCheck,
        check.lines,
      ),
      null => const DiagnosticsSection.absent(
        DiagnosticsTopic.networkCheck,
        'not run since the application started',
      ),
    };

DiagnosticsSection _serverSpeed(DiagnosticsInput input) =>
    switch (input.serverSpeed) {
      final ServerSpeedRun run => DiagnosticsSection(
        DiagnosticsTopic.serverSpeed,
        run.lines,
      ),
      null => const DiagnosticsSection.absent(
        DiagnosticsTopic.serverSpeed,
        'not run since the application started',
      ),
    };

String _outcome(FallbackState chain) => switch (chain.phase) {
  FallbackPhase.idle => 'no chain has run since the application started',
  FallbackPhase.picking => "measuring the subscription's servers first",
  FallbackPhase.trying =>
    'running, on way in ${chain.position} of ${chain.total}',
  FallbackPhase.waiting =>
    'waiting before way in ${chain.position} of ${chain.total}',
  FallbackPhase.offline => 'held: the device has no internet',
  FallbackPhase.exhausted => 'none of ${chain.total} ways in held',
};

String _refetch(SubscriptionRefetch refetch) => switch (refetch) {
  SubscriptionRefetch.asking => 'asked again, no answer yet',
  SubscriptionRefetch.nothingNew => 'asked again, no new servers came',
  SubscriptionRefetch.failed => 'asked again, the update failed',
};

String _failure(VariantFailure failure) => switch (failure) {
  VariantFailure.noHandshake => 'no handshake completed',
  VariantFailure.noAnswer => 'nothing came back',
  VariantFailure.refused => 'refused, or fell before it could be judged',
  VariantFailure.flapped => 'came up and fell again too quickly',
  VariantFailure.frozen => 'froze past the first kilobytes',
  VariantFailure.skipped => 'skipped by hand',
};

String _limit(HandshakeThreshold threshold) {
  final measured = threshold.rises.length;
  final limit = formatSessionDuration(threshold.value);
  if (measured == 0) return '$limit, nothing measured yet';
  return '$limit, from $measured ${measured == 1 ? 'session' : 'sessions'}';
}

String _chain(DiagnosticsInput input, MultihopExit exit) {
  final entry = input.activeServer?.defaultContainer;
  final from = _place(input.servers, input.activeServer?.id);
  final to = _place(input.servers, exit.serverId);
  final entryProtocol = entry?.container?.protocol.wireName ?? 'unknown';
  final exitProtocol =
      DockerContainer.fromWireName(exit.container)?.protocol.wireName ??
      'unknown';
  return 'entry $from ($entryProtocol) -> exit $to ($exitProtocol)';
}

String _place(List<Server> servers, String? id) {
  final index = servers.indexWhere((server) => server.id == id);
  return index < 0 ? 'a server that is gone' : '#${index + 1}';
}

String _wayIn(ConnectionVariant variant, List<Server> servers) {
  final place = _serverPlace(servers, variant.serverId);
  final protocol = DockerContainer.fromWireName(variant.containerName)
      ?.protocol;
  final cut = variant.cutHandshake ? ', handshake cut' : '';
  final second = variant.secondSet ? ', second set' : '';
  final entrance = variant.entrance == XrayEntrance.main
      ? ''
      : ', ${variant.entrance.name}';
  final spare = variant.viaSpareEntry ? ', spare entry' : '';
  return '$place, ${protocol?.wireName ?? 'unknown'}$cut$second$entrance$spare';
}

String _serverPlace(List<Server> servers, String id) {
  final index = servers.indexWhere((server) => server.id == id);
  return index < 0 ? 'a server that is gone' : 'server ${index + 1}';
}

/// Kept by the native side whether or not the log is, since a record names no
/// address, name or key. A server is its place in the list, as a way in is.
DiagnosticsSection _sessions(DiagnosticsInput input) {
  final sessions = input.platform.sessions;
  if (sessions == null) {
    return DiagnosticsSection.absent(
      DiagnosticsTopic.sessions,
      !input.platform.answered
          ? input.platformAbsence
          : input.onDesktop
          ? 'not kept by this service'
          : 'no tunnel process is running to keep them',
    );
  }
  if (sessions.isEmpty) {
    return DiagnosticsSection(DiagnosticsTopic.sessions, [
      'none since the ${_platformName(input).toLowerCase()} started',
    ]);
  }
  return DiagnosticsSection(DiagnosticsTopic.sessions, [
    for (final session in sessions) ...[
      _session(session, input.servers),
      if (session.stages.isNotEmpty) '  ${_stages(session)}',
    ],
  ]);
}

String _stages(PlatformSession session) => [
  for (final (:name, :after) in session.stages)
    '${switch (name) {
      'network' => 'network there',
      'resolved' => 'server address known',
      'interface' => 'interface up',
      'answered' => 'first answer',
      _ => name,
    }} at ${(after.inMilliseconds / 1000).toStringAsFixed(3)} s',
].join(', ');

String _session(PlatformSession session, List<Server> servers) {
  final id = session.serverId;
  final protocol =
      DockerContainer.fromWireName(session.container ?? '')
          ?.protocol
          .wireName ??
      session.protocol ??
      'unknown';
  final server = id == null
      ? 'not raised by a window'
      : _serverPlace(servers, id);
  return '${diagnosticsStamp(session.startedAt)}  '
      '${'$server, $protocol'.padRight(27)}  '
      '${formatSessionDuration(session.duration)}  '
      '${session.receivedBytes} in, ${session.sentBytes} out  '
      '${_sessionEnd(session)}';
}

String _sessionEnd(PlatformSession session) {
  final end = session.end;
  if (end == null) return session.connected ? 'running' : 'coming up';
  final why = switch (end) {
    'stopped' => 'stopped by a client',
    'switched' => 'stopped for another server',
    'lowered' => 'lowered by a client to raise again',
    'paused' => 'paused',
    'rule' => 'lowered by a network rule',
    'portal' => 'lowered for a sign-in page',
    'restarted' => 'raised again by the service',
    'moved' => "moved to the network's own server",
    'spare' => 'left for the spare way into the same server',
    'handedOver' => 'handed to another engine process',
    'revoked' => 'taken away by the system',
    'shutdown' => 'its process went away',
    'failed' => 'failed: ${_failedSession(session)}',
    'dropped' => 'went down with no reason given',
    _ => end,
  };
  return session.connected ? why : '$why, never came up';
}

String _failedSession(PlatformSession session) => [
  [
    session.failure ?? 'unknown',
    if (session.failureStage case final String stage) 'at $stage',
  ].join(' '),
  if (session.systemError case final int number) 'system error $number',
  if (session.engineExit case final int number) 'engine exit $number',
].join(', ');

DiagnosticsSection _killSwitch(DiagnosticsInput input) => DiagnosticsSection(
  DiagnosticsTopic.killSwitch,
  _withPlatform(input, DiagnosticsTopic.killSwitch, [
    diagnosticsRow('Mode', input.policy.killSwitch.name),
    diagnosticsRow(
      'Allowed DNS',
      _count(input.policy.allowedDnsServers.length),
    ),
  ]),
);

DiagnosticsSection _dns(DiagnosticsInput input) => DiagnosticsSection(
  DiagnosticsTopic.dns,
  _withPlatform(input, DiagnosticsTopic.dns, [
    diagnosticsRow('Primary', input.policy.primaryDns ?? _fromServer),
    diagnosticsRow('Secondary', input.policy.secondaryDns ?? _fromServer),
    diagnosticsRow('Transport', input.policy.dnsTransport.name),
    if (input.onDesktop)
      diagnosticsRow('Network DNS', input.policy.systemDns ? 'on' : 'off'),
  ]),
);

DiagnosticsSection _splitTunnel(DiagnosticsInput input) {
  final applications = input.policy.appsFor(onDesktop: input.onDesktop);
  return DiagnosticsSection(
    DiagnosticsTopic.splitTunnel,
    _withPlatform(input, DiagnosticsTopic.splitTunnel, [
      diagnosticsRow('Applications', _onOff(input.policy.appsEnabled)),
      diagnosticsRow('Mode', input.policy.appsMode.name),
      diagnosticsRow('Chosen here', _count(applications.length)),
      ..._refusals(input),
    ]),
  );
}

/// Android counts by app, and a package never enters the snapshot: an app is
/// its place in the list, `#1` the first ticked. The desktop's half is the
/// service's.
List<String> _refusals(DiagnosticsInput input) {
  if (input.onDesktop) return const [];
  final blocked = [
    for (final (index, package) in input.policy.blockedAppPackages.indexed)
      '#${index + 1} ${input.sample.appBlockRefused[package] ?? 0}',
  ];
  return [
    if (blocked.isNotEmpty)
      diagnosticsRow('Blocked apps', '${blocked.join(', ')} refused'),
    if (input.policy.strictSplitTunnel &&
        input.policy.appListActs(onDesktop: false))
      diagnosticsRow(
        'Strict split',
        '${input.sample.strictSplitRefused} refused',
      ),
  ];
}

DiagnosticsSection _network(DiagnosticsInput input) => DiagnosticsSection(
  DiagnosticsTopic.network,
  _withPlatform(input, DiagnosticsTopic.network, [
    diagnosticsRow('Local network', _onOff(input.bypassLocalNetwork)),
    diagnosticsRow(
      'Local networks named',
      _count(input.policy.extraLocalNetworks.length),
    ),
    diagnosticsRow(
      'Local networks through the VPN',
      _count(input.policy.localNetworksInTunnel.length),
    ),
    diagnosticsRow('IPv6', input.ipv6.name),
  ]),
);

/// Counts only, never a rule's value: the snapshot is meant to be shareable.
DiagnosticsSection _policy(DiagnosticsInput input) {
  final policy = input.policy;
  final active = policy.rulesInForce;
  final key =
      input.activeServer?.defaultContainer?.keyBoundRules ??
      KeyBoundRules.empty;
  final directions = <RuleDirection, int>{};
  final kinds = <RuleKind, int>{};
  for (final rule in active) {
    directions[rule.direction] = (directions[rule.direction] ?? 0) + 1;
    kinds[rule.kind] = (kinds[rule.kind] ?? 0) + 1;
  }

  return DiagnosticsSection(DiagnosticsTopic.policy, [
    diagnosticsRow('Rules', _onOff(policy.rulesEnabled)),
    diagnosticsRow('Default', policy.defaultDirection.name),
    diagnosticsRow('Domain strategy', policy.domainStrategy?.name ?? _unset),
    diagnosticsRow('Stand-in names', _standIns(input, active)),
    diagnosticsRow('Rules acting', _count(active.length)),
    diagnosticsRow('Rules total', _count(policy.rules.length)),
    diagnosticsRow('By direction', _tally(RuleDirection.values, directions)),
    diagnosticsRow('By kind', _tally(RuleKind.values, kinds)),
    diagnosticsRow('Groups', _count(policy.groups.length)),
    diagnosticsRow(
      'Groups off',
      _count(policy.groups.where((group) => !group.enabled).length),
    ),
    diagnosticsRow('Key rules', _count(key.rules.length)),
    diagnosticsRow('Key apps', _count(key.apps.length)),
  ]);
}

/// What the bypass is set to, acting or not. Names are counted, never listed.
@immutable
final class DpiDiagnostics {
  const DpiDiagnostics({
    this.enabled = false,
    this.strategy = DpiStrategy.none,
    this.bypassEverything = false,
    this.services = const <DpiService>{},
    this.telegramRelay = false,
    this.autoLearn = false,
    this.learnedNames = 0,
    this.learnedElsewhere = 0,
    this.climb = false,
    this.manualNames = 0,
    this.engine,
    this.engineArguments = 0,
    this.climbMarks = const [],
  });

  final bool enabled;
  final DpiStrategy strategy;
  final bool bypassEverything;
  final Set<DpiService> services;
  final bool telegramRelay;
  final bool autoLearn;
  final int learnedNames;

  /// Of [learnedNames], those that climbed on another network than this one.
  final int learnedElsewhere;
  final bool climb;
  final int manualNames;

  /// Null where no service holds a component.
  final DpiEngineStatus? engine;
  final int engineArguments;

  /// The climb as the router marks it, rung by rung: what a stage's mark is.
  final List<({String mark, DpiStrategy strategy})> climbMarks;
}

/// Services act under a server session too, taking their names past the
/// tunnel, so read this before blaming the tunnel for them.
DiagnosticsSection _dpi(DiagnosticsInput input) {
  final DiagnosticsInput(:dpi, :sample) = input;
  final engine = dpi.engine;
  return DiagnosticsSection(DiagnosticsTopic.dpi, [
    diagnosticsRow('Bypass', _onOff(dpi.enabled)),
    diagnosticsRow('Strategy', _strategyName(dpi.strategy)),
    diagnosticsRow('Everything', _onOff(dpi.bypassEverything)),
    diagnosticsRow(
      'Services',
      _tally2([
        for (final service in DpiService.values)
          if (dpi.services.contains(service)) service.name,
      ]),
    ),
    diagnosticsRow('Telegram relay', _onOff(dpi.telegramRelay)),
    diagnosticsRow('Learning', _onOff(dpi.autoLearn)),
    diagnosticsRow(
      'Learned names',
      dpi.learnedElsewhere == 0
          ? _count(dpi.learnedNames)
          : '${dpi.learnedNames}, ${dpi.learnedElsewhere} on another network',
    ),
    diagnosticsRow('Climb', _onOff(dpi.climb)),
    diagnosticsRow('Manual names', _count(dpi.manualNames)),
    if (sample.dpiTreated > 0)
      diagnosticsRow(
        'Handshakes',
        '${sample.dpiTreated} treated, ${sample.dpiShort} short of the strategy'
            '${sample.dpiLastShort.isEmpty ? '' : ', last: ${sample.dpiLastShort}'}',
      ),
    for (final stage in sample.dpiStages)
      diagnosticsRow('Stage', _dpiStage(stage, dpi.climbMarks)),
    if (dpi.enabled && sample.dpiStages.isEmpty)
      if (_silentStageEngine(input) case final String engine)
        diagnosticsRow('Stages', 'not reported by $engine'),
    if (!sample.pastTunnelFailures.isEmpty)
      diagnosticsRow('Failed flows', _pastFailures(sample.pastTunnelFailures)),
    if (engine != null) ...[
      diagnosticsRow('Component', _component(engine)),
      diagnosticsRow('Own arguments', _count(dpi.engineArguments)),
    ],
  ]);
}

/// The service, whose zapret2 counts no stages. On Android the router's engine
/// counts them under every protocol.
String? _silentStageEngine(DiagnosticsInput input) =>
    input.onDesktop ? 'the service' : null;

/// A rung's mark read as the set it stands for, so a snapshot names it.
String _stageMark(
  String mark,
  List<({String mark, DpiStrategy strategy})> climb,
) {
  final rung = climb.indexWhere((one) => one.mark == mark);
  if (rung < 0) return mark;
  return '${_strategyName(climb[rung].strategy)} on rung ${rung + 1}';
}

String _dpiStage(
  DpiStage stage,
  List<({String mark, DpiStrategy strategy})> climb,
) {
  final reasons = stage.short.keys.toList()..sort();
  final short = reasons.isEmpty
      ? '0 short'
      : '${stage.shortTotal} short '
            '(${reasons.map((reason) => '$reason ${stage.short[reason]}').join(', ')})';
  return '${stage.engine} ${stage.path} ${_stageMark(stage.mark, climb)}: '
      '${stage.decided} decided, ${stage.unopened} unopened, '
      '${stage.treated} treated, $short, '
      '${stage.answered} answered, ${stage.silent} silent, '
      '${stage.reset} reset, ${stage.frozen} frozen, '
      '${stage.injected} injected';
}

String _pastFailures(PastTunnelFailures failures) =>
    '${failures.unopened} never opened, '
    '${failures.reset} closed unanswered, '
    '${failures.silent} silent, '
    '${failures.frozen} frozen, '
    '${failures.injected} answered by another';

String _strategyName(DpiStrategy strategy) {
  if (strategy.isEmpty) return _none;
  return DpiPreset.of(strategy)?.name ?? 'custom';
}

String _component(DpiEngineStatus engine) {
  final failure = engine.failure;
  final state = engine.version.isEmpty
      ? engine.component.name
      : '${engine.component.name} ${engine.version}';
  return failure == null
      ? state
      : '$state, last action failed: ${failure.reason.name}';
}

/// How many name rules an XRay session answers out of its pool of stand-in
/// addresses: every name rule, when the rules act at all.
String _standIns(DiagnosticsInput input, List<TrafficRule> active) {
  final xray =
      input.activeServer?.defaultContainer?.protocolConfig
          is XrayProtocolConfig;
  final names = active
      .where((rule) => rule.kind != RuleKind.ip && rule.kind != RuleKind.geoip)
      .length;
  if (!xray || names == 0) return 'off';
  return _count(names);
}

/// The service keeps its own copy, so its digests are asked, not assumed.
DiagnosticsSection _geo(DiagnosticsInput input) {
  final tables = input.geoTables;
  if (tables == null) {
    return DiagnosticsSection(DiagnosticsTopic.geo, [
      diagnosticsRow('Tables', 'none downloaded'),
      diagnosticsRow('Chosen', _tally2(input.geoChosen)),
      diagnosticsRow('Rules name', _tally2(_named(input))),
    ]);
  }

  final sets = tables.sets;
  final awaited = <String>[
    for (final code in <String>{...input.geoChosen, ...input.geoCountriesInUse})
      if (!sets.knowsCountry(code)) code,
  ]..sort();
  final uncut = <String>[
    for (final code in input.geoCategoriesInUse)
      if (sets.knowsCategory(code) && !sets.carriesCategory(code)) code,
  ]..sort();

  return DiagnosticsSection(DiagnosticsTopic.geo, [
    diagnosticsRow('Downloaded', diagnosticsStamp(tables.downloadedAt)),
    diagnosticsRow(
      'Releases',
      '${tables.geoipRelease} geoip, ${tables.geositeRelease} geosite',
    ),
    diagnosticsRow(
      'Digests',
      '${_short(tables.geoipDigest)} geoip, '
          '${_short(tables.geositeDigest)} geosite, '
          '${_short(tables.archiveDigest)} archive',
    ),
    diagnosticsRow(
      'Bytes',
      '${tables.geoipBytes} geoip, ${tables.geositeBytes} geosite, '
          '${tables.archiveBytes} archive',
    ),
    diagnosticsRow(
      'Countries',
      '${sets.countries.length} of ${sets.availableCountries.length} offered',
    ),
    diagnosticsRow(
      'Categories',
      '${sets.carriedCategories.length} of ${sets.categories.length} offered',
    ),
    diagnosticsRow('Chosen', _tally2(input.geoChosen)),
    diagnosticsRow('Rules name', _tally2(_named(input))),
    diagnosticsRow('Awaiting a download', _tally2(awaited)),
    diagnosticsRow('Awaiting a rebuild', _tally2(uncut)),
    diagnosticsRow('Service holds', switch (input.geoInService) {
      final held? =>
        '${_short(held.geoip)} geoip, ${_short(held.geosite)} geosite',
      null => input.onDesktop ? 'nothing, or it did not answer' : _notHere,
    }),
    diagnosticsRow('Background update', switch (input.geoBackground) {
      null => 'off',
      (:final checkedAt, :final attemptedAt, :final failure) =>
        'checked ${checkedAt == null ? _none : diagnosticsStamp(checkedAt)}, '
            'tried ${attemptedAt == null ? _none : diagnosticsStamp(attemptedAt)}'
            '${failure == null ? '' : ', failed: $failure'}',
    }),
  ]);
}

List<String> _named(DiagnosticsInput input) => <String>[
  for (final code in input.geoCountriesInUse) 'geoip:$code',
  for (final code in input.geoCategoriesInUse) 'geosite:$code',
]..sort();

String _tally2(List<String> codes) => codes.isEmpty ? _none : codes.join(', ');

String _short(String digest) =>
    digest.length <= 16 ? digest : digest.substring(0, 16);

/// No address, name, key or key fingerprint, servers by list place only.
DiagnosticsSection _servers(DiagnosticsInput input) {
  final protocols = <VpnProtocol, int>{};
  for (final server in input.servers) {
    for (final container in server.tunnelContainers) {
      final protocol = container.container?.protocol;
      if (protocol == null) continue;
      protocols[protocol] = (protocols[protocol] ?? 0) + 1;
    }
  }
  final active = input.activeServer?.defaultContainer?.container?.protocol;

  final access = <ServerAccessKeyState, int>{};
  for (final server in input.servers) {
    if (server.credentials == null) continue;
    final state = accessKeyStateOf(server);
    access[state] = (access[state] ?? 0) + 1;
  }

  return DiagnosticsSection(DiagnosticsTopic.servers, [
    diagnosticsRow('Servers', _count(input.servers.length)),
    diagnosticsRow('Containers', _tally(VpnProtocol.values, protocols)),
    diagnosticsRow('Active protocol', active?.wireName ?? _none),
    diagnosticsRow('Unusable', _count(_unusable(input.servers))),
    diagnosticsRow('SSH access', _tally(ServerAccessKeyState.values, access)),
    for (final (index, server) in input.servers.indexed)
      '  #${index + 1}  ${_opens(server)}',
  ]);
}

String _opens(Server server) => server.credentials == null
    ? 'no SSH access'
    : accessKeyStateOf(server).plainly;

int _unusable(List<Server> servers) {
  var count = 0;
  for (final server in servers) {
    for (final container in server.tunnelContainers) {
      if (!container.isConnectable) count++;
    }
  }
  return count;
}

/// Unexpected failures only, not a down network or a wrong password.
DiagnosticsSection _failures(DiagnosticsInput input) =>
    DiagnosticsSection(DiagnosticsTopic.failures, [
      ...diagnosticsFailureBlock('Application', input.unexpectedFailureCount, [
        for (final failure in input.unexpectedFailures)
          diagnosticsFailureRow(failure.at, failure.scope, failure.failure),
      ]),
      '',
      if (input.platform.has(DiagnosticsTopic.failures))
        ...input.platform.lines(DiagnosticsTopic.failures)
      else
        '${_failuresSource(input)}: ${_missing(input)}',
    ]);

/// On Android the failures come from the app's native half, not the engine
/// processes, which write theirs into the shared log.
String _failuresSource(DiagnosticsInput input) =>
    input.onDesktop ? 'Service' : 'Android';

String _platformName(DiagnosticsInput input) =>
    input.onDesktop ? 'Service' : 'Tunnel';

/// Logs arrive already redacted by their writers.
DiagnosticsSection _crashes(DiagnosticsInput input) {
  final manual = input.manualInstalls;
  return DiagnosticsSection(
    DiagnosticsTopic.crashes,
    _withPlatform(input, DiagnosticsTopic.crashes, [
      if (manual != null) ...[
        diagnosticsRow(
          'Setups by hand',
          manual.isEmpty ? 'none' : '${manual.length} kept',
        ),
        for (final run in manual) diagnosticsInstallRow(run),
      ],
    ]),
  );
}

DiagnosticsSection _logs(DiagnosticsInput input) {
  final app = _lines(input.appLog);
  final platformName = _platformName(input);
  final platform = input.platformLogs;
  final own = _lines(platform?.own ?? '');
  final system = input.onDesktop
      ? null
      : _trimBursts(_lines(platform?.system ?? ''));
  final kept = input.loggingEnabled ? 'empty' : 'not kept, logging is off';
  final handedOver = platform == null ? 'could not be read' : kept;
  final allowed = _allowances([
    app.length,
    own.length,
    ?system?.length,
  ], _diagnosticsLogBudget);

  return DiagnosticsSection(DiagnosticsTopic.logs, [
    diagnosticsRow('Logging', switch (input.loggingSince) {
      final since? when input.loggingEnabled =>
        'on since ${diagnosticsStamp(since)}',
      _ => _onOff(input.loggingEnabled),
    }),
    ..._log('Application', app, allowed[0], absence: kept),
    ..._aroundLastWarning(platformName, own, app, shown: allowed[1]),
    ..._log(
      platformName,
      own,
      allowed[1],
      absence: handedOver,
      cutOlder: platform?.cutOlder ?? false,
    ),
    if (system != null)
      ..._log('System', system, allowed[2], absence: handedOver),
  ]);
}

/// The tail is written after the trouble it would explain, so the platform's
/// lines around the application's last warning ride beside it.
const Duration _windowBefore = Duration(minutes: 3);
const Duration _windowAfter = Duration(minutes: 1);
const int _windowBudget = 150;

final RegExp _appWarning = RegExp(
  r'^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}) \[(?:warning|error)\]',
);

/// The service's `2006-01-02 15:04:05.000` and Android's `01-02 15:04:05.000Z`,
/// both UTC.
final RegExp _platformStamp = RegExp(
  r'^(?:(\d{4})-)?(\d\d)-(\d\d) (\d\d):(\d\d):(\d\d)\.(\d{3})Z? ',
);

List<String> _aroundLastWarning(
  String name,
  List<String> lines,
  List<String> appLines, {
  required int shown,
}) {
  final warned = appLines.reversed
      .map((line) => _appWarning.firstMatch(line)?.group(1))
      .nonNulls
      .firstOrNull;
  if (warned == null || lines.isEmpty) return const [];
  final moment = DateTime.parse('${warned}Z');
  final from = moment.subtract(_windowBefore);
  final to = moment.add(_windowAfter);

  int? first;
  int? last;
  int? at;
  DateTime? stamp;
  for (final (index, line) in lines.indexed) {
    // A line with no stamp of its own continues the one above it.
    stamp = _platformStampOf(line, moment) ?? stamp;
    if (stamp == null || stamp.isBefore(from)) continue;
    if (stamp.isAfter(to)) break;
    first ??= index;
    last = index;
    if (!stamp.isBefore(moment)) at ??= index;
  }
  final tailFrom = lines.length - (shown < lines.length ? shown : lines.length);
  if (first == null || last == null) {
    return ['', '$name log: nothing from around the warning at $warned'];
  }
  if (first >= tailFrom) return const [];

  var start = first;
  var end = last < tailFrom ? last : tailFrom - 1;
  if (end - start + 1 > _windowBudget) {
    start = ((at ?? end) - _windowBudget * 3 ~/ 4).clamp(
      first,
      end - _windowBudget + 1,
    );
    end = start + _windowBudget - 1;
  }
  final window = lines.sublist(start, end + 1);
  return [
    '',
    '$name log around the warning at $warned, ${_plural(window.length)}',
    ...window,
  ];
}

/// Android writes no year, so the warning's lends one, a year back across New
/// Year's Eve.
DateTime? _platformStampOf(String line, DateTime moment) {
  final match = _platformStamp.firstMatch(line);
  if (match == null) return null;
  int part(int group) => int.parse(match.group(group) ?? '0');
  DateTime at(int year) =>
      DateTime.utc(year, part(2), part(3), part(4), part(5), part(6), part(7));
  if (match.group(1) != null) return at(part(1));
  final stamp = at(moment.year);
  return stamp.difference(moment).inDays > 180 ? at(moment.year - 1) : stamp;
}

/// Equal shares, with whatever a shorter log leaves handed to the rest.
List<int> _allowances(List<int> lengths, int budget) {
  final allowed = List<int>.filled(lengths.length, 0);
  var left = budget;
  var wanting = lengths.length;
  while (wanting > 0) {
    final share = left ~/ wanting;
    if (share == 0) break;
    var given = 0;
    var still = 0;
    for (var index = 0; index < lengths.length; index++) {
      final wanted = lengths[index] - allowed[index];
      if (wanted <= 0) continue;
      final take = wanted < share ? wanted : share;
      allowed[index] += take;
      given += take;
      if (wanted > take) still++;
    }
    if (given == 0) break;
    left -= given;
    wanting = still;
  }
  return allowed;
}

/// A run of one message, told apart by what follows the stamp, keeps its last
/// line, which dates where the run ended, marked with how many it stands for.
List<String> _lines(String text) {
  final folded = <String>[];
  String? previous;
  var repeats = 0;
  void closeRun() {
    if (repeats > 1) folded.last = '${folded.last} x$repeats';
  }

  for (final line in text.split('\n')) {
    if (line.trim().isEmpty) continue;
    final message = line.substring(_platformStamp.firstMatch(line)?.end ?? 0);
    if (message == previous) {
      folded.last = line;
      repeats++;
      continue;
    }
    closeRun();
    folded.add(line);
    previous = message;
    repeats = 1;
  }
  closeRun();
  return folded;
}

const int _burstLimit = 20;
const int _burstHead = 10;
const int _burstTail = 5;

final RegExp _logcatWarning = RegExp(
  r'^(\d\d-\d\d \d\d:\d\d:\d\d\.\d{3})\s+(\d+)\s+(\d+) W (.+?): ',
);

/// A vendor's dump arrives as one burst of warnings from one thread in one
/// millisecond. Errors stay whole, since a crash's stack trace is such a burst.
List<String> _trimBursts(List<String> lines) {
  final kept = <String>[];
  var start = 0;
  while (start < lines.length) {
    final burst = _burstOf(lines[start]);
    var end = start + 1;
    if (burst != null) {
      while (end < lines.length && _burstOf(lines[end]) == burst) {
        end++;
      }
    }
    final run = lines.sublist(start, end);
    if (burst != null && run.length > _burstLimit) {
      final leftOut = run.length - _burstHead - _burstTail;
      kept
        ..addAll(run.take(_burstHead))
        ..add('… $leftOut lines of ${burst.tag} left out')
        ..addAll(run.skip(run.length - _burstTail));
    } else {
      kept.addAll(run);
    }
    start = end;
  }
  return kept;
}

({String moment, String process, String thread, String tag})? _burstOf(
  String line,
) {
  final match = _logcatWarning.firstMatch(line);
  if (match == null) return null;
  return (
    moment: match.group(1) ?? '',
    process: match.group(2) ?? '',
    thread: match.group(3) ?? '',
    tag: match.group(4) ?? '',
  );
}

List<String> _log(
  String name,
  List<String> lines,
  int allowed, {
  required String absence,
  bool cutOlder = false,
}) {
  if (lines.isEmpty) return ['', '$name log: $absence'];
  final tail = lines.length <= allowed
      ? lines
      : lines.sublist(lines.length - allowed);
  final heading = tail.length == lines.length
      ? '$name log, ${_plural(lines.length)}'
      : '$name log, last ${tail.length} of ${_plural(lines.length)}';
  final cut = cutOlder ? ', older ones dropped for the size limit' : '';
  return ['', '$heading$cut', ...tail];
}

String _plural(int lines) => lines == 1 ? '1 line' : '$lines lines';

String _tally<T extends Enum>(List<T> order, Map<T, int> counts) {
  final parts = [
    for (final value in order)
      if (counts[value] case final int count when count > 0)
        '${value.name} $count',
  ];
  return parts.isEmpty ? _none : parts.join(', ');
}

String _count(int value) => value == 0 ? _none : '$value';

String _onOff(bool value) => value ? 'on' : 'off';

const String _none = 'none';
const String _notHere = 'no such thing on this platform';
const String _unset = 'not chosen';
const String _fromServer = 'from the server';
