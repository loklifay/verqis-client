import 'dart:io';

import '../../core/ip/subnet.dart';
import 'dns_transport_effect.dart';
import 'local_network_set.dart';
import '../../domain/traffic/telegram_endpoints.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/traffic/dpi_auto_name.dart';
import '../../domain/traffic/dpi_network_rungs.dart';
import '../../domain/traffic/dpi_service.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import 'dpi_network_rungs_codec.dart';
import 'traffic_policy_codec.dart';
import 'dpi_strategy_codec.dart';
import 'program_path.dart';

/// Keys the Android engines' `ConfigSteps.kt` reads, and the desktop service
/// with it.
/// Values are the three modes of the original and are part of the contract.
abstract final class SplitTunnelKeys {
  static const String siteMode = 'splitTunnelType';
  static const String sites = 'splitTunnelSites';
  static const String appMode = 'appSplitTunnelType';
  static const String apps = 'splitTunnelApps';

  /// Android only: refuse a tunnel flow whose owning app the per-app split
  /// excludes, closing the SO_BINDTODEVICE leak (issue amnezia-client#2457).
  static const String strictApps = 'strictSplitTunnel';

  /// Apps with no network at all while the session is up, whatever the split
  /// says, never in [apps]. Absent when there are none.
  static const String blockedApps = 'blockedApps';
  static const String blockedAppsOn = 'blockedAppsOn';

  /// A blocked app to the Unix milliseconds its pause ends at. The side of the
  /// session compares with its own clock, so one over already is harmless.
  static const String blockedAppsUntil = 'blockedAppsUntil';

  /// Android only: the Unix milliseconds after which an app installed is
  /// blocked until the client lists it. The engine ignores it under a
  /// non-empty «only these» list, which leaves a new app out.
  static const String blockNewAppsSince = 'blockNewAppsSince';

  /// Read by the Android service, not by an engine: a change needs no new
  /// interface.
  static const String blockedAppsNotify = 'blockedAppsNotify';

  /// Consumers keep the kinds they can act on and ignore the rest.
  static const String domainRules = 'domainRules';
  static const String defaultDirection = 'splitTunnelDefault';

  /// The desktop service cannot tell these prefixes from other exclusions in
  /// the list, and must, to take the routes over from the tunnel's kill switch.
  static const String localNetwork = 'bypassLocalNetwork';

  /// The whole set the bypass names, so the desktop service lets past the
  /// kill switch exactly what the client routed.
  static const String localNetworks = 'localNetworks';

  /// The part of [localNetworks] each platform narrows to the subnets of the
  /// networks under the tunnel, it is in no other list of the config.
  static const String connectedLocalNetworks = 'connectedLocalNetworks';

  /// `{network, gateway}` pairs. Only the desktop service lays them through
  /// the gateway, every engine already has the network in [localNetworks].
  static const String localNetworkRoutes = 'localNetworkRoutes';

  /// The tunnel's own networks, which the desktop service keeps in the tunnel
  /// where a bypassed local range holds them.
  static const String tunnelSubnets = 'tunnelSubnets';

  /// The resolvers the LAN bypass must leave in the tunnel, decided here so the
  /// service does not judge a private address on its own.
  static const String keptResolvers = 'keptResolvers';

  /// Only the desktop service acts on it, it is written on every platform.
  static const String resolveBypassLocally = 'resolveBypassLocally';

  /// Read by the desktop service alone, XRay gets the list as its own `dns`
  /// section.
  static const String resolverRules = 'resolverRules';

  /// The Android router drops its fallback past the tunnel by it, the desktop
  /// service its local zones. The rest reaches the service as routes and as
  /// [resolveBypassLocally] turned off.
  static const String tunnelOnlyDns = 'tunnelOnlyDns';

  /// Read by the Android router alone, see [resolversKeptPlain].
  static const String plainResolvers = 'plainResolvers';

  /// Read by the Android router alone.
  static const String stunInTunnel = 'stunInTunnel';
  static const String stalledToTunnel = 'stalledToTunnel';

  static const int disabled = 0;
  static const int include = 1;
  static const int exclude = 2;
}

