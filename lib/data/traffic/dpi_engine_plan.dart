import 'dart:math';

import '../../domain/server/port_forwarding.dart';
import '../../domain/traffic/dpi_service.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../domain/traffic/traffic_selector.dart';
import 'dpi_probe_candidates.dart';
import 'dpi_strategy_codec.dart';

/// The block the Windows service reads to run winws2 beside the session,
/// shared with `internal/zapret/plan.go`, change both together.
abstract final class DpiEngineKeys {
  static const String plan = 'dpiEngine';
  static const String profiles = 'profiles';

  /// Profiles ahead of [profiles], each held to its ports. A key of its own, so
  /// an older service leaves their flows alone.
  static const String flows = 'flows';
  static const String content = 'content';
  static const String names = 'names';
  static const String all = 'all';
  static const String excluded = 'excluded';
  static const String strategy = 'strategy';
  static const String arguments = 'arguments';
  static const String match = 'match';
  static const String tcpPorts = 'tcpPorts';
  static const String udpPorts = 'udpPorts';
}

/// Ports winws2 captures for the names written by hand beside 80 and 443,
/// mirrors `validPorts` in `internal/zapret/plan.go`.
typedef DpiEnginePorts = ({List<String> tcp, List<String> udp});

const DpiEnginePorts standardDpiEnginePorts = (tcp: [], udp: []);

const int _portEntriesAtMost = 16;

/// Wider, the capture would become one of all traffic.
const int _widestPortRange = 256;

bool dpiEngineSkipsPortsOf(FlowCondition flow) =>
    flow.ports.any((range) => range.length > _widestPortRange);

/// Separated by commas or white space.
List<String> splitDpiEnginePorts(String text) => [
  for (final part in text.trim().split(RegExp(r'[\s,]+')))
    if (part.isNotEmpty) part,
];

bool dpiEnginePortsFit(List<String> entries) =>
    entries.length <= _portEntriesAtMost && entries.every(_validPortEntry);

bool _validPortEntry(String entry) {
  if (!RegExp(r'^\d{1,5}(-\d{1,5})?$').hasMatch(entry)) return false;
  final bounds = entry.split('-').map(int.parse).toList();
  final first = bounds.first;
  final last = bounds.last;
  return first >= 1 &&
      last <= 65535 &&
      first <= last &&
      last - first < _widestPortRange;
}

/// What winws2 does with [strategy]: records, out-of-band bytes, hop limits of
/// sacrificial segments, delays and the segment size have no packet-level
/// counterpart a hostlist can reach.
DpiStrategy dpiEngineStrategy(DpiStrategy strategy) => DpiStrategy(
  tls: _stream(strategy.tls),
  http: _stream(strategy.http),
  datagram: strategy.datagram?.payload == DpiFake.copyPayload
      ? null
      : strategy.datagram?.copyWith(on: DpiFake.anyDatagram),
  blockQuic: strategy.blockQuic,
);

DpiStream _stream(DpiStream stream) => DpiStream(
  split: stream.split,
  disorder: stream.disorder && stream.split.isNotEmpty,
  fake: stream.fake,
  fakeHops: stream.fakeHops,
  fakeName: stream.fakeName,
  fakeRandomize: stream.fakeRandomize,
);

/// The probe's candidates as winws2 runs them, each once.
final List<DpiStrategy> dpiEngineCandidates = [
  for (final candidate in {
    for (final candidate in dpiProbeCandidates) dpiEngineStrategy(candidate),
  })
    candidate,
];

/// Arguments typed by hand reach a process the service starts as SYSTEM, so
/// the service takes only options inside a profile and only functions that
/// write packets, as `internal/zapret/custom.go` checks.
enum DpiEngineArgumentProblem { character, option, function, functionArgument }

const int _maxArguments = 64;
const int _maxArgumentLength = 512;

const Set<String> _profileOptions = {
  '--payload',
  '--lua-desync',
  '--out-range',
  '--in-range',
  '--filter-l7',
};

const Set<String> _desyncFunctions = {
  'drop',
  'send',
  'pktmod',
  'http_domcase',
  'http_hostcase',
  'http_methodeol',
  'http_unixeol',
  'synack',
  'synack_split',
  'wsize',
  'wssize',
  'tls_client_hello_clone',
  'syndata',
  'rst',
  'fake',
  'multisplit',
  'multidisorder',
  'multidisorder_legacy',
  'hostfakesplit',
  'fakedsplit',
  'fakeddisorder',
  'tcpseg',
  'oob',
  'udplen',
  'dht_dn',
  'circular',
  'repeater',
};

