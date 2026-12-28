import 'package:meta/meta.dart';

import '../../core/ip/local_networks.dart';
import '../protocol/vpn_protocol.dart';
import 'app_group.dart';
import 'device_policy.dart';
import 'dns_record.dart';
import 'dns_transport.dart';
import 'local_network_route.dart';
import 'resolver_rule.dart';
import 'rule_group.dart';
import 'rule_list.dart';
import 'session_policy.dart';
import 'traffic_rule.dart';
import 'traffic_selector.dart';

export 'app_group.dart';
export 'device_policy.dart';
export 'dns_record.dart';
export 'dns_transport.dart';
export 'local_network_route.dart';
export 'resolver_rule.dart';
export 'rule_group.dart';
export 'rule_list.dart';
export 'rule_source.dart';
export 'session_policy.dart';

/// What a session runs under, read flat. The [device] part holds whatever server
/// is connected, the [session] part is what may differ between servers.
@immutable
final class TrafficPolicy {
  /// Flat, as most callers and the stored document read it.
  factory TrafficPolicy({
    bool rulesEnabled = false,
    RuleDirection defaultDirection = RuleDirection.tunnel,
    List<TrafficRule> rules = const [],
    List<RuleGroup> groups = const [],
    bool appsEnabled = false,
    AppsMode appsMode = AppsMode.allExceptListed,
    List<String> appPackages = const [],
    List<String> appPaths = const [],
    List<String> blockedAppPackages = const [],
    List<String> blockedAppPaths = const [],
    Map<String, AppBlockNetwork> blockedAppNetworks = const {},
    Map<String, DateTime> blockedAppPauses = const {},
    DateTime? blockNewAppsSince,
    List<String> newlyBlockedApps = const [],
    bool blockedAppsNotify = false,
    List<AppGroup> appGroups = const [],
    Map<String, String> appGroupOf = const {},
    bool strictSplitTunnel = true,
    List<String> extraLocalNetworks = const [],
    List<String> localNetworksInTunnel = const [],
    bool localNetworksConnectedOnly = false,
    List<LocalNetworkRoute> localNetworkRoutes = const [],
    KillSwitchMode killSwitch = KillSwitchMode.off,
    bool? pauseOpensNetwork,
    bool exhaustionOpensNetwork = true,
    List<String> allowedDnsServers = const [],
    bool invisibleOnLan = false,
    bool checksListUpdates = true,
    String? primaryDns,
    String? secondaryDns,
    bool useAmneziaDns = true,
    bool resolveBypassLocally = true,
    List<ResolverRule> resolverRules = const [],
    List<DnsRecord> dnsRecords = const [],
    DnsTransport dnsTransport = DnsTransport.plain,
    bool systemDns = false,
    bool tunnelOnlyDns = false,
    DomainStrategy? domainStrategy,
    bool stunInTunnel = true,
    bool stalledToTunnel = false,
    List<String> favorites = const [],
    Map<String, RuleDirection> controlRoutes = const {},
    List<TrafficSelector> selectors = const [],
  }) => TrafficPolicy.of(
    device: DevicePolicy(
      blockedAppPackages: blockedAppPackages,
      blockedAppPaths: blockedAppPaths,
      blockedAppNetworks: blockedAppNetworks,
      blockedAppPauses: blockedAppPauses,
      blockNewAppsSince: blockNewAppsSince,
      newlyBlockedApps: newlyBlockedApps,
      blockedAppsNotify: blockedAppsNotify,
      appGroups: appGroups,
      appGroupOf: appGroupOf,
      extraLocalNetworks: extraLocalNetworks,
      localNetworksInTunnel: localNetworksInTunnel,
      localNetworksConnectedOnly: localNetworksConnectedOnly,
      localNetworkRoutes: localNetworkRoutes,
      killSwitch: killSwitch,
      pauseOpensNetwork: pauseOpensNetwork,
      exhaustionOpensNetwork: exhaustionOpensNetwork,
      allowedDnsServers: allowedDnsServers,
      invisibleOnLan: invisibleOnLan,
      checksListUpdates: checksListUpdates,
    ),
    session: SessionPolicy(
      rules: SessionRules(
        rulesEnabled: rulesEnabled,
        defaultDirection: defaultDirection,
        rules: rules,
        groups: groups,
        domainStrategy: domainStrategy,
        stunInTunnel: stunInTunnel,
        stalledToTunnel: stalledToTunnel,
        favorites: favorites,
        controlRoutes: controlRoutes,
        selectors: selectors,
      ),
      apps: SessionApps(
        appsEnabled: appsEnabled,
        appsMode: appsMode,
        appPackages: appPackages,
        appPaths: appPaths,
        strictSplitTunnel: strictSplitTunnel,
      ),
      dns: SessionDns(
        primaryDns: primaryDns,
        secondaryDns: secondaryDns,
        useAmneziaDns: useAmneziaDns,
        resolveBypassLocally: resolveBypassLocally,
        resolverRules: resolverRules,
        records: dnsRecords,
        dnsTransport: dnsTransport,
        systemDns: systemDns,
        tunnelOnlyDns: tunnelOnlyDns,
      ),
    ),
  );