/// [routesNames] is whether anything on this host turns a name into a decision
/// for the WireGuard family. Where the classifier does, the policy travels
/// whole, see [classifierIsTheEngine].
Map<String, Object?> applyPolicyToTunnelConfig(
  Map<String, Object?> config,
  TrafficPolicy policy, {
  required VpnProtocol protocol,
  required bool onDesktop,
  bool routesNames = false,
  bool appEngineReady = false,
  bool bypassLocalNetwork = false,
  List<String> tunnelSubnets = const <String>[],
  List<String> resolvers = const <String>[],
  List<String> probedResolvers = const <String>[],
  List<String> heldInTunnel = const <String>[],
  DpiStrategy dpiStrategy = DpiStrategy.none,
  bool bypassEverything = false,
  bool ipv6RoutedIntoTunnel = false,
  List<DpiAutoName>? autoBypassNames,
  DpiNetworkRungs networkRungs = const DpiNetworkRungs(),
  List<String> manualBypassNames = const [],
  List<DpiStrategy> dpiClimb = const [],
  List<String> dpiClimbMarks = const [],
  Map<DpiService, DpiStrategy> services = const {},
  bool telegramRelay = false,
  TelegramEndpoints telegramEndpoints = TelegramEndpoints.none,
  bool systemDns = false,
  bool keepsRuleLists = true,
  bool matchesCategories = true,
}) {
  final result = Map<String, Object?>.of(config);
  final held = [...probedResolvers, ...heldInTunnel];
  final listDecides = programsDecide(
    policy,
    onDesktop: onDesktop,
    appEngineReady: appEngineReady,
  );
  // What the rules send into the tunnel for every program outside the list.
  final routed = listDecides
      ? policy.copyWith(defaultDirection: RuleDirection.bypass)
      : policy;
  result[SplitTunnelKeys.localNetwork] = bypassLocalNetwork;
  final localNetwork = bypassLocalNetwork ? LocalNetworkParts.of(policy) : null;
  if (localNetwork != null) {
    result[SplitTunnelKeys.localNetworks] = localNetwork.all;
    result[SplitTunnelKeys.keptResolvers] = resolversKeptInTunnel(
      policy,
      resolvers,
      held: held,
    );
    if (tunnelSubnets.isNotEmpty) {
      result[SplitTunnelKeys.tunnelSubnets] = tunnelSubnets;
    }
    if (localNetwork.connected.isNotEmpty) {
      result[SplitTunnelKeys.connectedLocalNetworks] = localNetwork.connected;
    }
    if (localNetwork.routes.isNotEmpty) {
      result[SplitTunnelKeys.localNetworkRoutes] = [
        for (final route in localNetwork.routes)
          {'network': route.network, 'gateway': route.gateway},
      ];
    }
  }
  result[SplitTunnelKeys.resolveBypassLocally] =
      policy.resolveBypassLocally && !policy.tunnelOnlyDns;
  result[SplitTunnelKeys.tunnelOnlyDns] = policy.tunnelOnlyDns;
  final plain = onDesktop ? const <String>[] : resolversKeptPlain(resolvers);
  if (plain.isNotEmpty) result[SplitTunnelKeys.plainResolvers] = plain;
  result[SplitTunnelKeys.stunInTunnel] = policy.stunInTunnel;
  if (policy.stalledToTunnel && !onDesktop) {
    result[SplitTunnelKeys.stalledToTunnel] = true;
  }

  final resolverRules = systemDns
      ? const <Map<String, Object?>>[]
      : resolverRulesFor(policy, protocol: protocol, routesNames: routesNames);
  if (resolverRules.isNotEmpty) {
    result[SplitTunnelKeys.resolverRules] = resolverRules;
  }
  final routesInsideTheCore =
      protocol == VpnProtocol.xray || protocol == VpnProtocol.ssXray;
  final classifies = classifierIsTheEngine(
    protocol: protocol,
    onDesktop: onDesktop,
    routesNames: routesNames,
  );
  final servicesAct = classifies && services.isNotEmpty;
  final manualAct =
      classifies && !protocol.carriesTraffic && manualBypassNames.isNotEmpty;

  // Without a strategy `bypassDpi` goes over as `bypass`.
  final carriesDpi = classifies && (!dpiStrategy.isEmpty || servicesAct);

  // The core never sees a program outside the list, so the service routes.
  if (!routesInsideTheCore || listDecides) {
    final sites = classifies
        ? (mode: SplitTunnelKeys.disabled, addresses: const <String>[])
        : splitTunnelSites(
            routed,
            protocol: protocol,
            routesNames: routesNames,
            localNetwork: localNetwork,
            resolvers: resolvers,
            held: held,
            keepsRuleLists: keepsRuleLists,
            matchesCategories: matchesCategories,
          );
    result[SplitTunnelKeys.siteMode] = sites.mode;
    result[SplitTunnelKeys.sites] = sites.addresses;
  }

  final countryRoutes = routesInsideTheCore && listDecides
      ? _countriesIntoTunnel(routed)
      : const <Map<String, Object?>>[];
  final named = classifies
      ? const <TrafficRule>[]
      : nameRulesFor(
          routed,
          protocol: protocol,
          routesNames: routesNames,
          systemDns: systemDns,
          keepsRuleLists: keepsRuleLists,
          matchesCategories: matchesCategories,
        );
  final names = classifies
      ? [
          ..._allRulesFor(policy, carriesDpi: carriesDpi),
          // After the user's rules, which win at equal specificity.
          ..._serviceRules(services.keys),
          if (manualAct)
            ..._manualRules(manualBypassNames, carriesDpi: carriesDpi),
          // Ahead of the bypass: the first of two rules for one prefix wins.
          if (bypassLocalNetwork) ..._tunnelSubnetRules(tunnelSubnets),
          if (bypassLocalNetwork || policy.defaultInForce.leavesTunnel)
            ..._resolverRules(
              resolversKeptInTunnel(policy, resolvers, held: held),
            ),
          if (localNetwork != null) ..._localNetworkRules(localNetwork),
          // Last, so a user's own `::/0` is matched before it.
          if (ipv6RoutedIntoTunnel) ..._ipv6TunnelRule,
        ]
      : [
          for (final rule in named) _wire(rule, carriesDpi: false),
          ...countryRoutes,
          ..._addressRulesFor(
            routed,
            protocol: protocol,
            routesNames: routesNames,
            listDecides: listDecides,
            besideCountries:
                countryRoutes.isNotEmpty ||
                named.any((rule) => rule.kind == RuleKind.geoip),
          ),
        ];
  final learns = autoBypassNames != null && !protocol.carriesTraffic;

  // A found name is bypassed from the next flow, so learning needs it at once.
  if (classifies &&
      !dpiStrategy.isEmpty &&
      (bypassEverything && !protocol.carriesTraffic ||
          learns ||
          manualAct ||
          _rulesBypassDpi(policy))) {
    result[DpiKeys.bypass] = encodeDpiStrategy(dpiStrategy);
  }

  // Absent means learn nothing, an empty list means learn from scratch.
  if (classifies && learns) {
    result[DpiKeys.autoList] = [
      for (final learned in autoBypassNames) dpiAutoNameEntry(learned),
    ];
    if (networkRungs.networks.isNotEmpty) {
      result[DpiKeys.networkRungs] = sessionDpiNetworkRungs(networkRungs);
    }
    if (dpiClimb.isNotEmpty) {
      result[DpiKeys.climb] = [
        for (final rung in dpiClimb) encodeDpiStrategy(rung),
      ];
      if (dpiClimbMarks.length == dpiClimb.length) {
        result[DpiKeys.climbMarks] = dpiClimbMarks;
      }
    }
  }

  // A rule naming a missing strategy stops the router from starting.
  if (servicesAct) {
    result[DpiKeys.strategies] = _serviceStrategies(services);
    final content = _serviceContent(services.keys);
    if (content.isNotEmpty) {
      result[DpiKeys.content] = content;
    }
  }

  if (classifies && telegramRelay) {
    result[DpiKeys.telegramRelay] = true;
    final TelegramEndpoints(:fronting, :workers, :community) =
        telegramEndpoints;
    if (fronting.isNotEmpty) result[DpiKeys.telegramFronting] = fronting;
    if (workers.isNotEmpty) result[DpiKeys.telegramWorkers] = workers;
    if (community.isNotEmpty) result[DpiKeys.telegramCommunity] = community;
  }

  // Not only when rules exist: the router reads an absent default as «tunnel».
  if (classifies || names.isNotEmpty || !protocol.carriesTraffic) {
    result[SplitTunnelKeys.domainRules] = names;
    result[SplitTunnelKeys.defaultDirection] = _wireDirection(
      protocol.carriesTraffic
          ? routed.defaultInForce
          : _withoutATunnel(
              policy.defaultInForce,
              withBypass: bypassEverything,
            ),
      carriesDpi: carriesDpi,
    );
  }

  // An Android engine without the owner guard is not told, it would carry them.
  final blocked = blocksApps(protocol, onDesktop: onDesktop)
      ? policy.blockedAppsFor(onDesktop: onDesktop)
      : const <String>[];
  if (blocked.isNotEmpty) result[SplitTunnelKeys.blockedApps] = blocked;
  final blockedOn = {
    if (!onDesktop)
      for (final app in blocked)
        if (policy.blockedAppNetworks[app] case final network?)
          app: network.name,
  };
  if (blockedOn.isNotEmpty) result[SplitTunnelKeys.blockedAppsOn] = blockedOn;
  final blockedUntil = {
    for (final app in blocked)
      if (policy.blockedAppPauses[app] case final until?)
        app: until.millisecondsSinceEpoch,
  };
  if (blockedUntil.isNotEmpty) {
    result[SplitTunnelKeys.blockedAppsUntil] = blockedUntil;
  }
  if (!onDesktop && blocksApps(protocol, onDesktop: false)) {
    if (policy.blockNewAppsSince case final since?) {
      result[SplitTunnelKeys.blockNewAppsSince] = since.millisecondsSinceEpoch;
    }
    if (policy.blockedAppsNotify) {
      result[SplitTunnelKeys.blockedAppsNotify] = true;
    }
  }

  // An app a key lists that this device blocks stays blocked.
  final apps = _withoutBlocked(policy.appsFor(onDesktop: onDesktop), blocked);
  final appsOn =
      policy.appsEnabled && apps.isNotEmpty && (!onDesktop || appEngineReady);
  result[SplitTunnelKeys.appMode] = appsOn
      ? (policy.appsMode == AppsMode.onlyListed
            ? SplitTunnelKeys.include
            : SplitTunnelKeys.exclude)
      : SplitTunnelKeys.disabled;
  result[SplitTunnelKeys.apps] = appsOn ? apps : const <String>[];
  // On only where the split it guards is in force.
  result[SplitTunnelKeys.strictApps] = appsOn && policy.strictSplitTunnel;

  return result;
}