const Set<String> _functionArguments = {
  'fool',
  'ipfrag',
  'hostkey',
  'success_detector',
  'failure_detector',
  'iff',
  'code',
};

/// Separated by white space, which no argument may hold.
List<String> splitDpiEngineArguments(String text) => [
  for (final part in text.trim().split(RegExp(r'\s+')))
    if (part.isNotEmpty) part,
];

/// Null when the service will take [argument].
DpiEngineArgumentProblem? dpiEngineArgumentProblem(String argument) {
  if (argument.length > _maxArgumentLength) {
    return DpiEngineArgumentProblem.character;
  }
  for (final unit in argument.codeUnits) {
    if (unit <= 0x20 || unit > 0x7e || r'''\'"$`'''.codeUnits.contains(unit)) {
      return DpiEngineArgumentProblem.character;
    }
  }
  final equals = argument.indexOf('=');
  if (equals <= 0 || equals == argument.length - 1) {
    return DpiEngineArgumentProblem.option;
  }
  final name = argument.substring(0, equals);
  if (!_profileOptions.contains(name)) return DpiEngineArgumentProblem.option;
  if (name != '--lua-desync') return null;

  final parts = argument.substring(equals + 1).split(':');
  if (!_desyncFunctions.contains(parts.first)) {
    return DpiEngineArgumentProblem.function;
  }
  for (final part in parts.skip(1)) {
    if (_functionArguments.contains(part.split('=').first)) {
      return DpiEngineArgumentProblem.functionArgument;
    }
  }
  return null;
}

bool dpiEngineArgumentsFit(List<String> arguments) =>
    arguments.length <= _maxArguments &&
    arguments.every((argument) => dpiEngineArgumentProblem(argument) == null);

/// Services' names travel as rules of their own, so the routes past the tunnel
/// and the XRay core see them like any other.
TrafficPolicy withDpiServiceRules(
  TrafficPolicy policy,
  Iterable<DpiService> services,
) {
  if (services.isEmpty) return policy;
  final added = [
    for (final service in services) ..._serviceRules(policy, service),
  ];
  final base = policy.underLayer;
  return base.copyWith(rules: [...base.rules, ...added]);
}

/// A rule in force written by hand about the same name wins.
List<TrafficRule> _serviceRules(TrafficPolicy policy, DpiService service) {
  final written = {
    for (final rule in policy.rulesInForce)
      if (rule.flow == null) (rule.kind, rule.value),
  };
  return [
    for (final rule in service.rules)
      if (!written.contains((_kindOf(rule), rule.value)))
        TrafficRule(
          kind: _kindOf(rule),
          value: rule.value,
          direction: RuleDirection.bypassDpi,
        ),
  ];
}

/// Null when winws2 has nothing to do. Matched first to last: the rules held to
/// some flows, names written by hand, services, then the default past the tunnel.
Map<String, Object?>? dpiEnginePlan(
  TrafficPolicy policy, {
  required DpiStrategy strategy,
  required Map<DpiService, DpiStrategy> services,
  required List<String> arguments,
  DpiEnginePorts ports = standardDpiEnginePorts,
}) {
  final direct = {
    for (final selector in policy.selectors)
      if (_leadsSitesDirectly(selector)) selector.id,
  };
  final rules = [
    for (final rule in policy.rulesInForce)
      if (_hasHostlistForm(rule))
        if (rule.direction == RuleDirection.tunnel &&
            direct.contains(rule.selectorId))
          rule.copyWith(direction: RuleDirection.bypass)
        else
          rule,
  ];
  final plain = [
    for (final rule in rules)
      if (rule.flow == null) rule,
  ];
  final way = <String, Object?>{
    if (!dpiEngineStrategy(strategy).isEmpty)
      DpiEngineKeys.strategy: encodeDpiStrategy(dpiEngineStrategy(strategy)),
    if (arguments.isNotEmpty) DpiEngineKeys.arguments: arguments,
  };
  final ownWay = <String, Object?>{
    ...way,
    if (way.isNotEmpty) ...{
      if (ports.tcp.isNotEmpty) DpiEngineKeys.tcpPorts: ports.tcp,
      if (ports.udp.isNotEmpty) DpiEngineKeys.udpPorts: ports.udp,
    },
  };

  final ofServices = {
    for (final service in services.keys)
      service: _serviceRules(policy, service),
  };
  final profiles = _nameProfiles([
    (
      way: const {},
      rules: [
        for (final rule in plain)
          if (rule.direction == RuleDirection.bypass ||
              rule.direction == RuleDirection.bypassDpi && ownWay.isEmpty)
            rule,
      ],
    ),
    (
      way: ownWay,
      rules: [
        if (ownWay.isNotEmpty)
          for (final rule in plain)
            if (rule.direction == RuleDirection.bypassDpi) rule,
      ],
    ),
    for (final MapEntry(key: service, value: strategy) in services.entries)
      (
        way: {
          DpiEngineKeys.strategy: encodeDpiStrategy(
            dpiEngineStrategy(strategy),
          ),
        },
        rules: ofServices[service] ?? const [],
      ),
  ]);
  if (ownWay.isNotEmpty && policy.defaultInForce == RuleDirection.bypassDpi) {
    profiles.add({
      DpiEngineKeys.all: true,
      DpiEngineKeys.excluded: _entries(plain, RuleDirection.bypass),
      ...ownWay,
    });
  }

  final flows = _flowProfiles(
    rules,
    plain: [...plain, for (final rules in ofServices.values) ...rules],
    way: way,
    ports: way.isEmpty ? standardDpiEnginePorts : ports,
  );
  final writes = flows.any((flow) => flow.written);

  final content = [
    for (final MapEntry(key: service, value: strategy) in services.entries)
      for (final match in service.content)
        <String, Object?>{
          DpiEngineKeys.match: match.wire,
          DpiEngineKeys.strategy: encodeDpiStrategy(
            dpiEngineStrategy(strategy),
          ),
        },
  ];
  if (profiles.isEmpty && content.isEmpty && !writes) return null;
  return {
    if (flows.isNotEmpty && (profiles.isNotEmpty || writes))
      DpiEngineKeys.flows: [for (final flow in flows) flow.profile],
    DpiEngineKeys.profiles: profiles,
    if (content.isNotEmpty) DpiEngineKeys.content: content,
  };
}