  const TrafficPolicy.of({
    this.device = const DevicePolicy(),
    this.session = const SessionPolicy(),
  });

  final DevicePolicy device;
  final SessionPolicy session;

  static const TrafficPolicy empty = TrafficPolicy.of();

  bool get rulesEnabled => session.rules.rulesEnabled;
  RuleDirection get defaultDirection => session.rules.defaultDirection;
  List<TrafficRule> get rules => session.rules.rules;
  List<RuleGroup> get groups => session.rules.groups;
  bool get appsEnabled => session.apps.appsEnabled;
  AppsMode get appsMode => session.apps.appsMode;
  List<String> get appPackages => session.apps.appPackages;
  List<String> get appPaths => session.apps.appPaths;
  List<String> get blockedAppPackages => device.blockedAppPackages;
  List<String> get blockedAppPaths => device.blockedAppPaths;
  Map<String, AppBlockNetwork> get blockedAppNetworks =>
      device.blockedAppNetworks;
  Map<String, DateTime> get blockedAppPauses => device.blockedAppPauses;
  DateTime? get blockNewAppsSince => device.blockNewAppsSince;
  List<String> get newlyBlockedApps => device.newlyBlockedApps;
  bool get blockedAppsNotify => device.blockedAppsNotify;
  List<AppGroup> get appGroups => device.appGroups;
  Map<String, String> get appGroupOf => device.appGroupOf;

  /// What the engines and the service act on: an app whose group is off stays
  /// chosen but leaves the list.
  List<String> get activeAppPackages => _activeApps(appPackages);
  List<String> get activeAppPaths => _activeApps(appPaths);

  List<String> blockedAppsFor({required bool onDesktop}) =>
      _activeApps(onDesktop ? blockedAppPaths : blockedAppPackages);

  /// [app] as the blocked list spells it, a group switched off or not.
  String? blockedApp(String app, {required bool onDesktop}) => _spellingIn(
    onDesktop ? blockedAppPaths : blockedAppPackages,
    app,
    onDesktop,
  );

  List<String> _activeApps(List<String> apps) {
    final off = {
      for (final group in appGroups)
        if (!group.enabled) group.id,
    };
    return [
      for (final app in apps)
        if (!off.contains(appGroupOf[app])) app,
    ];
  }

  /// [apps] under the id of the group each is filed in, in their order.
  /// An ungrouped app is left out.
  Map<String, Set<String>> appsByGroup(Iterable<String> apps) {
    final byGroup = <String, Set<String>>{};
    for (final app in apps) {
      if (appGroupOf[app] case final String id) {
        (byGroup[id] ??= <String>{}).add(app);
      }
    }
    return byGroup;
  }

