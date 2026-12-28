import 'package:meta/meta.dart';

import '../../domain/diagnostics/diagnostics_snapshot.dart';
import '../../domain/diagnostics/install_run.dart';
import '../../shared/format/session_duration.dart';
import '../config/json_read.dart';

/// The platform half of a snapshot, already rendered to lines. An absent topic
/// means the platform has no such thing, an empty one means it is idle.
@immutable
final class PlatformDiagnostics {
  const PlatformDiagnostics(this._topics, {this.sessions});

  static const PlatformDiagnostics none = PlatformDiagnostics(
    <DiagnosticsTopic, List<String>>{},
  );

  final Map<DiagnosticsTopic, List<String>> _topics;

  /// Oldest first, still structured: only the client can turn a server id into
  /// a place in its list. Null where the platform keeps none, an older service
  /// among them.
  final List<PlatformSession>? sessions;

  bool get answered => _topics.isNotEmpty;

  bool has(DiagnosticsTopic topic) => _topics.containsKey(topic);

  List<String> lines(DiagnosticsTopic topic) =>
      _topics[topic] ?? const <String>[];
}

/// One session the platform held, with the server named only by the client's
/// own id.
@immutable
final class PlatformSession {
  const PlatformSession({
    required this.startedAt,
    required this.duration,
    this.serverId,
    this.container,
    this.protocol,
    this.connected = false,
    this.receivedBytes = 0,
    this.sentBytes = 0,
    this.stages = const [],
    this.end,
    this.failure,
    this.failureStage,
    this.systemError,
    this.engineExit,
  });

  /// Null where no window raised the session.
  final String? serverId;
  final String? container;
  final String? protocol;

  final DateTime startedAt;

  /// Up to now for the session still running.
  final Duration duration;

  /// Whether the session ever came up.
  final bool connected;

  final int receivedBytes;
  final int sentBytes;

  /// The steps of coming up the platform saw, timed from [startedAt] on a clock
  /// nobody sets. A step missing was not seen, which is not a failure.
  final List<({String name, Duration after})> stages;

  /// The platform's word for why it went down, null while it runs.
  final String? end;

  /// The error reason of a `failed` end.
  final String? failure;

  /// How far a `failed` session got, in the service's closed set of words.
  final String? failureStage;

  /// The OS error number under the failure.
  final int? systemError;

  /// The AmneziaWG tunnel service's own exit code, not an OS number.
  final int? engineExit;
}