/// Whether its sites are left out. Those held to applications are not, as a
/// hostlist knows no program.
bool _leadsSitesDirectly(TrafficSelector selector) =>
    selector.enabled &&
    selector.mode == SelectorMode.direct &&
    !(selector.match == SelectorMatch.all && selector.hasApps);

/// Names written one way, an empty one leaving them as they are.
typedef _Written = ({Map<String, Object?> way, List<TrafficRule> rules});

/// The profiles of [groups], each without the more specific names of the others.
/// A name written again inside one left out goes to a further profile.
List<Map<String, Object?>> _nameProfiles(List<_Written> groups) {
  final groupOf = {
    for (final (index, group) in groups.indexed)
      for (final rule in group.rules) (rule.kind, rule.value): index,
  };
  final profiles = <Map<String, Object?>>[];
  for (final (index, group) in groups.indexed) {
    if (group.way.isEmpty) continue;
    final layers = <({List<String> names, List<String> excluded})>[];
    ({List<String> names, List<String> excluded}) layer(int depth) {
      while (layers.length <= depth) {
        layers.add((names: [], excluded: []));
      }
      return layers[depth];
    }

    for (final rule in groups.expand((group) => group.rules)) {
      var depth = 0;
      var inside = false;
      for (final zone in _zonesOver(rule)) {
        final other = groupOf[(RuleKind.zone, zone)];
        if (other == null) continue;
        if (inside && other != index) depth++;
        inside = other == index;
      }
      if (groupOf[(rule.kind, rule.value)] == index) {
        layer(depth).names.add(_entry(rule.kind, rule.value));
      } else if (inside) {
        layer(depth).excluded.add(_entry(rule.kind, rule.value));
      }
    }
    profiles.addAll([
      for (final (:names, :excluded) in layers)
        if (names.isNotEmpty)
          {
            DpiEngineKeys.names: names,
            if (excluded.isNotEmpty) DpiEngineKeys.excluded: excluded,
            ...group.way,
          },
    ]);
  }
  return profiles;
}

Iterable<String> _zonesOver(TrafficRule rule) {
  final labels = rule.value.split('.');
  return [
    for (var from = labels.length - 1; from > 0; from--)
      labels.sublist(from).join('.'),
    if (rule.kind == RuleKind.domain) rule.value,
  ];
}

