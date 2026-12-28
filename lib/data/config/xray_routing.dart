import 'package:meta/meta.dart';

import '../../core/ip/host_literal.dart';
import '../geo/provider_geo_store.dart';
import '../traffic/local_network_set.dart';
import '../traffic/rule_list_format.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../domain/traffic/traffic_selector.dart';
import '../traffic/rule_translation.dart';
import 'config_keys.dart';
import 'json_read.dart';
import 'xray_balancer.dart';
import 'xray_dpi.dart';
import 'xray_selectors.dart';

/// A rule written here names [proxy] for the session's tunnel, whatever tag the
/// document has for it, see [xrayTunnelOf]. The others are added if absent.
abstract final class XrayTags {
  static const String proxy = xrayProxyTag;
  static const String direct = 'direct';
  static const String block = 'block';

  /// Past the tunnel with the bypass strategy's handshake. Always ours, so it
  /// is replaced.
  static const String directDpi = 'direct-dpi';

  /// Hands a query to the `dns` section.
  static const String dnsOut = 'dns-out';

  /// The session's own inbound, where the document gave it no tag: both
  /// engines keep the first SOCKS inbound and its tag.
  static const String sessionIn = 'amnezia-in';

  /// The entry server's outbound a chained session dials its exit through.
  static const String entry = 'entry';
}

/// One tag per rule's server, so a routing rule can send its queries the way
/// its name's traffic goes, and so they can be found again to be replaced.
const String resolverTagPrefix = 'amnezia-resolver-';

/// Session resolvers. The last of them carries `finalQuery`.
const String upstreamTagPrefix = 'amnezia-upstream-';

/// Answers names some rule is about from [fakeDnsPool].
const String fakeDnsTag = 'amnezia-fakedns';

/// The core's own queries under [TrafficPolicy.tunnelOnlyDns], for the `dns`
/// section that names no tag: every server without one of its own takes it.
const String coreDnsTag = 'amnezia-dns';

/// RFC 2544 benchmarking space: no real destination lives there, and it is
/// inside the interface routes on both platforms. IPv4 only, ruled names get
/// no AAAA.
const String fakeDnsPool = '198.18.0.0/15';
const int _fakeDnsPoolSize = 65535;

const String _dns = 'dns';
const String _servers = 'servers';
const String _routing = 'routing';
const String _rules = 'rules';
const String _sniffing = 'sniffing';
const String _ruleTag = 'ruleTag';
const String _outbounds = 'outbounds';
const String _inbounds = 'inbounds';
const String _tag = 'tag';
const String _balancers = 'balancers';
const String _observatory = 'observatory';
const String _burstObservatory = 'burstObservatory';
const String _protocol = 'protocol';
const String _stats = 'stats';
const String _streamSettings = 'streamSettings';
const String _sockopt = 'sockopt';

/// Makes the entry the exit's dialer, so REALITY is laid on top. xray-core
/// refuses the older `proxySettings` with `transportLayer` since v26.9.8.
const String _dialerProxy = 'dialerProxy';
const String _outboundTag = 'outboundTag';
const String _fakeDns = 'fakedns';

/// `infra/conf/xray.go` spelling: both platforms' sanitizers keep sections by
/// exact name and would drop `fakedns`.
const String _fakeDnsSection = 'fakeDns';
const String _settings = 'settings';
const String _policy = 'policy';
const String _system = 'system';

/// Marks what is ours — a rule, or a dialer on a `dns` outbound — so it can be
/// taken back without touching what was imported.
const String ruleMarker = 'amnezia-policy';

/// Only adds to the document. [resolvers] are the session's `dns` servers,
/// built around [transport]. [heldInTunnel] stay out of the local bypass.
/// [onionThroughTor] needs the name, so it never goes with [namesOnDevice].
Map<String, Object?> applyPolicyToXrayDocument(
  Map<String, Object?> document,
  TrafficPolicy policy, {
  bool bypassLocalNetwork = false,
  List<String> resolvers = const [],
  List<String> heldInTunnel = const [],
  DnsTransport transport = DnsTransport.plain,
  DpiStrategy dpiStrategy = DpiStrategy.none,
  bool onionThroughTor = false,
  bool namesOnDevice = false,
  bool onDesktop = false,
  // Left out for a document that picks among servers: the core has one observatory.
  Map<String, SelectorExit> selectorExits = const {},
  RuleSets? resolverSets,
}) => _askingPlainly(
  _withPolicy(
    document,
    policy,
    bypassLocalNetwork: bypassLocalNetwork,
    resolvers: resolvers,
    heldInTunnel: heldInTunnel,
    transport: transport,
    dpiStrategy: dpiStrategy,
    onionThroughTor: onionThroughTor,
    namesOnDevice: namesOnDevice,
    onDesktop: onDesktop,
    selectorExits: selectorExits,
    resolverSets: resolverSets,
  ),
  onDesktop ? const [] : resolversKeptPlain(resolvers),
);

/// Refuses [resolvers] over TLS, QUIC and HTTP/3, ahead of every other rule.
Map<String, Object?> _askingPlainly(
  Map<String, Object?> document,
  List<String> resolvers,
) {
  if (resolvers.isEmpty || document[_outbounds] is! List) return document;
  final outbounds = readObjectList(document, _outbounds);
  final routing = readObject(document, _routing);
  return <String, Object?>{
    ...document,
    _outbounds: <Object?>[
      ...outbounds,
      if (!_tagsOf(document).contains(XrayTags.block)) _blockOutbound(),
    ],
    _routing: <String, Object?>{
      ...routing,
      _rules: <Object?>[
        _rule({
          'ip': resolvers,
          'port': 853,
          'network': 'tcp,udp',
        }, XrayTags.block),
        _rule({'ip': resolvers, 'port': 443, 'network': 'udp'}, XrayTags.block),
        ...readObjectList(routing, _rules),
      ],
    },
  };
}