/// Mirrors `internal/rpc/protocol.go` of the service field for field.
PlatformDiagnostics parseServiceDiagnostics(Map<String, Object?> answer) {
  final service = readObject(answer, 'service');
  final tunnel = readObject(answer, 'tunnel');
  final killSwitch = readObject(answer, 'killSwitch');
  final dns = readObject(answer, 'dns');
  final split = readObject(answer, 'splitTunnel');
  final network = readObject(answer, 'network');

  return PlatformDiagnostics(<DiagnosticsTopic, List<String>>{
    DiagnosticsTopic.versions: [
      diagnosticsRow('Service', readString(service, 'release') ?? _unknown),
      diagnosticsRow('Protocol', readInt(service, 'protocol') ?? _unknown),
      diagnosticsRow('System', readString(service, 'os') ?? _unknown),
      diagnosticsRow('Machine', readString(service, 'machine') ?? _unknown),
      diagnosticsRow(
        'Service build',
        readString(service, 'architecture') ?? _unknown,
      ),
    ],
    DiagnosticsTopic.service: [
      diagnosticsRow('State', 'running'),
      diagnosticsRow(
        'Start type',
        readString(service, 'startType') ?? _unknown,
      ),
      diagnosticsRow(
        'Uptime',
        _duration(readInt(service, 'uptimeMillis') ?? 0),
      ),
    ],
    DiagnosticsTopic.tunnel: [
      diagnosticsRow('State', readString(tunnel, 'state') ?? _unknown),
      diagnosticsRow('Protocol', readString(tunnel, 'protocol') ?? _none),
      diagnosticsRow(
        'Session',
        _duration(readInt(tunnel, 'sessionMillis') ?? 0),
      ),
      diagnosticsRow('Adapter', readString(tunnel, 'adapter') ?? _none),
      diagnosticsRow('Adapter MTU', readInt(tunnel, 'mtu') ?? _none),
      // The service reads the list only while the adapter exists, an older one sends none.
      if (tunnel.containsKey('adapter') && tunnel.containsKey('wayOut'))
        ..._waysOut(tunnel),
      if (readInt(tunnel, 'handshakes') case final int count)
        diagnosticsRow('Handshakes', _handshakes(count, tunnel)),
      if (readBool(tunnel, 'unsettled') ?? false)
        diagnosticsRow('Gathered', 'across a change of session'),
    ],
    DiagnosticsTopic.killSwitch: [
      diagnosticsRow('Filters', readString(killSwitch, 'state') ?? _unknown),
      diagnosticsRow('Filter count', readInt(killSwitch, 'filters') ?? 0),
      // A strict set holds no session by design.
      diagnosticsRow('Held by', _heldBy(killSwitch)),
      if (readString(killSwitch, 'shortfall') case final String shortfall)
        diagnosticsRow('Short of', _shortfall(shortfall)),
      diagnosticsRow('Let through', readInt(killSwitch, 'permitted') ?? 0),
      if (readInt(killSwitch, 'verifiedAgoMillis') case final int ago)
        diagnosticsRow('Confirmed', '${_duration(ago)} ago'),
      if (readInt(killSwitch, 'unreadChecks') case final int unread)
        diagnosticsRow('Unread checks', unread),
      // An older service sends no object at all.
      if (killSwitch['invisibility'] case final Map<String, Object?> invisible)
        diagnosticsRow('Invisible', _invisibility(invisible)),
      ..._protection(readObjectList(killSwitch, 'history')),
    ],
    // Empty is off, as in the status: an XRay session runs none of the three.
    DiagnosticsTopic.dns: [
      diagnosticsRow('Guard', readString(dns, 'guard') ?? 'off'),
      diagnosticsRow('Name routing', readString(dns, 'nameRouting') ?? 'off'),
      diagnosticsRow('Resolver', readString(dns, 'resolver') ?? 'off'),
      diagnosticsRow('Resolvers', _list(readStringList(dns, 'resolvers'))),
      diagnosticsRow(
        'Transport used',
        readString(dns, 'transport') ?? _unknown,
      ),
      diagnosticsRow('Queries', readInt(dns, 'queries') ?? 0),
      if (readInt(dns, 'spareAnswers') case final int spare)
        diagnosticsRow('By a spare', spare),
      diagnosticsRow(
        'Name routes',
        '${readInt(dns, 'routes') ?? 0} now, '
            '${readInt(dns, 'mostRoutes') ?? 0} at most',
      ),
      diagnosticsRow('Refused names', readInt(dns, 'refusals') ?? 0),
      if (readInt(dns, 'sharedAddresses') case final int shared)
        diagnosticsRow('Shared address', shared),
      diagnosticsRow(
        'Slowest change',
        '${readInt(dns, 'slowestChangeMillis') ?? 0} ms',
      ),
      diagnosticsRow(
        'Unrouted',
        '${readInt(dns, 'unroutedNow') ?? 0} now, '
            '${readInt(dns, 'unrouted') ?? 0} this session',
      ),
    ],
    DiagnosticsTopic.splitTunnel: [
      diagnosticsRow('Driver', _driver(split)),
      diagnosticsRow('Driver mode', readString(split, 'mode') ?? _unknown),
      diagnosticsRow('Chosen', readInt(split, 'chosen') ?? 0),
      diagnosticsRow('Carried', readInt(split, 'tracked') ?? 0),
      // Absent while nothing is blocked, and from an older service.
      if (split['appBlock'] case final Map<String, Object?> block)
        diagnosticsRow('Blocked apps', _appBlock(block)),
    ],
    DiagnosticsTopic.network: _network(network),
    DiagnosticsTopic.failures: _failures(
      'Service',
      readObject(answer, 'failures'),
    ),
    // An older service sends no object at all.
    if (answer['crashes'] case final Map<String, Object?> crashes)
      DiagnosticsTopic.crashes: _crashes(crashes),
  }, sessions: _sessions(answer));
}