/// The rules with a condition, most specific first, each held to its own ports.
/// One without the bypass writes nothing, so its flows reach no later profile.
List<({bool written, Map<String, Object?> profile})> _flowProfiles(
  List<TrafficRule> rules, {
  required List<TrafficRule> plain,
  required Map<String, Object?> way,
  required DpiEnginePorts ports,
}) {
  final asWritten = [
    for (final rule in rules)
      if (rule.flow != null && rule.direction.leavesTunnel) rule,
  ];
  final depths = {for (final rule in asWritten) rule.nameSpecificity}.toList()
    ..sort((one, other) => other.compareTo(one));
  final conditioned = [
    for (final depth in depths)
      for (final rule in asWritten)
        if (rule.nameSpecificity == depth) rule,
  ];
  bool written(TrafficRule rule) =>
      way.isNotEmpty && rule.direction == RuleDirection.bypassDpi;

  final asked = [
    for (final rule in conditioned)
      if (written(rule)) ?rule.flow,
  ];
  final tcp = {
    ..._ranges([..._standardTcpPorts, ...ports.tcp]),
    for (final flow in asked) ..._narrowPorts(flow, RuleNetwork.tcp),
  };
  final udp = {
    ..._ranges([..._standardUdpPorts, ...ports.udp]),
    for (final flow in asked) ..._narrowPorts(flow, RuleNetwork.udp),
  };

  final profiles = <({bool written, Map<String, Object?> profile})>[];
  ({bool written, FlowCondition? flow, List<String> names})? open;
  for (final rule in conditioned) {
    final excluded = rule.kind == RuleKind.zone
        ? [
            for (final other in plain)
              if (_isInside(other, rule)) _entry(other.kind, other.value),
          ]
        : const <String>[];
    if (open != null &&
        open.written == written(rule) &&
        open.flow == rule.flow &&
        excluded.isEmpty) {
      open.names.add(_entry(rule.kind, rule.value));
      continue;
    }
    open = null;
    final flow = rule.flow;
    if (flow == null) continue;
    final tcpPorts = _heldPorts(flow, RuleNetwork.tcp, tcp);
    final udpPorts = _heldPorts(flow, RuleNetwork.udp, udp);
    if (tcpPorts.isEmpty && udpPorts.isEmpty) continue;
    final names = [_entry(rule.kind, rule.value)];
    profiles.add((
      written: written(rule),
      profile: {
        DpiEngineKeys.names: names,
        if (excluded.isNotEmpty) DpiEngineKeys.excluded: excluded,
        if (written(rule)) ...way,
        if (tcpPorts.isNotEmpty) DpiEngineKeys.tcpPorts: tcpPorts,
        if (udpPorts.isNotEmpty) DpiEngineKeys.udpPorts: udpPorts,
      },
    ));
    if (excluded.isEmpty) {
      open = (written: written(rule), flow: flow, names: names);
    }
  }
  return profiles;
}

bool _isInside(TrafficRule rule, TrafficRule zone) =>
    rule.value.endsWith('.${zone.value}') ||
    rule.kind == RuleKind.domain && rule.value == zone.value;

/// Mirrors `standardTCPPorts` and `standardUDPPorts` in
/// `internal/zapret/arguments.go`.
const List<String> _standardTcpPorts = ['80', '443'];
const List<String> _standardUdpPorts = ['443'];

Set<PortRange> _ranges(List<String> entries) => {
  for (final entry in entries)
    if (entry.split('-').map(int.parse).toList() case final bounds)
      PortRange(bounds.first, bounds.last),
};

/// The ports of [flow] on [network] narrow enough to widen the capture by.
Iterable<PortRange> _narrowPorts(FlowCondition flow, RuleNetwork network) =>
    flow.network != null && flow.network != network
    ? const []
    : flow.ports.where((range) => range.length <= _widestPortRange);

List<String> _heldPorts(
  FlowCondition flow,
  RuleNetwork network,
  Set<PortRange> captured,
) {
  if (flow.network != null && flow.network != network) return const [];
  final asked = flow.ports.isEmpty
      ? const [PortRange(minimumPort, maximumPort)]
      : flow.ports;
  return {
    for (final range in asked)
      for (final held in captured)
        if (held.overlaps(range))
          '${PortRange(max(held.from, range.from), min(held.to, range.to))}',
  }.toList();
}

/// A pattern has no hostlist form, and addresses and categories are not names.
bool _hasHostlistForm(TrafficRule rule) =>
    rule.kind == RuleKind.domain || rule.kind == RuleKind.zone;

List<String> _entries(List<TrafficRule> rules, RuleDirection direction) => [
  for (final rule in rules)
    if (rule.direction == direction) _entry(rule.kind, rule.value),
];

/// zapret2 takes subdomains with every entry unless it starts with `^`.
String _entry(RuleKind kind, String value) =>
    kind == RuleKind.domain ? '^$value' : value;

RuleKind _kindOf(DpiServiceRule rule) =>
    rule.kind == 'zone' ? RuleKind.zone : RuleKind.domain;