Map<String, Object?> _withPolicy(
  Map<String, Object?> document,
  TrafficPolicy policy, {
  required bool bypassLocalNetwork,
  required List<String> resolvers,
  required List<String> heldInTunnel,
  required DnsTransport transport,
  required DpiStrategy dpiStrategy,
  required bool onionThroughTor,
  required bool namesOnDevice,
  required bool onDesktop,
  required Map<String, SelectorExit> selectorExits,
  required RuleSets? resolverSets,
}) {
  final result = _withoutOurAdditions(Map<String, Object?>.of(document));
  final dpiOutbound = xrayDpiOutbound(dpiStrategy, onDesktop: onDesktop);
  final writesHandshakes = dpiOutbound != null;
  final selectors = _picksAmongServers(result)
      ? const <String, String>{}
      : selectorTags(selectorExits.keys, _tagsOf(result));
  final written = _firstWrittenOfEach(policy.rulesInForce);
  final rules = _policyRules(
    policy,
    written,
    bypassLocalNetwork: bypassLocalNetwork,
    resolvers: resolvers,
    heldInTunnel: heldInTunnel,
    writesHandshakes: writesHandshakes,
    selectors: selectors,
    onDesktop: onDesktop,
  );
  // One no rule leads to would still be resolved, and a balanced one probed.
  final used = {for (final rule in rules) rule[_outboundTag]};
  final exits = {
    for (final MapEntry(key: id, value: tag) in selectors.entries)
      if (used.contains(tag)) tag: ?selectorExits[id],
  };
  final named = _mostSpecificFirst(
    policy.withoutNetworkResolvers.activeResolverRules,
  );
  final encrypted = _coreCarries(transport, tunnelOnly: policy.tunnelOnlyDns)
      ? transport
      : DnsTransport.plain;
  final fakeNames = _fakeNames(
    written,
    policy.ruleListFile,
    resolvers,
    readObject(result, _dns),
    onion: onionThroughTor,
  );
  final onion = fakeNames.contains(_onionZone);
  final resolvesTargets = namesOnDevice && resolvers.isNotEmpty && !onion;
  final selectorsResolve =
      resolvers.isNotEmpty &&
      selectorServers(exits.values).any((server) => server.namesOnDevice);
  final section =
      named.isNotEmpty ||
      encrypted.isEncrypted ||
      fakeNames.isNotEmpty ||
      resolvesTargets ||
      selectorsResolve;
  if (rules.isEmpty && !section) {
    if (policy.tunnelOnlyDns && result[_outbounds] is List) {
      final named = withNamedTunnel(result);
      named[_outbounds] = _dnsThroughTunnel(
        readObjectList(named, _outbounds),
        xrayTunnelOf(named),
      );
      return named;
    }
    return result;
  }

  result[_outbounds] = withNamedTunnel(result)[_outbounds];
  final tunnel = xrayTunnelOf(result);

  final coreDns = policy.tunnelOnlyDns && (section || _asksServers(result))
      ? _taggedDns(result)
      : null;
  final sessionIn = section ? _taggedSessionInbound(result) : null;
  final ours = <Map<String, Object?>>[
    if (coreDns != null)
      _rule({
        'inboundTag': <String>[coreDns],
      }, XrayTags.proxy),
    if (section)
      ..._resolverRoutingRules(
        policy,
        named,
        resolvers,
        encrypted,
        _outboundFor(writesHandshakes: writesHandshakes),
        sessionIn,
        resolverSets,
      ),
    if (onion)
      _rule({
        'domain': <String>[_onionZone],
      }, XrayTags.proxy),
    ..._refusingQuic(rules, refuses: dpiStrategy.blockQuic),
  ];
  if (section) {
    _addResolverServers(result, named, resolvers, encrypted, fakeNames);
  }
  if (fakeNames.isNotEmpty) {
    result[_fakeDnsSection] ??= <Object?>[_fakeDnsPoolEntry];
  }

  final servers = readObjectList(result, _outbounds);
  final outbounds = _withNamedOutbounds(
    [
      ...resolvesTargets ? _resolvingTargets(servers) : servers,
      ...selectorOutbounds(
        exits,
        (server) => selectorsResolve && server.namesOnDevice
            ? _resolvingTarget(server.outbound)
            : server.outbound,
      ),
    ],
    withDns: section,
    httpsAnswers: _httpsAnswerRules(policy, rules),
    resolvesInCore: fakeNames.isNotEmpty,
    dpi: ours.any((rule) => rule[_outboundTag] == XrayTags.directDpi)
        ? dpiOutbound
        : null,
  );
  result[_outbounds] = policy.tunnelOnlyDns
      ? _dnsThroughTunnel(outbounds, tunnel)
      : outbounds;
  final (:balancers, :observatory) = selectorBalancers(exits);
  if (observatory != null) result[_burstObservatory] = observatory;
  if (rules.isNotEmpty || fakeNames.isNotEmpty) {
    result[_inbounds] = _withSniffing(
      readObjectList(result, _inbounds),
      fakeDns: fakeNames.isNotEmpty,
    );
  }

  final routing = Map<String, Object?>.of(readObject(result, _routing));
  // An unchosen strategy must not overrule an imported configuration.
  final strategy = policy.domainStrategy;
  if (strategy != null) {
    routing['domainStrategy'] = _domainStrategyName(
      strategy,
      endsInCatchAll: policy.defaultInForce.leavesTunnel,
    );
  } else {
    routing['domainStrategy'] ??= 'AsIs';
  }
  routing[_rules] = <Object?>[
    for (final rule in _intoTunnel(_withDistinctTags(ours), tunnel))
      throughSelectorBalancer(rule, exits),
    ...readObjectList(routing, _rules),
  ];
  if (balancers.isNotEmpty) {
    routing[_balancers] = <Object?>[
      ...readObjectList(routing, _balancers),
      ...balancers,
    ];
  }
  result[_routing] = routing;
  return result;
}

/// The core refuses a document that repeats a `ruleTag`, and a tag names a kind
/// and a direction: zones of several depths, prefixes of several lengths,
/// pattern runs and QUIC refusals each share one.
List<Map<String, Object?>> _withDistinctTags(List<Map<String, Object?>> rules) {
  final seen = <String, int>{};
  return [
    for (final rule in rules)
      if (rule[_ruleTag] case final String tag)
        switch (seen.update(tag, (copies) => copies + 1, ifAbsent: () => 0)) {
          0 => rule,
          final copy => {...rule, _ruleTag: XrayRuleTag.numbered(tag, copy)},
        }
      else
        rule,
  ];
}

/// [XrayTags.proxy] put as [tunnel]: the core closes a flow sent to a tag no
/// outbound has, and one server of a balancer is not where its traffic stays.
List<Map<String, Object?>> _intoTunnel(
  List<Map<String, Object?>> rules,
  XrayTunnel tunnel,
) => [
  for (final rule in rules)
    if (rule[_outboundTag] != XrayTags.proxy)
      rule
    else
      {
        for (final MapEntry(:key, :value) in rule.entries)
          if (key != _outboundTag)
            key: value
          else
            tunnel.balanced ? 'balancerTag' : _outboundTag: tunnel.tag,
      },
];

Set<String> _tagsOf(Map<String, Object?> document) => {
  for (final outbound in readObjectList(document, _outbounds))
    ?readString(outbound, _tag),
};