  Set<String> appsOfGroup(String id) => {
    for (final MapEntry(:key, :value) in appGroupOf.entries)
      if (value == id) key,
  };

  AppGroup? appGroupById(String? id) {
    if (id == null) return null;
    for (final group in appGroups) {
      if (group.id == id) return group;
    }
    return null;
  }

  /// An app whose group is lost counts as ungrouped, not switched off.
  bool isAppGroupEnabled(String? id) => appGroupById(id)?.enabled ?? true;

  bool get strictSplitTunnel => session.apps.strictSplitTunnel;

  List<String> appsFor({required bool onDesktop}) =>
      onDesktop ? activeAppPaths : activeAppPackages;

  /// Whether a non-empty «only these» application list is in force: on the
  /// desktop its processes are routed into the tunnel whatever the site default
  /// does, and on Android they enter it and the default then sends them back.
  bool appsOnlyListed({required bool onDesktop}) =>
      appsEnabled &&
      appsMode == AppsMode.onlyListed &&
      _splitApps(onDesktop: onDesktop).isNotEmpty;

  /// The list as a session takes it: a blocked app goes nowhere, so it is not
  /// one to split by. Matched as [AppRouting] matches.
  Set<String> _splitApps({required bool onDesktop}) =>
      _appKeys(appsFor(onDesktop: onDesktop), onDesktop: onDesktop).difference(
        _appKeys(blockedAppsFor(onDesktop: onDesktop), onDesktop: onDesktop),
      );

  static Set<String> _appKeys(
    Iterable<String> apps, {
    required bool onDesktop,
  }) => {for (final app in apps) onDesktop ? app.toLowerCase() : app};

  /// Under the application lists alone. A blocked app goes nowhere.
  bool sendsAppThroughTunnel(String app, {required bool onDesktop}) =>
      appRouting(onDesktop: onDesktop).sendsThroughTunnel(app);

  /// [sendsAppThroughTunnel] with the lists read once, for asking about many
  /// apps under one policy.
  AppRouting appRouting({required bool onDesktop}) {
    Set<String> keys(List<String> apps) => _appKeys(apps, onDesktop: onDesktop);
    return AppRouting._(
      onDesktop: onDesktop,
      appsEnabled: appsEnabled,
      appsMode: appsMode,
      blocked: keys(blockedAppsFor(onDesktop: onDesktop)),
      listed: _splitApps(onDesktop: onDesktop),
      chosen: keys(onDesktop ? appPaths : appPackages),
    );
  }

  /// [app] as the list spells it, a group switched off or not, null when the
  /// list does not hold it. Windows compares paths without case.
  String? listedApp(String app, {required bool onDesktop}) =>
      _spellingIn(onDesktop ? appPaths : appPackages, app, onDesktop);

  static String? _spellingIn(List<String> apps, String app, bool onDesktop) {
    final wanted = onDesktop ? app.toLowerCase() : app;
    for (final listed in apps) {
      if ((onDesktop ? listed.toLowerCase() : listed) == wanted) return listed;
    }
    return null;
  }

  /// A list that is off, or in the mode that lists nothing, routes nothing.
  bool get appListInForce => appsEnabled && appsMode != AppsMode.all;

  /// Whether the list tells some apps from the rest: an «only these» one with
  /// nothing to act on is no split, and every app goes through the tunnel.
  bool appListActs({required bool onDesktop}) =>
      appListInForce &&
      (appsMode != AppsMode.onlyListed || appsOnlyListed(onDesktop: onDesktop));

  /// Whether some app is left out of the tunnel by the list. One that excepts
  /// nobody acts as a setting and leaves nobody out.
  bool leavesAppsOut({required bool onDesktop}) =>
      appListActs(onDesktop: onDesktop) &&
      _splitApps(onDesktop: onDesktop).isNotEmpty;