/// A list the service sent as null is a record the system does not keep.
List<String> _crashes(Map<String, Object?> crashes) {
  final panics = readObject(crashes, 'panics');
  final stacks = readObject(crashes, 'stacks');
  return [
    if (crashes['programs'] is List) ...[
      diagnosticsRow(
        'Programs',
        _counted(readObjectList(crashes, 'programs').length, 'in 30 days'),
      ),
      for (final crash in readObjectList(crashes, 'programs'))
        _programCrash(crash),
    ],
    diagnosticsRow('Service panics', _panics(panics)),
    diagnosticsRow(
      'Stack dumps',
      _lastOf(readInt(stacks, 'count') ?? 0, readInt(stacks, 'lastMillis')),
    ),
    if (crashes['installs'] is List) ...[
      diagnosticsRow(
        'Service setups',
        _counted(readObjectList(crashes, 'installs').length, 'kept'),
      ),
      for (final install in readObjectList(crashes, 'installs'))
        diagnosticsInstallRow(
          InstallRun(
            started: _utc(readInt(install, 'startedMillis') ?? 0),
            version: readString(install, 'version'),
            action: readString(install, 'action'),
            result: readString(install, 'result'),
            exit: readString(install, 'exit'),
            failedPackage: readString(install, 'failedPackage'),
            error: readString(install, 'error'),
            restart: readString(install, 'restart'),
          ),
        ),
    ],
  ];
}

String _counted(int count, String what) => count == 0 ? _none : '$count $what';

String _programCrash(Map<String, Object?> crash) {
  final program = [
    readString(crash, 'program') ?? _unknown,
    ?readString(crash, 'version'),
  ].join(' ');
  final where = [
    if (readString(crash, 'module') case final String module) 'in $module',
    ?readString(crash, 'exception'),
    if (readString(crash, 'offset') case final String offset) 'at $offset',
  ].join(' ');
  final kind = readString(crash, 'kind') ?? _unknown;
  return '  ${diagnosticsStamp(_utc(readInt(crash, 'atMillis') ?? 0))}  '
      '$kind $program${where.isEmpty ? '' : ' $where'}';
}

String _panics(Map<String, Object?> panics) {
  final count = readInt(panics, 'count') ?? 0;
  if (count == 0) return _none;
  final kind = readString(panics, 'kind') ?? _unknown;
  final function = readString(panics, 'function');
  return '${_lastOf(count, readInt(panics, 'lastMillis'))}: '
      '$kind${function == null ? '' : ' in $function'}';
}

String _lastOf(int count, int? lastMillis) {
  if (count == 0) return _none;
  if (lastMillis == null) return '$count';
  return '$count, the last ${diagnosticsStamp(_utc(lastMillis))}';
}

DateTime _utc(int millis) =>
    DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);

PlatformDiagnostics parseAndroidDiagnostics(Map<String, Object?> answer) {
  final system = readObject(answer, 'system');
  final service = readObject(answer, 'service');
  final tunnel = readObject(answer, 'tunnel');
  final network = readObject(answer, 'network');

  return PlatformDiagnostics(<DiagnosticsTopic, List<String>>{
    DiagnosticsTopic.versions: [
      diagnosticsRow('System', readString(system, 'release') ?? _unknown),
      diagnosticsRow('Device', readString(system, 'device') ?? _unknown),
    ],
    DiagnosticsTopic.service: [
      diagnosticsRow('State', readString(service, 'state') ?? _unknown),
      diagnosticsRow(
        'VPN permission',
        (readBool(service, 'permission') ?? false) ? 'granted' : 'not granted',
      ),
      diagnosticsRow('Tunnel backing', readString(service, 'backing') ?? _none),
    ],
    // System settings readable only by a running service.
    DiagnosticsTopic.killSwitch: [
      diagnosticsRow('Always-on VPN', _tristate(readBool(service, 'alwaysOn'))),
      diagnosticsRow('Lockdown', _tristate(readBool(service, 'lockdown'))),
    ],
    DiagnosticsTopic.tunnel: [
      diagnosticsRow('State', readString(tunnel, 'state') ?? _unknown),
      diagnosticsRow('Protocol', readString(tunnel, 'protocol') ?? _none),
      diagnosticsRow(
        'Session',
        _duration(readInt(tunnel, 'sessionMillis') ?? 0),
      ),
    ],
    DiagnosticsTopic.network: _network(network),
    DiagnosticsTopic.failures: _failures(
      'Android',
      readObject(answer, 'failures'),
    ),
  }, sessions: _sessions(answer));
}