/// The core asks the first server whose `domains` hold a name, so a name goes
/// before the zones over it.
List<ResolverRule> _mostSpecificFirst(List<ResolverRule> rules) {
  final zones = [
    for (final rule in rules)
      if (rule.kind == RuleKind.zone) rule,
  ];
  final depths = {for (final zone in zones) _labelsOf(zone.value)}.toList()
    ..sort((left, right) => right - left);
  return [
    for (final rule in rules)
      if (rule.kind == RuleKind.domain) rule,
    for (final depth in depths)
      for (final zone in zones)
        if (_labelsOf(zone.value) == depth) zone,
  ];
}

/// Rule servers, then session servers, then the document's own. `skipFallback`
/// stops an unanswered ruled name being asked again elsewhere, `finalQuery` on
/// the last session server does the same for the whole session.
void _addResolverServers(
  Map<String, Object?> result,
  List<ResolverRule> named,
  List<String> resolvers,
  DnsTransport transport,
  List<String> fakeNames,
) {
  final dns = Map<String, Object?>.of(readObject(result, _dns));
  final theirs = <Object?>[
    for (final server in _serverList(dns))
      if (!_isOurServer(server)) server,
  ];
  final ours = <Object?>[
    for (final (index, resolver) in resolvers.indexed)
      <String, Object?>{
        'address': _upstreamAddress(resolver, transport),
        _tag: '$upstreamTagPrefix$index',
        if (index == resolvers.length - 1) 'finalQuery': true,
      },
  ];

  dns[_servers] = <Object?>[
    for (final (index, rule) in named.indexed)
      <String, Object?>{
        'address': rule.resolver,
        'domains': <String>[_nameMatch(rule.kind, rule.value)],
        _tag: '$resolverTagPrefix$index',
        'skipFallback': true,
      },
    // Otherwise the AAAA the pool cannot give is answered with a real address.
    if (fakeNames.isNotEmpty)
      <String, Object?>{
        'address': _fakeDns,
        'domains': fakeNames,
        _tag: fakeDnsTag,
        'skipFallback': true,
      },
    ...ours,
    ...theirs,
  ];
  result[_dns] = dns;
}

/// Addresses, not names: there would be nothing to resolve a name with.
/// `quic+local` is the core's only DoQ spelling and dials around the tunnel.
String _upstreamAddress(String resolver, DnsTransport transport) {
  final host = bracketedHost(resolver);
  return switch (transport) {
    DnsTransport.https => 'https://$host/dns-query',
    DnsTransport.quic => 'quic+local://$host',
    DnsTransport.tls || DnsTransport.plain => resolver,
  };
}

/// `app/dns/nameserver.go` has no DNS-over-TLS scheme, and silently switching
/// to DoH would change the protocol. Its DoQ always dials past the tunnel.
bool _coreCarries(DnsTransport transport, {required bool tunnelOnly}) =>
    transport == DnsTransport.https ||
    transport == DnsTransport.quic && !tunnelOnly;

bool _asksServers(Map<String, Object?> document) =>
    _serverList(readObject(document, _dns)).isNotEmpty;

/// The document's own tag when it names one, since its servers take that.
String _taggedDns(Map<String, Object?> document) {
  final dns = Map<String, Object?>.of(readObject(document, _dns));
  final tag = readString(dns, _tag) ?? coreDnsTag;
  dns[_tag] = tag;
  document[_dns] = dns;
  return tag;
}

/// A rule per named resolver so its queries go the way its name's traffic goes,
/// one for DoH session servers, and one hijacking port 53 from the session's
/// inbound so direct resolver queries do not bypass the `dns` section.
List<Map<String, Object?>> _resolverRoutingRules(
  TrafficPolicy policy,
  List<ResolverRule> named,
  List<String> resolvers,
  DnsTransport transport,
  _TagOf tagOf,
  String? sessionIn,
  RuleSets? sets,
) => [
  for (final (index, rule) in named.indexed)
    _rule(
      {
        'inboundTag': <String>['$resolverTagPrefix$index'],
      },
      tagOf(
        directionOfName(
          policy,
          rule.value,
          lists: sets?.lists,
          categories: sets?.categories,
        ),
      ),
    ),
  if (transport == DnsTransport.https && resolvers.isNotEmpty)
    _rule({
      'inboundTag': <String>[
        for (final index in Iterable<int>.generate(resolvers.length))
          '$upstreamTagPrefix$index',
      ],
    }, policy.tunnelOnlyDns ? XrayTags.proxy : tagOf(policy.defaultInForce)),
  _rule({
    'inboundTag': ?(sessionIn == null ? null : <String>[sessionIn]),
    'port': 53,
    'network': 'tcp,udp',
  }, XrayTags.dnsOut),
];

/// The tag of the first SOCKS inbound, given one where it has none. Null for a
/// document without one.
String? _taggedSessionInbound(Map<String, Object?> document) {
  final inbounds = readObjectList(document, _inbounds);
  final index = inbounds.indexWhere(
    (inbound) =>
        readString(inbound, _protocol)?.toLowerCase() == XrayKeys.socks,
  );
  if (index < 0) return null;
  final inbound = Map<String, Object?>.of(inbounds[index]);
  final tag = readString(inbound, _tag) ?? XrayTags.sessionIn;
  inbound[_tag] = tag;
  document[_inbounds] = [...inbounds]..[index] = inbound;
  return tag;
}

List<Object?> _serverList(Map<String, Object?> dns) => switch (dns[_servers]) {
  final List<Object?> servers => servers,
  _ => const <Object?>[],
};

bool _isOurServer(Object? server) {
  if (server is! Map) return false;
  final tag = server[_tag];
  if (tag is! String) return false;
  return tag.startsWith(resolverTagPrefix) ||
      tag.startsWith(upstreamTagPrefix) ||
      tag == fakeDnsTag;
}

const Map<String, Object?> _fakeDnsPoolEntry = <String, Object?>{
  'ipPool': fakeDnsPool,
  'poolSize': _fakeDnsPoolSize,
};

/// Ours only if exactly the one written here. A document's own pool stays.
bool _isOurPool(Map<Object?, Object?> pool) =>
    pool.length == _fakeDnsPoolEntry.length &&
    _fakeDnsPoolEntry.entries.every((entry) => pool[entry.key] == entry.value);