  /// Whether sending applications around the tunnel drops what the list holds:
  /// it meant the opposite in the mode it was chosen under.
  bool bypassingAppsReplacesList({required bool onDesktop}) =>
      (onDesktop ? appPaths : appPackages).isNotEmpty &&
      switch (appsMode) {
        AppsMode.allExceptListed => false,
        AppsMode.onlyListed => !appsOnlyListed(onDesktop: onDesktop),
        AppsMode.all => true,
      };

  /// Whether sending [apps] past the tunnel leaves an «only these» list with
  /// nothing to act on, under which every app would go through it.
  bool bypassEmptiesList(Iterable<String> apps, {required bool onDesktop}) =>
      appsOnlyListed(onDesktop: onDesktop) &&
      _appKeys(
        apps,
        onDesktop: onDesktop,
      ).containsAll(_splitApps(onDesktop: onDesktop));

  KillSwitchMode get killSwitch => device.killSwitch;
  bool? get pauseOpensNetwork => device.pauseOpensNetwork;

  /// Only the strict mode blocks while no tunnel is up.
  bool get pauseLeavesNetworkOpen =>
      killSwitch != KillSwitchMode.strict || (pauseOpensNetwork ?? true);

  bool get pauseNeedsAnswer =>
      killSwitch == KillSwitchMode.strict && pauseOpensNetwork == null;

  bool get exhaustionOpensNetwork => device.exhaustionOpensNetwork;

  bool get exhaustionLiftsKillSwitch =>
      killSwitch == KillSwitchMode.strict && exhaustionOpensNetwork;

  List<String> get extraLocalNetworks => device.extraLocalNetworks;
  List<String> get localNetworksInTunnel => device.localNetworksInTunnel;
  bool get localNetworksConnectedOnly => device.localNetworksConnectedOnly;
  List<LocalNetworkRoute> get localNetworkRoutes => device.localNetworkRoutes;
  List<String> get allowedDnsServers => device.allowedDnsServers;
  bool get invisibleOnLan => device.invisibleOnLan;
  bool get checksListUpdates => device.checksListUpdates;
  String? get primaryDns => session.dns.primaryDns;
  String? get secondaryDns => session.dns.secondaryDns;
  bool get useAmneziaDns => session.dns.useAmneziaDns;
  bool get resolveBypassLocally => session.dns.resolveBypassLocally;
  List<ResolverRule> get resolverRules => session.dns.resolverRules;

  /// Under [tunnelOnlyDns] nobody past the tunnel is asked, whoever a rule names.
  List<ResolverRule> get activeResolverRules => [
    for (final rule in resolverRules)
      if (rule.enabled && !(tunnelOnlyDns && rule.asksNetwork)) rule,
  ];

  List<DnsRecord> get dnsRecords => session.dns.records;

  List<DnsRecord> get activeDnsRecords => [
    for (final record in dnsRecords)
      if (record.enabled) record,
  ];

  DnsTransport get dnsTransport => session.dns.dnsTransport;
  bool get systemDns => session.dns.systemDns;
  bool get tunnelOnlyDns => session.dns.tunnelOnlyDns;
  DomainStrategy? get domainStrategy => session.rules.domainStrategy;
  bool get stunInTunnel => session.rules.stunInTunnel;
  bool get stalledToTunnel => session.rules.stalledToTunnel;
  List<String> get favorites => session.rules.favorites;
  Map<String, RuleDirection> get controlRoutes => session.rules.controlRoutes;
  List<TrafficSelector> get selectors => session.rules.selectors;

  /// The direction an imported site list of the original is read into: it
  /// carries none of its own.
  RuleDirection get listedDirection => defaultDirection == RuleDirection.tunnel
      ? RuleDirection.bypass
      : RuleDirection.tunnel;

  List<TrafficRule> get activeRules {
    final off = {
      for (final group in groups)
        if (!group.enabled) group.id,
    };
    return [
      for (final rule in rules)
        if (rule.enabled && !off.contains(rule.groupId)) rule,
    ];
  }

  /// [activeRules] as a session takes them, none while the rules are off.
  List<TrafficRule> get rulesInForce => rulesEnabled ? activeRules : const [];