/// Whether a session under [protocol] can keep blocked apps off the network:
/// the desktop service filters by program whatever the engine, on Android
/// only the engines whose interface asks the owner guard about each flow.
bool blocksApps(VpnProtocol protocol, {required bool onDesktop}) =>
    onDesktop ||
    switch (protocol) {
      VpnProtocol.awg ||
      VpnProtocol.wireGuard ||
      VpnProtocol.xray ||
      VpnProtocol.ssXray => true,
      _ => false,
    };

List<String> _withoutBlocked(List<String> apps, List<String> blocked) {
  if (blocked.isEmpty) return apps;
  final refused = {for (final app in blocked) programKey(app)};
  return [
    for (final app in apps)
      if (!refused.contains(programKey(app))) app,
  ];
}

/// On the desktop an including list of programs decides who uses the tunnel:
/// its programs are wholly inside, and the rules only add what goes there for
/// every other program. Needs the split driver ([appEngineReady]).
bool programsDecide(
  TrafficPolicy policy, {
  required bool onDesktop,
  required bool appEngineReady,
}) => onDesktop && appEngineReady && policy.appsOnlyListed(onDesktop: true);

/// Countries an XRay session must lay as routes, since the core only ever sees
/// the chosen programs.
List<Map<String, Object?>> _countriesIntoTunnel(TrafficPolicy policy) => [
  for (final rule in policy.rulesInForce)
    if (rule.kind == RuleKind.geoip && rule.direction == RuleDirection.tunnel)
      _wire(rule, carriesDpi: false),
];