/// Sniffing sees only ECH's cover name, while a pool address names the
/// destination before any TLS. Needs a real server: the core re-resolves to
/// dial, and without one would ask the system, i.e. this session.
List<String> _fakeNames(
  List<TrafficRule> written,
  _ListFileOf fileOf,
  List<String> resolvers,
  Map<String, Object?> dns, {
  required bool onion,
}) {
  final hasServer =
      resolvers.isNotEmpty || _serverList(dns).any((s) => !_isOurServer(s));
  if (!hasServer) return const [];
  return [
    ...{
      for (final rule in written) ...[
        ?_domainMatch(rule),
        for (final tier in _listTiers(rule, fileOf)) tier.match,
      ],
    },
    if (onion) _onionZone,
  ];
}

/// Answered from the pool, so the server gets the name its Tor can reach.
const String _onionZone = 'domain:onion';

String _nameMatch(RuleKind kind, String value) =>
    kind == RuleKind.zone ? 'domain:$value' : 'full:$value';

/// The screen refuses inline flags in patterns, so nothing collides with it.
const String _caseInsensitivePrefix = '(?i)';

/// Written rather than defaulted: without it a country rule never matches a
/// connection that arrived as a name. A catch-all matches on the first pass, so
/// the second never comes and the name is resolved on reaching an address rule.
String _domainStrategyName(
  DomainStrategy strategy, {
  required bool endsInCatchAll,
}) => switch (strategy) {
  DomainStrategy.asIs => 'AsIs',
  DomainStrategy.ipIfNonMatch when endsInCatchAll => 'IPOnDemand',
  DomainStrategy.ipIfNonMatch => 'IPIfNonMatch',
};

/// In match order: private resolvers, local network, rules, default. No rule
/// covers the server itself: its connection is the outbound's own socket, and
/// a rule would only take our other sessions past the tunnel.
List<Map<String, Object?>> _policyRules(
  TrafficPolicy policy,
  List<TrafficRule> written, {
  bool bypassLocalNetwork = false,
  List<String> resolvers = const [],
  List<String> heldInTunnel = const [],
  bool writesHandshakes = false,
  Map<String, String> selectors = const {},
  bool onDesktop = false,
}) {
  if (!policy.rulesEnabled && !bypassLocalNetwork) return const [];
  final tagOf = _outboundFor(
    writesHandshakes: writesHandshakes,
    selectors: selectors,
  );

  final rules = <Map<String, Object?>>[];

  if (bypassLocalNetwork || policy.defaultInForce.leavesTunnel) {
    rules.addAll(
      _resolverRules(
        resolversKeptInTunnel(policy, resolvers, held: heldInTunnel),
      ),
    );
  }
  if (bypassLocalNetwork) {
    final parts = LocalNetworkParts.of(policy);
    if (parts.fixed.isNotEmpty) {
      rules.add(
        _rule(
          {'ip': parts.fixed},
          XrayTags.direct,
          const XrayRuleTag(XrayRuleTag.localNetwork),
        ),
      );
    }
    final connected = [...parts.connected, ...parts.behindGateways];
    if (connected.isNotEmpty) {
      rules.add(
        _rule(
          {'ip': connected},
          XrayTags.direct,
          XrayRuleTag.connectedLocalNetwork,
        ),
      );
    }
  }

  if (!policy.rulesEnabled) return rules;

  final active = _carriedBy(policy, written, selectors.keys.toSet());
  final carried = {
    for (final selector in policy.selectors)
      if (selector.enabled)
        if (selectors[selector.id] case final String tag) tag: selector,
  };
  final sites = _withSelectorApps(
    [
      ..._nameRules(active, tagOf, policy.ruleListFile),
      ..._addressRules(active, tagOf),
    ],
    carried,
    onDesktop: onDesktop,
  );
  rules
    ..addAll(_selectorAppRules(carried, policy, onDesktop: onDesktop))
    ..addAll(sites);

  final byDefault = policy.defaultInForce;
  if (byDefault.leavesTunnel) {
    rules.add(
      _rule(
        {'network': 'tcp,udp'},
        tagOf(byDefault),
        XrayRuleTag(XrayRuleTag.byDefault, direction: byDefault),
      ),
    );
  }
  return rules;
}

/// [rules] each naming the selector it goes out through, none where the
/// session cannot carry it: such a rule enters the session's own tunnel.
List<TrafficRule> _carriedBy(
  TrafficPolicy policy,
  List<TrafficRule> rules,
  Set<String> carried,
) => [
  for (final rule in rules)
    switch (policy.selectorOf(rule)?.id) {
      final String id when carried.contains(id) =>
        rule.selectorId == id ? rule : rule.copyWith(selectorId: id),
      _ => rule.selectorId == null ? rule : rule.copyWith(clearSelector: true),
    },
];