  /// Where a flow no rule decides goes. The default a policy keeps while its
  /// rules are off acts on nothing.
  RuleDirection get defaultInForce =>
      rulesEnabled ? defaultDirection : RuleDirection.tunnel;

  /// A resolver of the local network is reached past the tunnel alone, so the
  /// names it answers for go past it too. A rule about the same name, on or
  /// off, decides instead.
  List<TrafficRule> get resolverDirections => [
    for (final ResolverRule(:kind, :value, :resolver) in activeResolverRules)
      if ((resolver == networkResolver || isLanHost(resolver)) &&
          !rules.any(
            (rule) =>
                rule.kind == kind && rule.value == value && rule.flow == null,
          ))
        TrafficRule(kind: kind, value: value, direction: RuleDirection.bypass),
  ];

  TrafficPolicy get withoutNetworkResolvers =>
      resolverRules.any((rule) => rule.asksNetwork)
      ? copyWith(
          resolverRules: [
            for (final rule in resolverRules)
              if (!rule.asksNetwork) rule,
          ],
        )
      : this;

  /// [resolverDirections] among the rules, none while the rules are off.
  TrafficPolicy get withResolverDirections {
    final directions = rulesEnabled
        ? resolverDirections
        : const <TrafficRule>[];
    return directions.isEmpty
        ? this
        : copyWith(rules: [...rules, ...directions]);
  }

  /// The base for a layer of rules that acts by a switch of its own: what is
  /// off here does not come back on with it.
  TrafficPolicy get underLayer => rulesEnabled
      ? this
      : copyWith(
          rulesEnabled: true,
          defaultDirection: defaultInForce,
          rules: const [],
          selectors: const [],
        );

  /// What a device with the advanced rules switched off sends: a rule kept
  /// from some flows must not hold for all of them.
  TrafficPolicy get withoutFlowConditions =>
      rules.any((rule) => rule.flow != null)
      ? copyWith(
          rules: [
            for (final rule in rules)
              if (rule.flow == null) rule,
          ],
        )
      : this;

  /// A condition no engine of the session holds to is left out rather than
  /// widened to every flow.
  TrafficPolicy withActingFlows({
    required VpnProtocol? protocol,
    required bool onDesktop,
    required bool routesNames,
  }) {
    bool acts(TrafficRule rule) => flowConditionActs(
      rule,
      protocol: protocol,
      onDesktop: onDesktop,
      routesNames: routesNames,
    );
    return rules.every(acts)
        ? this
        : copyWith(
            rules: [
              for (final rule in rules)
                if (acts(rule)) rule,
            ],
          );
  }

  bool get nothingEntersTheTunnel =>
      defaultInForce.leavesTunnel &&
      !rulesInForce.any((rule) => rule.direction == RuleDirection.tunnel);

  /// The desktop split driver carries the chosen applications by process.
  bool emptiesTunnel({required bool onDesktop}) =>
      nothingEntersTheTunnel &&
      !(onDesktop && appsOnlyListed(onDesktop: onDesktop));

  /// The selector a rule goes out through, null for the session's own way:
  /// none named, one switched off or one no longer there.
  TrafficSelector? selectorOf(TrafficRule rule) {
    if (rule.direction != RuleDirection.tunnel) return null;
    final id = rule.selectorId ?? groupOf(rule.groupId)?.selectorId;
    if (id == null) return null;
    for (final selector in selectors) {
      if (selector.id == id) return selector.enabled ? selector : null;
    }
    return null;
  }

  /// Whether a selector was given sites, whatever of them is in force.
  bool givesSitesTo(String selectorId) =>
      groups.any((group) => group.selectorId == selectorId) ||
      rules.any(
        (rule) =>
            rule.direction == RuleDirection.tunnel &&
            rule.selectorId == selectorId,
      );

  RuleGroup? groupOf(String? id) {
    if (id == null) return null;
    for (final group in groups) {
      if (group.id == id) return group;
    }
    return null;
  }