List<PlatformSession>? _sessions(Map<String, Object?> answer) {
  if (answer['sessions'] is! List) return null;
  return [
    for (final entry in readObjectList(answer, 'sessions'))
      PlatformSession(
        serverId: readString(entry, 'serverId'),
        container: readString(entry, 'container'),
        protocol: readString(entry, 'protocol'),
        startedAt: DateTime.fromMillisecondsSinceEpoch(
          readInt(entry, 'startedMillis') ?? 0,
          isUtc: true,
        ),
        duration: Duration(milliseconds: readInt(entry, 'durationMillis') ?? 0),
        connected: readBool(entry, 'connected') ?? false,
        receivedBytes: readInt(entry, 'receivedBytes') ?? 0,
        sentBytes: readInt(entry, 'sentBytes') ?? 0,
        stages: [
          for (final stage in readObjectList(entry, 'stages'))
            if ((readString(stage, 'name'), readInt(stage, 'afterMillis'))
                case (final String name, final int after))
              (name: name, after: Duration(milliseconds: after)),
        ],
        end: readString(entry, 'end'),
        failure: readString(entry, 'failure'),
        failureStage: readString(entry, 'failureStage'),
        systemError: readInt(entry, 'systemError'),
        engineExit: readInt(entry, 'engineExit'),
      ),
  ];
}

List<String> _network(Map<String, Object?> network) {
  final unavailable = readStringList(network, 'unavailable');
  final interfaces = readObjectList(network, 'interfaces');
  final routes = readObjectList(network, 'routes');
  final foreign = readObjectList(network, 'foreignTunnels');

  return <String>[
    diagnosticsRow(
      'Reachability',
      readString(network, 'connectivity') ?? _unknown,
    ),
    if (network.containsKey('foreignTunnels')) ...[
      diagnosticsRow(
        'Other tunnels',
        foreign.isEmpty ? _none : '${foreign.length}',
      ),
      for (final entry in foreign) _foreignTunnel(entry),
      diagnosticsRow(
        'Loopback DNS',
        _list(readStringList(network, 'loopbackResolvers')),
      ),
    ],
    diagnosticsRow(
      'Adapters',
      _tableState(unavailable, 'interfaces', interfaces),
    ),
    for (final entry in interfaces) _adapter(entry),
    diagnosticsRow('Routes', _tableState(unavailable, 'routes', routes)),
    for (final entry in routes) _route(entry),
    // The table above cannot tell the service's leftovers from the user's.
    if (readInt(network, 'routesLeft') case final int left)
      diagnosticsRow('Not taken back', '$left of ours, retried'),
  ];
}

/// Counted from when the platform half came up, not this one.
List<String> _failures(String source, Map<String, Object?> failures) =>
    diagnosticsFailureBlock(source, readInt(failures, 'total') ?? 0, [
      for (final entry in readObjectList(failures, 'kept'))
        diagnosticsFailureRow(
          DateTime.fromMillisecondsSinceEpoch(
            readInt(entry, 'atMillis') ?? 0,
            isUtc: true,
          ),
          readString(entry, 'scope') ?? _unknown,
          readString(entry, 'kind') ?? _unknown,
        ),
    ]);