/// The core names a process by its package on Android and by its full path,
/// with forward slashes, on a computer.
List<String> _processesOf(
  TrafficSelector selector, {
  required bool onDesktop,
}) => [
  for (final app in selector.appsFor(onDesktop: onDesktop))
    onDesktop ? app.replaceAll(r'\', '/') : app,
];

/// The applications of a selector matching any of its parts, ahead of the site
/// rules. One matching both sends them alone only if it was never given sites.
List<Map<String, Object?>> _selectorAppRules(
  Map<String, TrafficSelector> carried,
  TrafficPolicy policy, {
  required bool onDesktop,
}) => [
  for (final MapEntry(key: tag, value: selector) in carried.entries)
    if (_processesOf(selector, onDesktop: onDesktop) case final processes
        when processes.isNotEmpty &&
            (selector.match == SelectorMatch.any ||
                !policy.givesSitesTo(selector.id)))
      _rule(
        {'process': processes},
        tag,
        XrayRuleTag(
          XrayRuleTag.application,
          direction: RuleDirection.tunnel,
          selector: selector.id,
        ),
      ),
];

/// A selector matching both holds its site rules to its applications, and has
/// none of them where its applications are all of the other platform.
List<Map<String, Object?>> _withSelectorApps(
  List<Map<String, Object?>> rules,
  Map<String, TrafficSelector> carried, {
  required bool onDesktop,
}) {
  final held = {
    for (final MapEntry(key: tag, value: selector) in carried.entries)
      if (selector.match == SelectorMatch.all && selector.hasApps)
        tag: _processesOf(selector, onDesktop: onDesktop),
  };
  if (held.isEmpty) return rules;
  return [
    for (final rule in rules)
      ...switch (held[rule[_outboundTag]]) {
        null => [rule],
        [] => const [],
        final processes => [
          {...rule, 'process': processes},
        ],
      },
  ];
}

bool _picksAmongServers(Map<String, Object?> document) =>
    xrayBalancerTagOf(document) != null ||
    document.containsKey(_observatory) ||
    document.containsKey(_burstObservatory);

/// The core reports only the matching rule's tag, so each rule covers one kind
/// in one direction and the answer maps back to a screen rule by lookup.
@immutable
final class XrayRuleTag {
  const XrayRuleTag(this.origin, {this.direction, this.value, this.selector});

  static const String localNetwork = 'local';

  /// The patched core matches this rule only inside the subnets the platform
  /// hands it, so the tag is part of the contract with `xray_core_patch.dart`.
  static const XrayRuleTag connectedLocalNetwork = XrayRuleTag(
    localNetwork,
    direction: RuleDirection.bypass,
    value: 'connected',
  );
  static const String resolver = 'resolver';
  static const String application = 'application';
  static const String byDefault = 'default';

  /// A constant above, or a [RuleKind] name.
  final String origin;
  final RuleDirection? direction;

  /// The country, category or list digest, for the kinds that get a rule each.
  final String? value;

  /// The selector the rule goes out through, a fifth part after an empty
  /// [value] where it has none.
  final String? selector;

  static const String _prefix = 'amnezia';
  static const String _copy = '#';

  RuleKind? get kind => RuleKind.values.asNameMap()[origin];

  /// [tag] again for its [copy]-th repeat. [parse] reads it as the first.
  static String numbered(String tag, int copy) => '$tag$_copy$copy';

  static XrayRuleTag? parse(String numbered) {
    final copy = numbered.lastIndexOf(_copy);
    final tag = copy < 0 ? numbered : numbered.substring(0, copy);
    final parts = tag.split(':');
    if (parts.length < 2 || parts.length > 5 || parts.first != _prefix) {
      return null;
    }
    final direction = parts.length > 2
        ? RuleDirection.values.asNameMap()[parts[2]]
        : null;
    if (parts.length > 2 && direction == null) return null;
    final value = parts.length > 3 && parts[3].isNotEmpty ? parts[3] : null;
    return XrayRuleTag(
      parts[1],
      direction: direction,
      value: value,
      selector: parts.length > 4 ? parts[4] : null,
    );
  }

  @override
  String toString() => [
    _prefix,
    origin,
    ?direction?.name,
    if (selector != null) ...[value ?? '', selector] else ?value,
  ].join(':');

  @override
  bool operator ==(Object other) =>
      other is XrayRuleTag &&
      other.origin == origin &&
      other.direction == direction &&
      other.value == value &&
      other.selector == selector;

  @override
  int get hashCode => Object.hash(origin, direction, value, selector);
}

/// The other engines keep a repeated value's first direction. The core takes
/// the first matching rule, so later copies are dropped here.
List<TrafficRule> _firstWrittenOfEach(List<TrafficRule> rules) {
  final seen = <(RuleKind, String, FlowCondition?)>{};
  return [
    for (final rule in rules)
      if (seen.add((rule.kind, rule.value, rule.flow))) rule,
  ];
}

Map<String, Object?> _flowMatch(FlowCondition? flow) => switch (flow) {
  null => const {},
  FlowCondition(:final network, :final portsText) => {
    'network': ?network?.name,
    if (portsText.isNotEmpty) 'port': portsText,
  },
};

/// The name itself, then zones deepest first, then patterns as written: the
/// core stops at the first match, so precedence is spelt as order. Each tier of
/// a list follows the hand-written rules of that tier.
List<Map<String, Object?>> _nameRules(
  List<TrafficRule> active,
  _TagOf tagOf,
  _ListFileOf fileOf,
) {
  final zones = [
    for (final rule in active)
      if (rule.kind == RuleKind.zone) rule,
  ];
  final tiers = [for (final rule in active) ..._listTiers(rule, fileOf)];
  final depths = {
    for (final zone in zones) _labelsOf(zone.value),
    for (final tier in tiers) ?tier.depth,
  }.toList()..sort((first, second) => second.compareTo(first));
  return [
    ..._byDirection(
      RuleKind.domain,
      [
        for (final rule in active)
          if (rule.kind == RuleKind.domain) rule,
      ],
      'domain',
      tagOf,
    ),
    for (final tier in tiers)
      if (tier.depth == null) _listRule(tier, tagOf),
    for (final depth in depths) ...[
      ..._byDirection(
        RuleKind.zone,
        [
          for (final zone in zones)
            if (_labelsOf(zone.value) == depth) zone,
        ],
        'domain',
        tagOf,
      ),
      for (final tier in tiers)
        if (tier.depth == depth) _listRule(tier, tagOf),
    ],
    ..._patternRuns(active, tagOf),
    // A category has no depth, so it goes after every single-name rule.
    for (final rule in conditionedFirst(
      active.where((rule) => rule.kind == RuleKind.geosite),
    ))
      _setRule(rule, 'domain', tagOf),
  ];
}

typedef _ListFileOf = RuleListFile? Function(String digest);

/// One geosite category of a list's table: its names, or its zones of [depth].
typedef _ListTier = ({TrafficRule rule, int? depth, String match});

/// None for a list whose table or tiers the policy does not record.
List<_ListTier> _listTiers(TrafficRule rule, _ListFileOf fileOf) {
  if (rule.kind != RuleKind.list) return const [];
  final table = rule.table;
  final file = fileOf(rule.value);
  if (table == null || file == null) return const [];
  final source =
      'ext:${ProviderGeoTablesStore.coreName(RuleKind.geosite, table)}';
  return [
    if (file.names > 0)
      (rule: rule, depth: null, match: '$source:$ruleListNamesCode'),
    for (final depth in file.zones.keys)
      (rule: rule, depth: depth, match: '$source:${ruleListZonesCode(depth)}'),
  ];
}

Map<String, Object?> _listRule(_ListTier tier, _TagOf tagOf) => _rule(
  {
    'domain': [tier.match],
  },
  tagOf(tier.rule.direction, tier.rule.selectorId),
  XrayRuleTag(
    RuleKind.list.name,
    direction: tier.rule.direction,
    value: tier.rule.value,
    selector: tier.rule.selectorId,
  ),
);

/// Longest prefix first, as a routing table would resolve them.
List<Map<String, Object?>> _addressRules(
  List<TrafficRule> active,
  _TagOf tagOf,
) {
  final prefixes = [
    for (final rule in active)
      if (rule.kind == RuleKind.ip) rule,
  ];
  final lengths = {
    for (final prefix in prefixes) _bitsOf(prefix.value),
  }.toList()..sort((first, second) => second.compareTo(first));
  return [
    for (final length in lengths)
      ..._byDirection(
        RuleKind.ip,
        [
          for (final prefix in prefixes)
            if (_bitsOf(prefix.value) == length) prefix,
        ],
        'ip',
        tagOf,
      ),
    for (final rule in conditionedFirst(
      active.where((rule) => rule.kind == RuleKind.geoip),
    ))
      _setRule(rule, 'ip', tagOf),
  ];
}

/// Rules of one specificity: values never contest each other, so rules going
/// one way share one, while each value keeps the order of its own conditions.
List<Map<String, Object?>> _byDirection(
  RuleKind kind,
  List<TrafficRule> rules,
  String field,
  _TagOf tagOf,
) {
  final conditioned = <(_Way, List<String>)>[];
  final places = <_Way, List<int>>{};
  final lastOfValue = <String, int>{};
  final plain = <_Way, List<String>>{};
  for (final rule in rules) {
    final match = _domainMatch(rule) ?? _ipMatch(rule);
    if (match == null) continue;
    final way = (rule.flow, rule.direction, rule.selectorId);
    if (rule.flow == null) {
      (plain[way] ??= []).add(match);
      continue;
    }
    final after = lastOfValue[rule.value] ?? -1;
    final standing = places[way] ??= [];
    var place = standing.where((place) => place > after).firstOrNull;
    if (place == null) {
      place = conditioned.length;
      conditioned.add((way, []));
      standing.add(place);
    }
    conditioned[place].$2.add(match);
    lastOfValue[rule.value] = place;
  }
  return [
    for (final ((flow, direction, selector), matches) in [
      ...conditioned,
      for (final direction in RuleDirection.values)
        for (final MapEntry(key: way, value: matches) in plain.entries)
          if (way.$2 == direction) (way, matches),
    ])
      _rule(
        {field: matches, ..._flowMatch(flow)},
        tagOf(direction, selector),
        XrayRuleTag(kind.name, direction: direction, selector: selector),
      ),
  ];
}

typedef _Way = (FlowCondition?, RuleDirection, String?);

/// Among patterns the first written wins. Consecutive ones of a direction share
/// a rule.
List<Map<String, Object?>> _patternRuns(
  List<TrafficRule> active,
  _TagOf tagOf,
) {
  final runs = <List<TrafficRule>>[];
  for (final rule in conditionedFirst(
    active.where((rule) => rule.kind == RuleKind.regex),
  )) {
    if (runs.isNotEmpty &&
        runs.last.first.direction == rule.direction &&
        runs.last.first.selectorId == rule.selectorId &&
        runs.last.first.flow == rule.flow) {
      runs.last.add(rule);
    } else {
      runs.add([rule]);
    }
  }
  return [
    for (final run in runs)
      ..._byDirection(RuleKind.regex, run, 'domain', tagOf),
  ];
}

Map<String, Object?> _setRule(TrafficRule rule, String field, _TagOf tagOf) =>
    _rule(
      {
        field: [?_domainMatch(rule) ?? _ipMatch(rule)],
        ..._flowMatch(rule.flow),
      },
      tagOf(rule.direction, rule.selectorId),
      XrayRuleTag(
        rule.kind.name,
        direction: rule.direction,
        value: rule.value,
        selector: rule.selectorId,
      ),
    );

int _labelsOf(String name) => '.'.allMatches(name).length + 1;

int _bitsOf(String cidr) {
  final slash = cidr.indexOf('/');
  if (slash >= 0) return int.tryParse(cidr.substring(slash + 1)) ?? 0;
  return cidr.contains(':') ? 128 : 32;
}

Map<String, Object?> _rule(
  Map<String, Object?> match,
  String outboundTag, [
  XrayRuleTag? tag,
]) => <String, Object?>{
  'type': 'field',
  ...match,
  _outboundTag: outboundTag,
  _ruleTag: ?tag?.toString(),
  ruleMarker: true,
};

typedef _TagOf = String Function(RuleDirection direction, [String? selector]);

/// A selector takes only what would have entered the tunnel.
_TagOf _outboundFor({
  required bool writesHandshakes,
  Map<String, String> selectors = const {},
}) =>
    (direction, [selector]) => switch (direction) {
      RuleDirection.tunnel => selectors[selector] ?? XrayTags.proxy,
      RuleDirection.bypass => XrayTags.direct,
      RuleDirection.bypassDpi =>
        writesHandshakes ? XrayTags.directDpi : XrayTags.direct,
      RuleDirection.block => XrayTags.block,
    };

String? _domainMatch(TrafficRule rule) => switch (rule.kind) {
  RuleKind.domain || RuleKind.zone => _nameMatch(rule.kind, rule.value),
  RuleKind.regex => 'regexp:$_caseInsensitivePrefix${rule.value}',
  RuleKind.geosite => _setMatch(rule),
  RuleKind.ip || RuleKind.geoip || RuleKind.list => null,
};

/// A provider's own table is a file of its own beside the device's.
String _setMatch(TrafficRule rule) => switch (rule.table) {
  final String digest =>
    'ext:${ProviderGeoTablesStore.coreName(rule.kind, digest)}:${rule.value}',
  null => '${rule.kind.name}:${rule.value}',
};

/// Routed ahead of the bypass and the user's rules, see [resolversKeptInTunnel].
List<Map<String, Object?>> _resolverRules(List<String> addresses) => [
  if (addresses.isNotEmpty)
    _rule(
      {'ip': addresses},
      XrayTags.proxy,
      const XrayRuleTag(XrayRuleTag.resolver),
    ),
];

String? _ipMatch(TrafficRule rule) => switch (rule.kind) {
  RuleKind.ip => rule.value,
  RuleKind.geoip => _setMatch(rule),
  RuleKind.domain ||
  RuleKind.zone ||
  RuleKind.regex ||
  RuleKind.geosite ||
  RuleKind.list => null,
};

/// [rules] with a refusal of QUIC ahead of each that writes handshakes: a
/// refused Initial sends the application to TCP, where the outbound can cut the
/// handshake. Left out of the HTTPS answers, which go by the first matching rule.
List<Map<String, Object?>> _refusingQuic(
  List<Map<String, Object?>> rules, {
  required bool refuses,
}) => [
  for (final rule in rules) ...[
    if (refuses && rule[_outboundTag] == XrayTags.directDpi)
      <String, Object?>{
        ...rule,
        'protocol': const <String>['quic'],
        _outboundTag: XrayTags.block,
      },
    rule,
  ],
];

/// Chains through a second server by prepending [exitDocument]'s first outbound
/// dialled through this one. The exit goes first: XRay sends whatever no rule
/// routes to the zeroth outbound. Idempotent.
Map<String, Object?> withChainedEntry(
  Map<String, Object?> document,
  List<Map<String, Object?>> exitDocuments,
) {
  final exits = [
    for (final exit in exitDocuments)
      ?readObjectList(exit, _outbounds).firstOrNull,
  ];
  if (exits.isEmpty) return document;

  final kept = [
    for (final outbound in readObjectList(document, _outbounds))
      if (!_isChainedProxy(outbound)) Map<String, Object?>.of(outbound),
  ];
  // Chains run only between our own servers, so no rule points at the old name.
  if (kept.isNotEmpty) kept.first[_tag] = XrayTags.entry;

  String tagOf(int index) =>
      index == exits.length - 1 ? XrayTags.proxy : chainedXrayTag(index + 1);
  final chained = [
    for (final (index, exit) in exits.indexed)
      _diallingThrough(
        exit,
        tag: tagOf(index),
        through: index == 0 ? XrayTags.entry : tagOf(index - 1),
      ),
  ];
  // The last server goes first: outbound zero is the session's.
  return <String, Object?>{
    ...document,
    _outbounds: [...chained.reversed, ...kept],
  };
}

/// Sends [ranges] out from a server of a chain before the last, by the outbound
/// [tag]: after the user's own rules, before those an import brought.
Map<String, Object?> withRangesLeavingBy(
  Map<String, Object?> document,
  Map<String, List<String>> ranges,
) {
  if (ranges.isEmpty) return document;
  final routing = readObject(document, _routing);
  final rules = readObjectList(routing, _rules);
  final ours = rules.lastIndexWhere((rule) => rule[ruleMarker] == true) + 1;
  return <String, Object?>{
    ...document,
    // The address is matched, so a sniffed name must not stand in for it.
    _inbounds: [
      for (final inbound in readObjectList(document, _inbounds))
        if (readObject(inbound, _sniffing)['routeOnly'] == true)
          inbound
        else
          ..._withSniffing([inbound], fakeDns: false),
    ],
    _routing: <String, Object?>{
      ...routing,
      'domainStrategy': routing['domainStrategy'] ?? 'AsIs',
      _rules: <Object?>[
        ...rules.take(ours),
        for (final MapEntry(key: tag, value: leaving) in ranges.entries)
          _rule({'ip': leaving}, tag),
        ...rules.skip(ours),
      ],
    },
  };
}

/// What the server at [place] of the XRay ones in a row is tagged, the first
/// at zero, when it is not the last.
String chainedXrayTag(int place) =>
    place == 0 ? XrayTags.entry : '${XrayTags.entry}~${place + 1}';

Map<String, Object?> _diallingThrough(
  Map<String, Object?> outbound, {
  required String tag,
  required String through,
}) {
  final stream = readObject(outbound, _streamSettings);
  return <String, Object?>{
    ...outbound,
    _tag: tag,
    _streamSettings: <String, Object?>{
      ...stream,
      _sockopt: <String, Object?>{
        ...readObject(stream, _sockopt),
        _dialerProxy: through,
      },
    },
  };
}

/// Told by what it dials through, since every document's first outbound is
/// `proxy`.
bool _isChainedProxy(Map<String, Object?> outbound) {
  final through = readString(
    readObject(readObject(outbound, _streamSettings), _sockopt),
    _dialerProxy,
  );
  return through == XrayTags.entry ||
      (through?.startsWith('${XrayTags.entry}~') ?? false);
}

/// `stats` is the manager, `policy.system` makes handlers register counters,
/// and counters are named by tag, so untagged outbounds go uncounted. Applied
/// on every platform so documents do not differ.
Map<String, Object?> withTrafficCounters(Map<String, Object?> document) {
  final result = Map<String, Object?>.of(document);
  result[_outbounds] = _withNamedOutbounds(
    readObjectList(withNamedTunnel(result), _outbounds),
  );
  result[_stats] = readObject(result, _stats);

  final policy = Map<String, Object?>.of(readObject(result, _policy));
  policy[_system] = <String, Object?>{
    ...readObject(policy, _system),
    'statsOutboundUplink': true,
    'statsOutboundDownlink': true,
  };
  result[_policy] = policy;
  return result;
}

/// Closes at once, as `blackhole` did: a rule without `delay` holds the
/// connection for 30 to 90 seconds.
Map<String, Object?> _blockOutbound() => <String, Object?>{
  _protocol: 'freedom',
  _tag: XrayTags.block,
  _settings: <String, Object?>{
    'firewall': <Object?>[
      <String, Object?>{'action': 'block', 'delay': 0, 'logLevel': 'none'},
    ],
  },
};

/// [resolvesInCore] makes direct outbounds resolve through the `dns` section,
/// since the system resolver would be this session again.
List<Map<String, Object?>> _withNamedOutbounds(
  List<Map<String, Object?>> outbounds, {
  bool withDns = false,
  List<Map<String, Object?>> httpsAnswers = const [],
  bool resolvesInCore = false,
  Map<String, Object?>? dpi,
}) {
  final result = [
    for (final outbound in outbounds) Map<String, Object?>.of(outbound),
  ];
  final tags = {
    for (final outbound in result)
      if (readString(outbound, _tag) case final String tag) tag,
  };
  if (!tags.contains(XrayTags.direct)) {
    result.add(<String, Object?>{_protocol: 'freedom', _tag: XrayTags.direct});
  }
  if (!tags.contains(XrayTags.block)) {
    result.add(_blockOutbound());
  }
  if (dpi != null) result.add(Map<String, Object?>.of(dpi));
  if (resolvesInCore) {
    for (final outbound in result) {
      final tag = readString(outbound, _tag);
      final selectorDirect =
          isSelectorAddition(outbound) &&
          readString(outbound, _protocol) == 'freedom';
      if (tag != XrayTags.direct &&
          tag != XrayTags.directDpi &&
          !selectorDirect) {
        continue;
      }
      final stream = readObject(outbound, _streamSettings);
      outbound[_streamSettings] = <String, Object?>{
        ...stream,
        _sockopt: <String, Object?>{
          'domainStrategy': 'UseIP',
          ...readObject(stream, _sockopt),
        },
      };
    }
  }
  if (withDns && !tags.contains(XrayTags.dnsOut)) {
    result.add(<String, Object?>{
      _protocol: 'dns',
      _tag: XrayTags.dnsOut,
      // Non-address queries would get an empty success, breaking mail and service discovery.
      'settings': <String, Object?>{
        'rules': <Object?>[
          // A string: `qType` is read as a port list, an array fails the document.
          <String, Object?>{'action': 'hijack', 'qType': '1,28'},
          ...httpsAnswers,
          <String, Object?>{'action': 'direct'},
        ],
      },
    });
  }
  return result;
}

/// A `dns` outbound sends what it does not hijack by its own dialer, past
/// routing, so only a dialer proxy takes it into the tunnel.
List<Map<String, Object?>> _dnsThroughTunnel(
  List<Map<String, Object?>> outbounds,
  XrayTunnel tunnel,
) {
  // A dialer names one outbound, never a balancer.
  final dialer = tunnel.outbounds.firstOrNull;
  if (dialer == null) return outbounds;
  return [
    for (final outbound in outbounds)
      if (readString(outbound, _protocol) != 'dns' ||
          readString(_sockoptOf(outbound), _dialerProxy) != null)
        outbound
      else
        <String, Object?>{
          ...outbound,
          _streamSettings: <String, Object?>{
            ...readObject(outbound, _streamSettings),
            _sockopt: <String, Object?>{
              ..._sockoptOf(outbound),
              _dialerProxy: dialer,
            },
          },
          ruleMarker: true,
        },
  ];
}

Map<String, Object?> _sockoptOf(Map<String, Object?> outbound) =>
    readObject(readObject(outbound, _streamSettings), _sockopt);

/// Takes back the dialer [_dnsThroughTunnel] gave, and nothing the document
/// brought.
Map<String, Object?> _withoutOurDialer(Map<String, Object?> outbound) {
  final sockopt = Map<String, Object?>.of(_sockoptOf(outbound))
    ..remove(_dialerProxy);
  final stream = Map<String, Object?>.of(readObject(outbound, _streamSettings))
    ..remove(_sockopt);
  if (sockopt.isNotEmpty) stream[_sockopt] = sockopt;
  final result = Map<String, Object?>.of(outbound)
    ..remove(ruleMarker)
    ..remove(_streamSettings);
  if (stream.isNotEmpty) result[_streamSettings] = stream;
  return result;
}

/// The network drops Cloudflare's ECH. `return` on an HTTPS question is the
/// patched core's cue to take those configurations out of the answer. In
/// routing order, a deeper rule shadowing its zone, with the default last.
List<Map<String, Object?>> _httpsAnswerRules(
  TrafficPolicy policy,
  List<Map<String, Object?>> rules,
) => [
  for (final rule in rules)
    // A rule held to some flows of a name does not answer for the name.
    if (rule['domain'] case final List<Object?> domains
        when !rule.containsKey('port') && !rule.containsKey('network'))
      <String, Object?>{
        'action': _leavesTheTunnel(rule[_outboundTag]) ? 'return' : 'direct',
        'qType': _httpsQuery,
        'domain': domains,
      },
  if (policy.defaultInForce.leavesTunnel)
    <String, Object?>{'action': 'return', 'qType': _httpsQuery},
];

/// A string, as `qType` is read as a port list.
const String _httpsQuery = '65';

bool _leavesTheTunnel(Object? tag) =>
    tag == XrayTags.direct || tag == XrayTags.directDpi;

/// The connection is terminated locally, so the name exists only in the
/// ClientHello. `routeOnly` keeps the destination, ECH servers give no name.
/// `fakedns` restores a pooled address's name for the dial too.
List<Map<String, Object?>> _withSniffing(
  List<Map<String, Object?>> inbounds, {
  required bool fakeDns,
}) => [
  for (final inbound in inbounds)
    Map<String, Object?>.of(inbound)
      ..[_sniffing] = <String, Object?>{
        'enabled': true,
        'destOverride': <String>['http', 'tls', 'quic', if (fakeDns) _fakeDns],
        'routeOnly': true,
      },
];

/// Not on an outbound another dials through, whose target is the next server.
/// IPv4 first, as a server may have no IPv6. A name with no answer, `.onion`
/// among them, still goes as a name.
List<Map<String, Object?>> _resolvingTargets(
  List<Map<String, Object?>> outbounds,
) {
  final dialers = {
    for (final outbound in outbounds)
      if (reachesAServer(outbound))
        ?readString(_sockoptOf(outbound), _dialerProxy),
  };
  return [
    for (final outbound in outbounds)
      if (!reachesAServer(outbound) ||
          dialers.contains(readString(outbound, _tag)))
        outbound
      else
        _resolvingTarget(outbound),
  ];
}

/// The strategy a document chose itself stands. Never a `freedom`'s, which
/// would change how traffic past the tunnel is resolved.
Map<String, Object?> _resolvingTarget(Map<String, Object?> outbound) =>
    outbound.containsKey(_targetStrategy)
    ? outbound
    : {...outbound, _targetStrategy: 'UseIPv4v6'};

const String _targetStrategy = 'targetStrategy';

/// The `dns-out` outbound stays: unreferenced it costs nothing, and removing it
/// would mean guessing whether the document brought its own.
Map<String, Object?> _withoutOurAdditions(Map<String, Object?> document) {
  final result = Map<String, Object?>.of(document);
  if (result[_outbounds] case final List<Object?> outbounds) {
    result[_outbounds] = <Object?>[
      for (final outbound in outbounds)
        if (outbound is Map<String, Object?> && outbound[ruleMarker] == true)
          _withoutOurDialer(outbound)
        else if (outbound is! Map ||
            outbound[_tag] != XrayTags.directDpi &&
                !isSelectorAddition(outbound))
          outbound,
    ];
  }
  if (isSelectorAddition(result[_burstObservatory])) {
    result.remove(_burstObservatory);
  }

  if (result[_fakeDnsSection] case [final Map<Object?, Object?> pool]
      when _isOurPool(pool)) {
    result.remove(_fakeDnsSection);
  }

  final dns = readObject(result, _dns);
  if (dns.isNotEmpty) {
    final kept = [
      for (final server in _serverList(dns))
        if (!_isOurServer(server)) server,
    ];
    final updated = Map<String, Object?>.of(dns);
    if (updated[_tag] == coreDnsTag) updated.remove(_tag);
    if (kept.isEmpty) {
      updated.remove(_servers);
    } else {
      updated[_servers] = kept;
    }
    result[_dns] = updated;
  }

  final routing = readObject(result, _routing);
  if (routing.isEmpty) return result;
  final kept = [
    for (final rule in readObjectList(routing, _rules))
      if (rule[ruleMarker] != true) rule,
  ];
  final updated = Map<String, Object?>.of(routing);
  if (kept.isEmpty) {
    updated.remove(_rules);
  } else {
    updated[_rules] = kept;
  }
  if (updated[_balancers] case final List<Object?> balancers) {
    final theirs = [
      for (final balancer in balancers)
        if (!isSelectorAddition(balancer)) balancer,
    ];
    if (theirs.isEmpty) {
      updated.remove(_balancers);
    } else {
      updated[_balancers] = theirs;
    }
  }
  result[_routing] = updated;
  return result;
}