/// Only where something decides flow by flow. Elsewhere the WireGuard family
/// has only `AllowedIPs`, and the service reads an empty list as «everything».
bool defaultDirectionActs({
  required VpnProtocol protocol,
  required bool onDesktop,
  required bool routesNames,
}) =>
    protocol == VpnProtocol.xray ||
    protocol == VpnProtocol.ssXray ||
    classifierIsTheEngine(
      protocol: protocol,
      onDesktop: onDesktop,
      routesNames: routesNames,
    );

/// A serverless session refuses these rather than breaking their promise. The
/// default direction promises nothing, so it is not among them.
List<TrafficRule> rulesNeedingATunnel(TrafficPolicy policy) => [
  for (final rule in policy.rulesInForce)
    if (rule.direction == RuleDirection.tunnel) rule,
];

RuleDirection _withoutATunnel(
  RuleDirection direction, {
  required bool withBypass,
}) {
  if (direction != RuleDirection.tunnel) return direction;
  return withBypass ? RuleDirection.bypassDpi : RuleDirection.bypass;
}

/// Not [classifierIsTheEngine]: the classifier runs whatever the policy says.
bool nameRulesAct(
  TrafficPolicy policy, {
  required VpnProtocol protocol,
  required bool onDesktop,
  required bool routesNames,
}) =>
    !onDesktop &&
    nameRulesFor(
      policy,
      protocol: protocol,
      routesNames: routesNames,
    ).isNotEmpty;

/// Whether the desktop service raises the tunnel with `Table = off` and lays
/// the routes itself, as `NameRouting.GuardsNames` does. Otherwise
/// `amneziawg-windows` installs a kill switch that drops bypassed packets.
bool serviceOwnsRoutes(
  TrafficPolicy policy, {
  required VpnProtocol protocol,
  required bool onDesktop,
  required bool routesNames,
  bool bypassLocalNetwork = false,
  bool bypassIpv6 = false,
  bool appEngineReady = false,
  bool keepsRuleLists = true,
  bool matchesCategories = true,
}) {
  if (!onDesktop) return false;
  if (programsDecide(
    policy,
    onDesktop: onDesktop,
    appEngineReady: appEngineReady,
  )) {
    return false;
  }
  if (bypassLocalNetwork || bypassIpv6) return true;
  if (routesNames &&
      resolverRulesFor(
        policy,
        protocol: protocol,
        routesNames: routesNames,
      ).any((rule) => rule['resolver'] == networkResolver)) {
    return true;
  }
  if (appEngineReady &&
      policy.appsEnabled &&
      policy.appsMode == AppsMode.allExceptListed &&
      policy.appsFor(onDesktop: true).isNotEmpty) {
    return true;
  }
  final names = nameRulesFor(
    policy,
    protocol: protocol,
    routesNames: routesNames,
    keepsRuleLists: keepsRuleLists,
    matchesCategories: matchesCategories,
  );
  return names.any((rule) => rule.direction.leavesTunnel) ||
      (policy.defaultInForce.leavesTunnel &&
          names.any((rule) => rule.direction == RuleDirection.tunnel));
}