  /// Recorded by the source of the category that fetched it.
  RuleListFile? ruleListFile(String digest) {
    for (final group in groups) {
      for (final file in group.source?.lists ?? const <RuleListFile>[]) {
        if (file.digest == digest) return file;
      }
    }
    return null;
  }

  /// A rule whose group is lost counts as ungrouped, not disabled.
  bool isGroupEnabled(String? id) => groupOf(id)?.enabled ?? true;

  /// In stored order, which an import merges against. The screen sorts.
  List<TrafficRule> rulesOf(String? groupId) => <TrafficRule>[
    for (final rule in rules)
      if (rule.groupId == groupId) rule,
  ];

  List<TrafficRule> get ungroupedRules => rulesByGroup.ungrouped;

  /// [rules] in one pass, stored order kept: by the id of their category, and
  /// apart those whose category is absent or lost.
  ({Map<String, List<TrafficRule>> byGroup, List<TrafficRule> ungrouped})
  get rulesByGroup {
    final ids = {for (final group in groups) group.id};
    final byGroup = <String, List<TrafficRule>>{};
    final ungrouped = <TrafficRule>[];
    for (final rule in rules) {
      if (rule.groupId case final String id when ids.contains(id)) {
        (byGroup[id] ??= <TrafficRule>[]).add(rule);
      } else {
        ungrouped.add(rule);
      }
    }
    return (byGroup: byGroup, ungrouped: ungrouped);
  }