String _tableState(
  List<String> unavailable,
  String name,
  List<Map<String, Object?>> rows,
) {
  if (unavailable.contains(name)) return _unreadTable;
  if (rows.isEmpty) return 'none';
  return '${rows.length}';
}

String _adapter(Map<String, Object?> entry) {
  final name = readString(entry, 'name') ?? _unknown;
  final index = readInt(entry, 'index');
  final state = readString(entry, 'state') ?? _unknown;
  final mtu = readInt(entry, 'mtu') ?? 0;
  final addresses = readStringList(entry, 'addresses');
  final resolvers = readStringList(entry, 'resolvers');
  final description = readString(entry, 'description');

  final out = StringBuffer('  ')..write(_cell(name, 22));
  if (index != null) out.write(_cell('#$index', 5));
  out
    ..write(_cell(state, 8))
    ..write('mtu ')
    ..write(_cell('$mtu', 6))
    ..write(addresses.isEmpty ? 'no address' : addresses.join(_separator));
  if (resolvers.isNotEmpty) {
    out.write('  dns ');
    out.write(resolvers.join(_separator));
  }
  if (description != null) {
    out.write('  (');
    out.write(description);
    out.write(')');
  }
  return out.toString();
}

String _foreignTunnel(Map<String, Object?> entry) {
  final name = readString(entry, 'name') ?? _unknown;
  final families = readStringList(entry, 'families');
  final description = readString(entry, 'description');

  final out = StringBuffer('  ')
    ..write(_cell(name, 22))
    ..write(families.isEmpty ? _none : families.join(_separator));
  if (description != null) {
    out.write('  (');
    out.write(description);
    out.write(')');
  }
  return out.toString();
}

List<String> _waysOut(Map<String, Object?> tunnel) {
  final ways = readObjectList(tunnel, 'wayOut');
  final unread = readStringList(tunnel, 'wayOutUnread');
  if (ways.isEmpty && unread.isEmpty) {
    return [diagnosticsRow('Way out', _none)];
  }
  return [
    for (final way in ways)
      diagnosticsRow(
        'Way out ${readString(way, 'family') ?? _unknown}',
        '#${readInt(way, 'index') ?? 0} '
            '${readString(way, 'interface') ?? _unknown}, '
            'metric ${readInt(way, 'metric') ?? 0}',
      ),
    for (final family in unread)
      diagnosticsRow('Way out $family', _unreadTable),
  ];
}

String _handshakes(int count, Map<String, Object?> tunnel) {
  final gap = readInt(tunnel, 'handshakeGapMillis');
  if (gap == null) return '$count';
  return '$count, widest gap ${_duration(gap)}';
}

String _route(Map<String, Object?> entry) {
  final gateway = readString(entry, 'nextHop');
  final via = gateway == null ? 'on-link' : 'via $gateway';
  final destination = readString(entry, 'destination') ?? _unknown;
  final adapter = readString(entry, 'interface') ?? _unknown;
  final metric = readInt(entry, 'metric');
  final weight = metric == null ? '' : 'metric $metric';
  return '  ${_cell(destination, 22)}${_cell(via, 20)}'
          '${_cell(adapter, 20)}$weight'
      .trimRight();
}

String _cell(String text, int width) =>
    text.length < width ? text.padRight(width) : '$text ';

String _driver(Map<String, Object?> split) {
  if (readString(split, 'reason') case final String reason) {
    return 'unusable: $reason';
  }
  if (!(readBool(split, 'installed') ?? false)) return 'not installed';
  return (readBool(split, 'active') ?? false)
      ? 'installed, carrying a policy'
      : 'installed, passive';
}

/// Windows counts nothing: WFP keeps no count per filter.
String _appBlock(Map<String, Object?> block) {
  final programs = '${readInt(block, 'programs') ?? 0} programs';
  return switch (readInt(block, 'refusedPackets')) {
    final int refused => '$programs, $refused packets refused',
    null => '$programs, refusals not counted',
  };
}