/// Whether a resolver named for a zone is asked at all: the core does it on
/// any platform, for the WireGuard family what routes names does.
bool resolverRulesAct({
  required VpnProtocol? protocol,
  required bool routesNames,
}) => switch (protocol) {
  VpnProtocol.xray || VpnProtocol.ssXray => true,
  VpnProtocol.awg || VpnProtocol.wireGuard => routesNames,
  _ => false,
};

/// [policy] with [TrafficPolicy.resolverDirections] where its resolver rules
/// act, under the layers of a key and a subscription, whose own switch must not
/// bring it into force. XRay never asks the network's resolver, so leaves it out.
TrafficPolicy withActingResolverDirections(
  TrafficPolicy policy, {
  required VpnProtocol? protocol,
  required bool onDesktop,
  required bool routesNames,
}) =>
    resolverRulesAct(protocol: protocol, routesNames: routesNames) &&
        !systemDnsActs(
          policy.systemDns,
          onDesktop: onDesktop,
          protocol: protocol,
        )
    ? ((protocol?.runsOnXray ?? false)
              ? policy.withoutNetworkResolvers
              : policy)
          .withResolverDirections
    : policy;

/// Independent of [TrafficPolicy.rulesEnabled], which is about where packets
/// go, not who resolves them.
List<Map<String, Object?>> resolverRulesFor(
  TrafficPolicy policy, {
  required VpnProtocol protocol,
  required bool routesNames,
}) {
  // The core reads the rules from its own document.
  if (protocol.runsOnXray ||
      !resolverRulesAct(protocol: protocol, routesNames: routesNames)) {
    return const [];
  }
  return [
    for (final rule in policy.activeResolverRules)
      <String, Object?>{
        'kind': rule.kind.name,
        'value': rule.value,
        'resolver': rule.resolver,
      },
  ];
}

/// The same order the desktop service and the classifier decide in: the most
/// specific name or zone, then the first matching pattern, then the first
/// category of [categories], then the default.
RuleDirection directionOfName(
  TrafficPolicy policy,
  String name, {
  RuleListLookup? lists,
  CategoryLookup? categories,
}) =>
    decideName(
      policy.rulesInForce,
      name,
      lists: lists,
      categories: categories,
    ).rule?.direction ??
    policy.defaultInForce;

/// The rule that decides [name] in [directionOfName]'s order, or null where
/// the default does. A rule held to some flows decides none of the name.
TrafficRule? ruleOfName(
  TrafficPolicy policy,
  String name, {
  RuleListLookup? lists,
}) => decideName(policy.rulesInForce, name, lists: lists).rule;

/// [ruleOfName] with the list rules [lists] could not answer for that would
/// outrank [rule] if they held [name].
typedef NameDecision = ({TrafficRule? rule, List<TrafficRule> unknownLists});

/// [active] are [TrafficPolicy.rulesInForce], or [TrafficPolicy.activeRules]
/// for a policy not in force yet. Lists rank by their entry as hand-written
/// names do, behind a rule of the same value and an earlier list.
NameDecision decideName(
  List<TrafficRule> active,
  String name, {
  RuleListLookup? lists,
  CategoryLookup? categories,
}) {
  final target = name.toLowerCase();
  var specific = -1;
  TrafficRule? deciding;

  for (final rule in active) {
    if (rule.kind != RuleKind.domain && rule.kind != RuleKind.zone) continue;
    if (rule.flow != null) continue;
    if (rule.nameSpecificity <= specific) continue;
    if (!ruleMatchesName(rule, target)) continue;
    specific = rule.nameSpecificity;
    deciding = rule;
  }

  final unknown = <TrafficRule>[];
  final exactByHand = deciding?.kind == RuleKind.domain;
  for (final rule in active) {
    if (rule.kind != RuleKind.list) continue;
    final index = lists?.call(rule.value);
    if (index == null) {
      if (!exactByHand) unknown.add(rule);
      continue;
    }
    final entry = index.specificityOf(target);
    if (entry == null || entry <= specific) continue;
    specific = entry;
    deciding = rule;
  }
  if (deciding != null) return (rule: deciding, unknownLists: unknown);

  for (final rule in conditionedFirst(
    active.where((rule) => rule.kind == RuleKind.regex),
  )) {
    if (rule.flow == null && ruleMatchesName(rule, target)) {
      return (rule: rule, unknownLists: unknown);
    }
  }
  if (categories == null) return (rule: null, unknownLists: unknown);
  for (final rule in conditionedFirst(
    active.where((rule) => rule.kind == RuleKind.geosite),
  )) {
    if (rule.flow == null && categories(rule.value, rule.table, target)) {
      return (rule: rule, unknownLists: unknown);
    }
  }
  return (rule: null, unknownLists: unknown);
}