  TrafficPolicy copyWith({
    bool? rulesEnabled,
    RuleDirection? defaultDirection,
    List<TrafficRule>? rules,
    List<RuleGroup>? groups,
    bool? appsEnabled,
    AppsMode? appsMode,
    List<String>? appPackages,
    List<String>? appPaths,
    List<String>? blockedAppPackages,
    List<String>? blockedAppPaths,
    Map<String, AppBlockNetwork>? blockedAppNetworks,
    Map<String, DateTime>? blockedAppPauses,
    ({DateTime? since})? blockNewApps,
    List<String>? newlyBlockedApps,
    bool? blockedAppsNotify,
    List<AppGroup>? appGroups,
    Map<String, String>? appGroupOf,
    bool? strictSplitTunnel,
    List<String>? extraLocalNetworks,
    List<String>? localNetworksInTunnel,
    bool? localNetworksConnectedOnly,
    List<LocalNetworkRoute>? localNetworkRoutes,
    KillSwitchMode? killSwitch,
    bool? pauseOpensNetwork,
    bool? exhaustionOpensNetwork,
    List<String>? allowedDnsServers,
    bool? invisibleOnLan,
    bool? checksListUpdates,
    ({String? primary, String? secondary})? resolvers,
    bool? useAmneziaDns,
    bool? resolveBypassLocally,
    List<ResolverRule>? resolverRules,
    List<DnsRecord>? dnsRecords,
    DnsTransport? dnsTransport,
    bool? systemDns,
    bool? tunnelOnlyDns,
    DomainStrategy? domainStrategy,
    bool? stunInTunnel,
    bool? stalledToTunnel,
    List<String>? favorites,
    Map<String, RuleDirection>? controlRoutes,
    List<TrafficSelector>? selectors,
  }) => TrafficPolicy(
    rulesEnabled: rulesEnabled ?? this.rulesEnabled,
    defaultDirection: defaultDirection ?? this.defaultDirection,
    rules: rules ?? this.rules,
    groups: groups ?? this.groups,
    appsEnabled: appsEnabled ?? this.appsEnabled,
    appsMode: appsMode ?? this.appsMode,
    appPackages: appPackages ?? this.appPackages,
    appPaths: appPaths ?? this.appPaths,
    blockedAppPackages: blockedAppPackages ?? this.blockedAppPackages,
    blockedAppPaths: blockedAppPaths ?? this.blockedAppPaths,
    blockedAppNetworks: blockedAppNetworks ?? this.blockedAppNetworks,
    blockedAppPauses: blockedAppPauses ?? this.blockedAppPauses,
    blockNewAppsSince: blockNewApps == null
        ? blockNewAppsSince
        : blockNewApps.since,
    newlyBlockedApps: newlyBlockedApps ?? this.newlyBlockedApps,
    blockedAppsNotify: blockedAppsNotify ?? this.blockedAppsNotify,
    appGroups: appGroups ?? this.appGroups,
    appGroupOf: appGroupOf ?? this.appGroupOf,
    strictSplitTunnel: strictSplitTunnel ?? this.strictSplitTunnel,
    extraLocalNetworks: extraLocalNetworks ?? this.extraLocalNetworks,
    localNetworksInTunnel: localNetworksInTunnel ?? this.localNetworksInTunnel,
    localNetworksConnectedOnly:
        localNetworksConnectedOnly ?? this.localNetworksConnectedOnly,
    localNetworkRoutes: localNetworkRoutes ?? this.localNetworkRoutes,
    killSwitch: killSwitch ?? this.killSwitch,
    pauseOpensNetwork: pauseOpensNetwork ?? this.pauseOpensNetwork,
    exhaustionOpensNetwork:
        exhaustionOpensNetwork ?? this.exhaustionOpensNetwork,
    allowedDnsServers: allowedDnsServers ?? this.allowedDnsServers,
    invisibleOnLan: invisibleOnLan ?? this.invisibleOnLan,
    checksListUpdates: checksListUpdates ?? this.checksListUpdates,
    primaryDns: resolvers == null ? primaryDns : resolvers.primary,
    secondaryDns: resolvers == null ? secondaryDns : resolvers.secondary,
    useAmneziaDns: useAmneziaDns ?? this.useAmneziaDns,
    resolveBypassLocally: resolveBypassLocally ?? this.resolveBypassLocally,
    resolverRules: resolverRules ?? this.resolverRules,
    dnsRecords: dnsRecords ?? this.dnsRecords,
    dnsTransport: dnsTransport ?? this.dnsTransport,
    systemDns: systemDns ?? this.systemDns,
    tunnelOnlyDns: tunnelOnlyDns ?? this.tunnelOnlyDns,
    domainStrategy: domainStrategy ?? this.domainStrategy,
    stunInTunnel: stunInTunnel ?? this.stunInTunnel,
    stalledToTunnel: stalledToTunnel ?? this.stalledToTunnel,
    favorites: favorites ?? this.favorites,
    controlRoutes: controlRoutes ?? this.controlRoutes,
    selectors: selectors ?? this.selectors,
  );
}

const int favoritesLimit = 20;

/// Where an app goes under the application lists alone. Desktop paths are
/// compared without case.
final class AppRouting {
  const AppRouting._({
    required this._onDesktop,
    required this._appsEnabled,
    required this._appsMode,
    required this._blocked,
    required this._listed,
    required this._chosen,
  });

  final bool _onDesktop;
  final bool _appsEnabled;
  final AppsMode _appsMode;
  final Set<String> _blocked;
  final Set<String> _listed;
  final Set<String> _chosen;

  /// [TrafficPolicy.listedApp] without the spelling: an app whose group is off
  /// is still chosen.
  bool isChosen(String app) =>
      _chosen.contains(_onDesktop ? app.toLowerCase() : app);

  bool sendsThroughTunnel(String app) => sendsGroupThroughTunnel([app]);

  /// For the packages of one Android uid, where the system lets one that is
  /// listed or blocked decide for all.
  bool sendsGroupThroughTunnel(Iterable<String> apps) {
    final keys = {for (final app in apps) _onDesktop ? app.toLowerCase() : app};
    if (keys.any(_blocked.contains)) return false;
    if (!_appsEnabled) return true;
    return switch (_appsMode) {
      AppsMode.all => true,
      AppsMode.onlyListed => _listed.isEmpty || keys.any(_listed.contains),
      AppsMode.allExceptListed => !keys.any(_listed.contains),
    };
  }
}