String _heldBy(Map<String, Object?> killSwitch) {
  if (readBool(killSwitch, 'persistent') ?? false) return 'persistent objects';
  if (readBool(killSwitch, 'session') ?? false) return 'a WFP session';
  return _none;
}

String _invisibility(Map<String, Object?> invisible) {
  if (!(readBool(invisible, 'wanted') ?? false)) return 'not asked';
  final networks = readInt(invisible, 'networks') ?? 0;
  final ports = readInt(invisible, 'ports') ?? 0;
  return switch (readString(invisible, 'state')) {
    'active' =>
      'active, ${readInt(invisible, 'filters') ?? 0} filters, '
          '$networks networks, ${ports == 1 ? '1 port' : '$ports ports'} open',
    'failed' => 'failed: the local network still reaches the machine',
    _ => 'waiting for an adapter',
  };
}

/// How the protection moved. Open means traffic could leave past a tunnel,
/// which is not a word on whether any did.
List<String> _protection(List<Map<String, Object?>> history) => [
  if (history.isNotEmpty) 'Protection:',
  if (history.isNotEmpty && readString(history.first, 'cause') != 'start')
    '  earlier moves are not kept',
  for (final moved in history)
    '  ${diagnosticsStamp(DateTime.fromMillisecondsSinceEpoch(readInt(moved, 'atMillis') ?? 0, isUtc: true))}  '
        '${_protectionOf(moved)}  (${_protectionCause(moved)})',
];

String _protectionOf(Map<String, Object?> moved) {
  final tunnel = readBool(moved, 'tunnel') ?? false;
  final mode = readString(moved, 'mode') ?? _unknown;
  final state = readString(moved, 'state') ?? _unknown;
  return [
    if (readBool(moved, 'held') ?? false)
      'closed between sessions'
    else
      switch (state) {
        'blocking' => tunnel ? 'closed beside the tunnel' : 'closed, no tunnel',
        'tunnel' => 'closed by the tunnel itself',
        'waiting' =>
          tunnel ? 'open until the adapter is known' : 'open, no tunnel',
        'off' => 'open',
        'failed' => 'open, the filters did not go in',
        'switched_off' => 'open, the system switched the filters off',
        'orphaned' => 'closed by filters no mode asks for',
        'kept' => 'closed by filters left standing, the mode unread',
        _ => state,
      },
    if (readBool(moved, 'chosenOnly') ?? false) 'chosen programs only',
    if (readString(moved, 'shortfall') case final String shortfall)
      'short of ${_shortfall(shortfall)}',
    'mode $mode',
  ].join(', ');
}

String _protectionCause(Map<String, Object?> moved) =>
    switch (readString(moved, 'cause')) {
      'start' => 'the service started',
      'chosen' => 'the mode was set',
      'trial' => 'a trial began',
      'trial_over' => 'the trial ended',
      // An older service has one word for both.
      'lifted' => 'opened for a pause or a stop',
      'lifted_for_pause' => 'opened for a pause',
      'lifted_for_stop' => 'opened for a stop',
      'returned' => 'the lifted mode came back',
      'tunnel_up' => 'the tunnel came up',
      'tunnel_down' => 'the tunnel went down',
      'hold' => 'a change of servers',
      'hold_over' => 'the hold ended',
      'checked' => 'a check or a retry',
      final String cause => cause,
      null => _unknown,
    };

String _shortfall(String shortfall) => switch (shortfall) {
  'boot' => 'the boot-time set, retrying',
  'service' => 'persistence, the set goes with the service',
  'outdated' => 'the last change, the set before it blocks',
  'children' => 'what the chosen programs start, retrying',
  'driver' => 'what the chosen programs start, no split tunneling driver',
  _ => shortfall,
};

String _duration(int millis) =>
    formatSessionDuration(Duration(milliseconds: millis));

String _list(List<String> values) =>
    values.isEmpty ? _none : values.join(_separator);

String _tristate(bool? value) => switch (value) {
  true => 'on',
  false => 'off',
  null => 'never observed',
};

const String _separator = ', ';
const String _unknown = 'unknown';
const String _none = 'none';
const String _unreadTable = 'the table could not be read';