/// In the order values were first written, a value's conditioned rules ahead
/// of its plain one. The order every engine asks the patterns in.
List<TrafficRule> conditionedFirst(Iterable<TrafficRule> rules) {
  final byValue = <String, List<TrafficRule>>{};
  for (final rule in rules) {
    (byValue[rule.value] ??= []).add(rule);
  }
  return [
    for (final same in byValue.values) ...[
      for (final rule in same)
        if (rule.flow != null) rule,
      for (final rule in same)
        if (rule.flow == null) rule,
    ],
  ];
}

/// The address half of [ruleOfName]: the longest prefix, the first written on
/// a tie, then a country of [countries], the codes whose ranges hold [address].
/// A prefix written by hand is about this address, a country about thousands.
TrafficRule? ruleOfAddress(
  List<TrafficRule> active,
  String address, {
  Set<String> countries = const {},
}) {
  final target = unmappedAddress(address);
  if (target == null) return null;
  final rules = [
    for (final rule in active)
      if (rule.flow == null) rule,
  ];

  var longest = -1;
  TrafficRule? deciding;
  for (final rule in rules) {
    if (rule.kind != RuleKind.ip) continue;
    final prefix = int.tryParse(rule.value.split('/').last) ?? -1;
    if (prefix <= longest || !cidrContains(rule.value, target)) continue;
    longest = prefix;
    deciding = rule;
  }
  if (deciding != null) return deciding;

  for (final rule in rules) {
    if (rule.kind == RuleKind.geoip &&
        rule.table == null &&
        countries.contains(rule.value)) {
      return rule;
    }
  }
  return null;
}

/// An IPv4 address written as IPv6 (`::ffff:198.51.100.1`) in its own family,
/// as the engines unmap it, null for anything that is not an address.
String? unmappedAddress(String address) {
  final parsed = InternetAddress.tryParse(address.trim());
  if (parsed == null) return null;
  final raw = parsed.rawAddress;
  if (parsed.type != InternetAddressType.IPv6 ||
      raw.take(10).any((byte) => byte != 0) ||
      raw[10] != 0xff ||
      raw[11] != 0xff) {
    return parsed.address;
  }
  return raw.skip(12).join('.');
}

/// Unlike [serviceOwnsRoutes], ignores the local network and the second
/// address family, which are not names.
bool namesLeaveTheTunnel(
  TrafficPolicy policy, {
  required VpnProtocol protocol,
  required bool routesNames,
  bool keepsRuleLists = true,
  bool matchesCategories = true,
}) {
  final names = nameRulesFor(
    policy,
    protocol: protocol,
    routesNames: routesNames,
    keepsRuleLists: keepsRuleLists,
    matchesCategories: matchesCategories,
  );
  if (names.isEmpty) return false;
  return policy.defaultInForce.leavesTunnel ||
      names.any((rule) => rule.direction.leavesTunnel);
}

/// The list holds the rules that disagree with the default direction. The
/// server is not named: every engine keeps its socket out of the tunnel, and
/// naming it would send the app's SSH past it. A null [localNetwork] stays in.
({int mode, List<String> addresses}) splitTunnelSites(
  TrafficPolicy policy, {
  required VpnProtocol protocol,
  required bool routesNames,
  LocalNetworkParts? localNetwork,
  List<String> resolvers = const <String>[],
  List<String> held = const <String>[],
  bool keepsRuleLists = true,
  bool matchesCategories = true,
}) {
  if (!policy.rulesEnabled) {
    return localNetwork == null
        ? (mode: SplitTunnelKeys.disabled, addresses: const <String>[])
        : (mode: SplitTunnelKeys.exclude, addresses: localNetwork.fixed);
  }

  final include = policy.defaultInForce.leavesTunnel;

  final addresses = <String>[if (!include) ...?localNetwork?.fixed];
  for (final rule in policy.activeRules) {
    // `block` is a firewall decision a route list cannot express.
    final disagrees = include
        ? rule.direction == RuleDirection.tunnel
        : rule.direction.leavesTunnel;
    if (!disagrees) continue;
    // A route carries no port.
    if (rule.flow != null) continue;
    if (kindUnsupportedReason(
          rule,
          protocol: protocol,
          routesNames: routesNames,
        ) !=
        null) {
      continue;
    }
    addresses.addAll(_addressesOf(rule));
  }

  final deduplicated = <String>{
    for (final address in addresses)
      if (normalizeCidr(address) case final String cidr) cidr,
  };

  // An empty including list still tells the service only the answers go in.
  final namesInclude =
      include &&
      nameRulesFor(
        policy,
        protocol: protocol,
        routesNames: routesNames,
        keepsRuleLists: keepsRuleLists,
        matchesCategories: matchesCategories,
      ).any((rule) => rule.direction == RuleDirection.tunnel);
  if (deduplicated.isEmpty && !namesInclude) {
    // On and empty, so the first site moves the routes without a reconnect.
    return (
      mode: protocol == VpnProtocol.awg || protocol == VpnProtocol.wireGuard
          ? SplitTunnelKeys.exclude
          : SplitTunnelKeys.disabled,
      addresses: const <String>[],
    );
  }
  if (include) {
    deduplicated.addAll(resolversKeptInTunnel(policy, resolvers, held: held));
  }
  return (
    mode: include ? SplitTunnelKeys.include : SplitTunnelKeys.exclude,
    addresses: deduplicated.toList(),
  );
}

/// Includes rules that agree with the default: under longest-match they keep a
/// zone rule from claiming the name. Under [systemDns] only countries travel,
/// nothing watches the answers. A service is given only what it can match.
List<TrafficRule> nameRulesFor(
  TrafficPolicy policy, {
  required VpnProtocol protocol,
  required bool routesNames,
  bool systemDns = false,
  bool keepsRuleLists = true,
  bool matchesCategories = true,
}) {
  if (!routesNames) return const [];
  if (protocol != VpnProtocol.awg && protocol != VpnProtocol.wireGuard) {
    return const [];
  }
  return [
    for (final rule in policy.rulesInForce)
      // The address half is a route list with no room for a set.
      if ((_aboutAName(rule.kind) && !systemDns) || rule.kind == RuleKind.geoip)
        if (rule.kind != RuleKind.list || keepsRuleLists)
          if (rule.kind != RuleKind.geosite || matchesCategories) rule,
  ];
}

/// The split list cannot say «nowhere», so the service lays its routes and
/// refusals from these. Kept out of [nameRulesFor], which [nameRulesAct] reads.
/// The XRay core decides by itself, bar programs outside an including list.
List<Map<String, Object?>> _addressRulesFor(
  TrafficPolicy policy, {
  required VpnProtocol protocol,
  required bool routesNames,
  required bool listDecides,
  required bool besideCountries,
}) {
  final refuses = switch (protocol) {
    VpnProtocol.awg || VpnProtocol.wireGuard when routesNames => true,
    VpnProtocol.xray || VpnProtocol.ssXray when listDecides => false,
    _ => null,
  };
  if (refuses == null) return const [];
  final addresses = [
    for (final rule in policy.rulesInForce)
      if (rule.kind == RuleKind.ip &&
          (refuses || rule.direction != RuleDirection.block))
        rule,
  ];
  final leaves = policy.defaultInForce.leavesTunnel;
  final against = addresses.any(
    (rule) =>
        rule.direction == RuleDirection.block ||
        rule.direction.leavesTunnel != leaves,
  );
  if (!against && !besideCountries) return const [];
  return [for (final rule in addresses) _wire(rule, carriesDpi: false)];
}

bool _rulesBypassDpi(TrafficPolicy policy) =>
    policy.defaultInForce == RuleDirection.bypassDpi ||
    policy.rulesInForce.any(
      (rule) => rule.direction == RuleDirection.bypassDpi,
    );

bool _aboutAName(RuleKind kind) => switch (kind) {
  RuleKind.domain ||
  RuleKind.zone ||
  RuleKind.regex ||
  RuleKind.list ||
  RuleKind.geosite => true,
  RuleKind.ip || RuleKind.geoip => false,
};

List<Map<String, Object?>> _allRulesFor(
  TrafficPolicy policy, {
  required bool carriesDpi,
}) => [
  for (final rule in policy.rulesInForce) _wire(rule, carriesDpi: carriesDpi),
];

Map<String, Object?> _wire(TrafficRule rule, {required bool carriesDpi}) =>
    <String, Object?>{
      'kind': rule.kind.name,
      'value': rule.value,
      'direction': _wireDirection(rule.direction, carriesDpi: carriesDpi),
      // A list's table is for the XRay core, the engines read the list file.
      if (rule.kind != RuleKind.list) 'table': ?rule.table,
      ...?encodeFlowCondition(rule.flow),
    };

/// Written as `bypassDpi` unconditionally: `carriesDpi` is true whenever a
/// service is on.
List<Map<String, Object?>> _serviceRules(Iterable<DpiService> services) => [
  for (final service in services)
    for (final rule in service.rules)
      <String, Object?>{
        'kind': rule.kind,
        'value': rule.value,
        'direction': RuleDirection.bypassDpi.name,
        DpiKeys.profile: service.name,
      },
];

/// Zones, so a site brings its subdomains, after the user's rules, which win at
/// equal specificity.
List<Map<String, Object?>> _manualRules(
  List<String> names, {
  required bool carriesDpi,
}) => [
  for (final name in names)
    <String, Object?>{
      'kind': RuleKind.zone.name,
      'value': name,
      'direction': _wireDirection(
        RuleDirection.bypassDpi,
        carriesDpi: carriesDpi,
      ),
    },
];

Map<String, Object?> _serviceStrategies(
  Map<DpiService, DpiStrategy> services,
) => <String, Object?>{
  for (final MapEntry(key: service, value: strategy) in services.entries)
    service.name: encodeDpiStrategy(strategy),
};

List<Map<String, Object?>> _serviceContent(Iterable<DpiService> services) => [
  for (final service in services)
    for (final match in service.content)
      <String, Object?>{
        DpiKeys.contentMatch: match.wire,
        DpiKeys.profile: service.name,
      },
];

/// The desktop service reads an unknown direction as «tunnel», fail-closed, so
/// `bypassDpi` would invert, so it goes as a plain `bypass`.
String _wireDirection(RuleDirection direction, {required bool carriesDpi}) {
  if (!carriesDpi && direction == RuleDirection.bypassDpi) {
    return RuleDirection.bypass.name;
  }
  return direction.name;
}

List<String> _addressesOf(TrafficRule rule) => switch (rule.kind) {
  RuleKind.ip => [rule.value],
  RuleKind.domain ||
  RuleKind.zone ||
  RuleKind.regex ||
  RuleKind.geoip ||
  RuleKind.geosite ||
  RuleKind.list => const [],
};

/// Tunnel addresses sit inside the bypassed `10.0.0.0/8`, the longer prefix
/// wins, so naming the subnet keeps them in the tunnel.
List<Map<String, Object?>> _tunnelSubnetRules(List<String> subnets) => [
  for (final subnet in subnets)
    <String, Object?>{
      'kind': RuleKind.ip.name,
      'value': subnet,
      'direction': RuleDirection.tunnel.name,
      'origin': 'tunnelSubnet',
    },
];

List<Map<String, Object?>> _resolverRules(List<String> resolvers) => [
  for (final cidr in resolvers)
    <String, Object?>{
      'kind': RuleKind.ip.name,
      'value': cidr,
      'direction': RuleDirection.tunnel.name,
    },
];

/// The session resolvers held inside the tunnel: [held] exist only there, the
/// rest only under [TrafficPolicy.tunnelOnlyDns]. A private resolver of the
/// device's own network follows the LAN bypass.
List<String> resolversKeptInTunnel(
  TrafficPolicy policy,
  List<String> resolvers, {
  List<String> held = const <String>[],
}) => <String>{
  for (final resolver in [if (policy.tunnelOnlyDns) ...resolvers, ...held])
    if (normalizeCidr(resolver) case final String cidr) cidr,
}.toList();

/// The public resolvers beside one of the server's own. Android's opportunistic
/// Private DNS would move every name to them over TLS, past the server's.
List<String> resolversKeptPlain(List<String> resolvers) =>
    resolvers.every(resolverCanBeEncrypted)
    ? const []
    : resolvers.where(resolverCanBeEncrypted).toList();

/// The classifier never reads the interface's addresses. The origin tells its
/// resolver an upstream it must ask in the device's own network.
List<Map<String, Object?>> _localNetworkRules(LocalNetworkParts parts) => [
  for (final prefix in parts.fixed)
    <String, Object?>{
      'kind': RuleKind.ip.name,
      'value': prefix,
      'direction': RuleDirection.bypass.name,
      'origin': 'localNetwork',
    },
  for (final prefix in [...parts.connected, ...parts.behindGateways])
    <String, Object?>{
      'kind': connectedRuleKind,
      'value': prefix,
      'direction': RuleDirection.bypass.name,
      'origin': 'localNetwork',
    },
];

/// An address rule that holds only where the prefix overlaps what the platform
/// hands the classifier: the subnets under the tunnel and behind a gateway.
const String connectedRuleKind = 'connected';

/// IPv6 reaches the classifier only when the tunnel carries it: without this
/// the default direction would send an unnamed IPv6 flow past the one path that
/// has the family. Least specific, so a name rule or a narrower prefix wins.
final List<Map<String, Object?>> _ipv6TunnelRule = [
  <String, Object?>{
    'kind': RuleKind.ip.name,
    'value': '::/0',
    'direction': RuleDirection.tunnel.name,
  },
];
