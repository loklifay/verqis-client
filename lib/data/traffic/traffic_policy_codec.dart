import '../../domain/icons/chosen_icon.dart';
import '../../domain/traffic/held_update.dart';
import '../../domain/traffic/rule_draft.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../domain/traffic/traffic_selector.dart';
import '../config/json_read.dart';
import 'local_network_set.dart';
import 'program_path.dart';

/// The port's own document: a rule carrying its own direction does not fit the
/// original's route mode plus two host lists.
abstract final class PolicyKeys {
  static const String policy = 'Conf/trafficPolicy';

  static const String rulesEnabled = 'rulesEnabled';
  static const String defaultDirection = 'defaultDirection';
  static const String rules = 'rules';
  static const String groups = 'groups';
  static const String selectors = 'selectors';
  static const String selectorId = 'selectorId';
  static const String mode = 'mode';
  static const String serverIds = 'serverIds';
  static const String autoPick = 'autoPick';
  static const String probeUrl = 'probeUrl';
  static const String match = 'match';
  static const String appsEnabled = 'appsEnabled';
  static const String appsMode = 'appsMode';
  static const String appPackages = 'appPackages';
  static const String appPaths = 'appPaths';
  static const String blockedAppPackages = 'blockedAppPackages';
  static const String blockedAppPaths = 'blockedAppPaths';
  static const String blockedAppNetworks = 'blockedAppNetworks';
  static const String blockedAppPauses = 'blockedAppPauses';
  static const String blockNewAppsSince = 'blockNewAppsSince';
  static const String newlyBlockedApps = 'newlyBlockedApps';
  static const String blockedAppsNotify = 'blockedAppsNotify';
  static const String appGroups = 'appGroups';
  static const String appGroupOf = 'appGroupOf';
  static const String strictSplitTunnel = 'strictSplitTunnel';
  static const String extraLocalNetworks = 'extraLocalNetworks';
  static const String localNetworksInTunnel = 'localNetworksInTunnel';
  static const String localNetworksConnectedOnly = 'localNetworksConnectedOnly';
  static const String localNetworkRoutes = 'localNetworkRoutes';
  static const String network = 'network';
  static const String gateway = 'gateway';

  /// The single list before packages and paths were split, read and never
  /// written.
  static const String legacyApps = 'apps';
  static const String killSwitch = 'killSwitch';
  static const String pauseOpensNetwork = 'pauseOpensNetwork';
  static const String exhaustionOpensNetwork = 'exhaustionOpensNetwork';
  static const String allowedDnsServers = 'allowedDnsServers';
  static const String invisibleOnLan = 'invisibleOnLan';
  static const String primaryDns = 'primaryDns';
  static const String secondaryDns = 'secondaryDns';
  static const String useAmneziaDns = 'useAmneziaDns';
  static const String resolveBypassLocally = 'resolveBypassLocally';
  static const String resolverRules = 'resolverRules';
  static const String resolver = 'resolver';
  static const String dnsRecords = 'dnsRecords';
  static const String ipv4 = 'ipv4';
  static const String ipv6 = 'ipv6';
  static const String dnsTransport = 'dnsTransport';
  static const String systemDns = 'systemDns';
  static const String tunnelOnlyDns = 'tunnelOnlyDns';
  static const String domainStrategy = 'domainStrategy';
  static const String stunInTunnel = 'stunInTunnel';
  static const String stalledToTunnel = 'stalledToTunnel';
  static const String favorites = 'favorites';
  static const String controlRoutes = 'controlRoutes';
  static const String checksListUpdates = 'checksListUpdates';

  static const String kind = 'kind';
  static const String value = 'value';
  static const String direction = 'direction';
  static const String enabled = 'enabled';
  static const String groupId = 'groupId';
  static const String ports = 'ports';
  static const String id = 'id';
  static const String name = 'name';
  static const String icon = 'icon';

  static const String source = 'source';
  static const String url = 'url';
  static const String schedule = 'schedule';
  static const String viaTunnel = 'viaTunnel';
  static const String updatedAt = 'updatedAt';
  static const String failure = 'failure';
  static const String lists = 'lists';
  static const String digest = 'digest';
  static const String names = 'names';
  static const String zones = 'zones';
  static const String table = 'table';
}

/// Read only from a document without a policy of ours, such as a backup of the
/// original.
abstract final class LegacyPolicyKeys {
  static const String routeMode = 'Conf/routeMode';
  static const String forwardSites = 'Conf/ForwardSites';
  static const String exceptSites = 'Conf/ExceptSites';
  static const String sitesEnabled = 'Conf/sitesSplitTunnelingEnabled';
  static const String appsRouteMode = 'Conf/appsRouteMode';
  static const String forwardApps = 'Conf/ForwardApps';
  static const String exceptApps = 'Conf/ExceptApps';
  static const String appsEnabled = 'Conf/appsSplitTunnelingEnabled';
  static const String allowedDnsServers = 'Conf/allowedDnsServers';
  static const String primaryDns = 'Conf/primaryDns';
  static const String secondaryDns = 'Conf/secondaryDns';
  static const String useAmneziaDns = 'Conf/useAmneziaDns';
  static const String killSwitchEnabled = 'Conf/killSwitchEnabled';
  static const String strictKillSwitch = 'Conf/strictKillSwitchEnabled';
}

/// Flat: the parts spread side by side, so the document reads as it always did.
Map<String, Object?> encodeTrafficPolicy(TrafficPolicy policy) => {
  ...encodeSessionRules(policy.session.rules),
  ...encodeSessionApps(policy.session.apps),
  ...encodeDevicePolicy(policy.device),
  ...encodeSessionDns(policy.session.dns),
};

TrafficPolicy decodeTrafficPolicy(Map<String, Object?> json) =>
    TrafficPolicy.of(
      device: _decodeDevicePolicy(json),
      session: SessionPolicy(
        rules: decodeSessionRules(json),
        apps: decodeSessionApps(
          json,
          blockedPackages: _blockedAppPackages(json),
          blockedPaths: _blockedAppPaths(json),
        ),
        dns: decodeSessionDns(json),
      ),
    );

Map<String, Object?> encodeSessionRules(
  SessionRules rules,
) => <String, Object?>{
  PolicyKeys.rulesEnabled: rules.rulesEnabled,
  PolicyKeys.defaultDirection: rules.defaultDirection.name,
  PolicyKeys.rules: [for (final rule in rules.rules) _encodeRule(rule)],
  PolicyKeys.groups: [for (final group in rules.groups) _encodeGroup(group)],
  PolicyKeys.domainStrategy: ?rules.domainStrategy?.name,
  PolicyKeys.stunInTunnel: rules.stunInTunnel,
  PolicyKeys.stalledToTunnel: rules.stalledToTunnel,
  if (rules.favorites.isNotEmpty) PolicyKeys.favorites: rules.favorites,
  if (rules.controlRoutes.isNotEmpty)
    PolicyKeys.controlRoutes: {
      for (final MapEntry(:key, :value) in rules.controlRoutes.entries)
        key: value.name,
    },
  if (rules.selectors.isNotEmpty)
    PolicyKeys.selectors: [
      for (final selector in rules.selectors) _encodeSelector(selector),
    ],
};

SessionRules decodeSessionRules(Map<String, Object?> json) => SessionRules(
  rulesEnabled: readBool(json, PolicyKeys.rulesEnabled) ?? false,
  defaultDirection:
      enumNamed(
        RuleDirection.values,
        readString(json, PolicyKeys.defaultDirection),
      ) ??
      RuleDirection.tunnel,
  rules: [
    for (final entry in readObjectList(json, PolicyKeys.rules))
      if (_decodeRule(entry) case final TrafficRule rule) rule,
  ],
  groups: [
    for (final entry in readObjectList(json, PolicyKeys.groups))
      if (_decodeGroup(entry) case final RuleGroup group) group,
  ],
  domainStrategy: enumNamed(
    DomainStrategy.values,
    readString(json, PolicyKeys.domainStrategy),
  ),
  stunInTunnel: readBool(json, PolicyKeys.stunInTunnel) ?? true,
  stalledToTunnel: readBool(json, PolicyKeys.stalledToTunnel) ?? false,
  favorites: acceptedFavorites(readStringList(json, PolicyKeys.favorites)),
  controlRoutes: _controlRoutes(json),
  selectors: [
    for (final entry in readObjectList(json, PolicyKeys.selectors))
      if (_decodeSelector(entry) case final TrafficSelector selector) selector,
  ],
);

/// Routes of favorites alone. A way past the tunnel another build wrote as
/// [RuleDirection.bypassDpi] reads as the plain one.
Map<String, RuleDirection> _controlRoutes(Map<String, Object?> json) {
  final stored = readObject(json, PolicyKeys.controlRoutes);
  return {
    for (final name in acceptedFavorites(
      readStringList(json, PolicyKeys.favorites),
    ))
      name: ?enumNamed(
        RuleDirection.values,
        readString(stored, name),
      )?.withoutTheBypass(enabled: false),
  };
}

Map<String, Object?> _encodeSelector(TrafficSelector selector) =>
    <String, Object?>{
      PolicyKeys.id: selector.id,
      PolicyKeys.name: selector.name,
      PolicyKeys.enabled: selector.enabled,
      PolicyKeys.mode: selector.mode.name,
      PolicyKeys.serverIds: selector.serverIds,
      PolicyKeys.autoPick: selector.autoPick.name,
      PolicyKeys.probeUrl: ?selector.probeUrl,
      PolicyKeys.match: selector.match.name,
      PolicyKeys.appPackages: selector.appPackages,
      PolicyKeys.appPaths: selector.appPaths,
    };

/// A mode or a pick a newer build wrote is read as the default, not refused:
/// the selector and the rules pointing at it stay.
TrafficSelector? _decodeSelector(Map<String, Object?> json) {
  final id = readString(json, PolicyKeys.id);
  final name = readString(json, PolicyKeys.name);
  if (id == null || name == null) return null;
  return TrafficSelector(
    id: id,
    name: name,
    enabled: readBool(json, PolicyKeys.enabled) ?? true,
    mode:
        enumNamed(SelectorMode.values, readString(json, PolicyKeys.mode)) ??
        SelectorMode.auto,
    serverIds: readStringList(json, PolicyKeys.serverIds),
    autoPick:
        enumNamed(
          SelectorAutoPick.values,
          readString(json, PolicyKeys.autoPick),
        ) ??
        SelectorAutoPick.session,
    probeUrl: readString(json, PolicyKeys.probeUrl),
    match:
        enumNamed(SelectorMatch.values, readString(json, PolicyKeys.match)) ??
        SelectorMatch.any,
    appPackages: readStringList(json, PolicyKeys.appPackages),
    appPaths: readStringList(json, PolicyKeys.appPaths),
  );
}

Map<String, Object?> encodeSessionApps(SessionApps apps) => <String, Object?>{
  PolicyKeys.appsEnabled: apps.appsEnabled,
  PolicyKeys.appsMode: apps.appsMode.name,
  PolicyKeys.appPackages: apps.appPackages,
  PolicyKeys.appPaths: apps.appPaths,
  PolicyKeys.strictSplitTunnel: apps.strictSplitTunnel,
};

/// An app also blocked is left out of the list: the block wins.
SessionApps decodeSessionApps(
  Map<String, Object?> json, {
  List<String> blockedPackages = const [],
  List<String> blockedPaths = const [],
}) => SessionApps(
  appsEnabled: readBool(json, PolicyKeys.appsEnabled) ?? false,
  appsMode:
      enumNamed(AppsMode.values, readString(json, PolicyKeys.appsMode)) ??
      AppsMode.allExceptListed,
  appPackages: _appPackages(json, blockedPackages),
  appPaths: _appPaths(json, blockedPaths),
  // On by default, so a policy stored before the feature existed is guarded.
  strictSplitTunnel: readBool(json, PolicyKeys.strictSplitTunnel) ?? true,
);

Map<String, Object?> encodeDevicePolicy(
  DevicePolicy device,
) => <String, Object?>{
  if (device.blockedAppPackages.isNotEmpty)
    PolicyKeys.blockedAppPackages: device.blockedAppPackages,
  if (device.blockedAppPaths.isNotEmpty)
    PolicyKeys.blockedAppPaths: device.blockedAppPaths,
  if (device.blockedAppNetworks.isNotEmpty)
    PolicyKeys.blockedAppNetworks: {
      for (final MapEntry(:key, :value) in device.blockedAppNetworks.entries)
        key: value.name,
    },
  if (device.blockedAppPauses.isNotEmpty)
    PolicyKeys.blockedAppPauses: {
      for (final MapEntry(:key, :value) in device.blockedAppPauses.entries)
        key: value.millisecondsSinceEpoch,
    },
  if (device.blockNewAppsSince case final since?)
    PolicyKeys.blockNewAppsSince: since.millisecondsSinceEpoch,
  if (device.newlyBlockedApps.isNotEmpty)
    PolicyKeys.newlyBlockedApps: device.newlyBlockedApps,
  if (device.blockedAppsNotify) PolicyKeys.blockedAppsNotify: true,
  if (device.appGroups.isNotEmpty) ...{
    PolicyKeys.appGroups: [
      for (final group in device.appGroups)
        <String, Object?>{
          PolicyKeys.id: group.id,
          PolicyKeys.name: group.name,
          PolicyKeys.enabled: group.enabled,
          PolicyKeys.icon: ?group.icon?.storedValue,
        },
    ],
    PolicyKeys.appGroupOf: device.appGroupOf,
  },
  if (device.extraLocalNetworks.isNotEmpty)
    PolicyKeys.extraLocalNetworks: device.extraLocalNetworks,
  if (device.localNetworksInTunnel.isNotEmpty)
    PolicyKeys.localNetworksInTunnel: device.localNetworksInTunnel,
  PolicyKeys.localNetworksConnectedOnly: device.localNetworksConnectedOnly,
  if (device.localNetworkRoutes.isNotEmpty)
    PolicyKeys.localNetworkRoutes: [
      for (final route in device.localNetworkRoutes)
        {PolicyKeys.network: route.network, PolicyKeys.gateway: route.gateway},
    ],
  PolicyKeys.killSwitch: device.killSwitch.name,
  // Absent means not yet asked.
  if (device.pauseOpensNetwork != null)
    PolicyKeys.pauseOpensNetwork: device.pauseOpensNetwork,
  PolicyKeys.exhaustionOpensNetwork: device.exhaustionOpensNetwork,
  PolicyKeys.allowedDnsServers: device.allowedDnsServers,
  PolicyKeys.invisibleOnLan: device.invisibleOnLan,
  PolicyKeys.checksListUpdates: device.checksListUpdates,
};

/// Read from the flat document, whose application lists decide which group
/// memberships still stand.
DevicePolicy _decodeDevicePolicy(Map<String, Object?> json) {
  final extraLocalNetworks = acceptedExtraLocalNetworks(
    readStringList(json, PolicyKeys.extraLocalNetworks),
  );
  return DevicePolicy(
    blockedAppPackages: _blockedAppPackages(json),
    blockedAppPaths: _blockedAppPaths(json),
    blockedAppNetworks: _blockedAppNetworks(json),
    blockedAppPauses: _blockedAppPauses(json),
    blockNewAppsSince: switch (readInt(json, PolicyKeys.blockNewAppsSince)) {
      final int millis => DateTime.fromMillisecondsSinceEpoch(
        millis,
        isUtc: true,
      ),
      null => null,
    },
    newlyBlockedApps: _newlyBlockedApps(json),
    blockedAppsNotify: readBool(json, PolicyKeys.blockedAppsNotify) ?? false,
    appGroups: _appGroups(json),
    appGroupOf: _appGroupOf(json),
    extraLocalNetworks: extraLocalNetworks,
    localNetworksInTunnel: acceptedLocalNetworksInTunnel(
      readStringList(json, PolicyKeys.localNetworksInTunnel),
      extraLocalNetworks,
    ),
    localNetworksConnectedOnly:
        readBool(json, PolicyKeys.localNetworksConnectedOnly) ?? false,
    localNetworkRoutes: acceptedLocalNetworkRoutes([
      for (final entry in readObjectList(json, PolicyKeys.localNetworkRoutes))
        if ((
              readString(entry, PolicyKeys.network),
              readString(entry, PolicyKeys.gateway),
            )
            case (final String network, final String gateway))
          LocalNetworkRoute(network: network, gateway: gateway),
    ]),
    killSwitch:
        enumNamed(
          KillSwitchMode.values,
          readString(json, PolicyKeys.killSwitch),
        ) ??
        KillSwitchMode.off,
    pauseOpensNetwork: readBool(json, PolicyKeys.pauseOpensNetwork),
    exhaustionOpensNetwork:
        readBool(json, PolicyKeys.exhaustionOpensNetwork) ?? true,
    allowedDnsServers: readStringList(json, PolicyKeys.allowedDnsServers),
    invisibleOnLan: readBool(json, PolicyKeys.invisibleOnLan) ?? false,
    checksListUpdates: readBool(json, PolicyKeys.checksListUpdates) ?? true,
  );
}

Map<String, Object?> encodeSessionDns(SessionDns dns) => <String, Object?>{
  if (dns.primaryDns != null) PolicyKeys.primaryDns: dns.primaryDns,
  if (dns.secondaryDns != null) PolicyKeys.secondaryDns: dns.secondaryDns,
  PolicyKeys.useAmneziaDns: dns.useAmneziaDns,
  PolicyKeys.resolveBypassLocally: dns.resolveBypassLocally,
  PolicyKeys.resolverRules: [
    for (final rule in dns.resolverRules) _encodeResolverRule(rule),
  ],
  PolicyKeys.dnsRecords: [
    for (final record in dns.records)
      <String, Object?>{
        ...encodeDnsRecord(record),
        PolicyKeys.enabled: record.enabled,
      },
  ],
  PolicyKeys.dnsTransport: dns.dnsTransport.name,
  PolicyKeys.systemDns: dns.systemDns,
  PolicyKeys.tunnelOnlyDns: dns.tunnelOnlyDns,
};

SessionDns decodeSessionDns(Map<String, Object?> json) => SessionDns(
  primaryDns: readString(json, PolicyKeys.primaryDns),
  secondaryDns: readString(json, PolicyKeys.secondaryDns),
  useAmneziaDns: readBool(json, PolicyKeys.useAmneziaDns) ?? true,
  resolveBypassLocally: readBool(json, PolicyKeys.resolveBypassLocally) ?? true,
  resolverRules: [
    for (final entry in readObjectList(json, PolicyKeys.resolverRules))
      if (_decodeResolverRule(entry) case final ResolverRule rule) rule,
  ],
  records: _decodeDnsRecords(json),
  // An unknown word reads as plain, so the screen never promises encryption.
  dnsTransport:
      enumNamed(
        DnsTransport.values,
        readString(json, PolicyKeys.dnsTransport),
      ) ??
      DnsTransport.plain,
  systemDns: readBool(json, PolicyKeys.systemDns) ?? false,
  tunnelOnlyDns: readBool(json, PolicyKeys.tunnelOnlyDns) ?? false,
);

/// Our object, or else the original's flat settings. The one reading shared by
/// the store, the backup and the application list file.
TrafficPolicy readStoredPolicy(Map<String, Object?> document) {
  final stored = document[PolicyKeys.policy];
  return stored is Map<String, Object?>
      ? decodeTrafficPolicy(stored)
      : decodeLegacyPolicy(document);
}

/// `routeMode` 1 is «only the listed sites through the VPN», 2 «all except
/// them», 0 «all of it».
TrafficPolicy decodeLegacyPolicy(Map<String, Object?> settings) {
  final mode = readInt(settings, LegacyPolicyKeys.routeMode) ?? 0;
  final listed = mode == 2 ? RuleDirection.bypass : RuleDirection.tunnel;
  final sites = readObject(
    settings,
    mode == 2 ? LegacyPolicyKeys.exceptSites : LegacyPolicyKeys.forwardSites,
  );

  final rules = <TrafficRule>[];
  for (final entry in sites.entries) {
    // The original's resolved addresses are dropped: a name is matched as one.
    final rule = siteRule(host: entry.key, direction: listed);
    if (rule != null) rules.add(rule);
  }

  final strict = readBool(settings, LegacyPolicyKeys.strictKillSwitch) ?? false;
  final soft = readBool(settings, LegacyPolicyKeys.killSwitchEnabled) ?? false;

  return TrafficPolicy(
    rulesEnabled: readBool(settings, LegacyPolicyKeys.sitesEnabled) ?? false,
    defaultDirection: mode == 1 ? RuleDirection.bypass : RuleDirection.tunnel,
    rules: rules,
    appsEnabled: readBool(settings, LegacyPolicyKeys.appsEnabled) ?? false,
    appsMode: (readInt(settings, LegacyPolicyKeys.appsRouteMode) ?? 0) == 1
        ? AppsMode.onlyListed
        : AppsMode.allExceptListed,
    appPackages: _legacyApps(settings, _legacyAppsKey(settings), 'packageName'),
    appPaths: _programPaths(
      _legacyApps(settings, _legacyAppsKey(settings), 'appPath'),
    ),
    killSwitch: strict
        ? KillSwitchMode.strict
        : (soft ? KillSwitchMode.soft : KillSwitchMode.off),
    allowedDnsServers: readStringList(
      settings,
      LegacyPolicyKeys.allowedDnsServers,
    ),
    primaryDns: readString(settings, LegacyPolicyKeys.primaryDns),
    secondaryDns: readString(settings, LegacyPolicyKeys.secondaryDns),
    useAmneziaDns: readBool(settings, LegacyPolicyKeys.useAmneziaDns) ?? true,
  );
}

Map<String, Object?> _encodeGroup(RuleGroup group) => <String, Object?>{
  PolicyKeys.id: group.id,
  PolicyKeys.name: group.name,
  PolicyKeys.enabled: group.enabled,
  if (group.source case final RuleSource source)
    PolicyKeys.source: _encodeSource(source),
  PolicyKeys.icon: ?group.icon?.storedValue,
  PolicyKeys.selectorId: ?group.selectorId,
};

RuleGroup? _decodeGroup(Map<String, Object?> json) {
  final id = readString(json, PolicyKeys.id);
  final name = readString(json, PolicyKeys.name);
  if (id == null || name == null) return null;
  return RuleGroup(
    id: id,
    name: name,
    enabled: readBool(json, PolicyKeys.enabled) ?? true,
    source: _decodeSource(readObject(json, PolicyKeys.source)),
    icon: ChosenIcon.parse(readString(json, PolicyKeys.icon)),
    selectorId: readString(json, PolicyKeys.selectorId),
  );
}

Map<String, Object?> _encodeSource(RuleSource source) => <String, Object?>{
  PolicyKeys.url: source.url,
  PolicyKeys.direction: source.direction.name,
  PolicyKeys.schedule: source.schedule.name,
  PolicyKeys.viaTunnel: source.viaTunnel,
  PolicyKeys.updatedAt: ?source.updatedAt?.toIso8601String(),
  PolicyKeys.failure: ?source.failure?.name,
  if (source.lists.isNotEmpty)
    PolicyKeys.lists: [for (final file in source.lists) _encodeListFile(file)],
};

/// A fetched set outside any policy, in the words the policy keeps it in.
Map<String, Object?> encodeRuleListSet(RuleListSet set) => <String, Object?>{
  PolicyKeys.lists: [
    for (final (:direction, :file, :table) in set.lists)
      {
        PolicyKeys.direction: direction.name,
        PolicyKeys.table: ?table,
        ..._encodeListFile(file),
      },
  ],
  PolicyKeys.rules: [for (final rule in set.inline) _encodeRule(rule)],
};

/// Null where a list of the set does not read, since the rest of it is not the
/// set that was fetched.
RuleListSet? decodeRuleListSet(Map<String, Object?> json) {
  final lists = <RuleListPart>[];
  for (final entry in readObjectList(json, PolicyKeys.lists)) {
    final file = _decodeListFile(entry);
    final direction = enumNamed(
      RuleDirection.values,
      readString(entry, PolicyKeys.direction),
    );
    if (file == null || direction == null) return null;
    lists.add((
      direction: direction,
      file: file,
      table: readString(entry, PolicyKeys.table),
    ));
  }
  return RuleListSet(
    lists: lists,
    inline: [
      for (final entry in readObjectList(json, PolicyKeys.rules))
        if (_decodeRule(entry) case final TrafficRule rule) rule,
    ],
  );
}

Map<String, Object?> _encodeListFile(RuleListFile file) => <String, Object?>{
  PolicyKeys.digest: file.digest,
  PolicyKeys.names: file.names,
  PolicyKeys.zones: {
    for (final MapEntry(key: depth, value: count) in file.zones.entries)
      '$depth': count,
  },
};

/// Null for an entry without a digest, whose rule no engine could read.
RuleListFile? _decodeListFile(Map<String, Object?> json) {
  final digest = normalizeRuleValue(
    RuleKind.list,
    readString(json, PolicyKeys.digest) ?? '',
  );
  if (digest == null) return null;
  return RuleListFile(
    digest: digest,
    names: readInt(json, PolicyKeys.names) ?? 0,
    zones: {
      for (final MapEntry(:key, :value) in readObject(
        json,
        PolicyKeys.zones,
      ).entries)
        if ((int.tryParse(key), value) case (final int depth, final int count))
          depth: count,
    },
  );
}

/// An unreadable address leaves a hand-filled group whose rules still act.
RuleSource? _decodeSource(Map<String, Object?> json) {
  final url = readString(json, PolicyKeys.url);
  if (url == null || ruleSourceUrl(url) == null) return null;
  final updatedAt = readString(json, PolicyKeys.updatedAt);
  return RuleSource(
    url: url,
    direction:
        enumNamed(
          RuleDirection.values,
          readString(json, PolicyKeys.direction),
        ) ??
        RuleDirection.bypass,
    schedule:
        enumNamed(
          RuleSourceSchedule.values,
          readString(json, PolicyKeys.schedule),
        ) ??
        RuleSourceSchedule.daily,
    viaTunnel: readBool(json, PolicyKeys.viaTunnel) ?? false,
    updatedAt: updatedAt == null ? null : DateTime.tryParse(updatedAt),
    failure: enumNamed(
      RuleSourceFailure.values,
      readString(json, PolicyKeys.failure),
    ),
    lists: [
      for (final entry in readObjectList(json, PolicyKeys.lists))
        if (_decodeListFile(entry) case final RuleListFile file) file,
    ],
  );
}

Map<String, Object?> _encodeResolverRule(ResolverRule rule) =>
    <String, Object?>{
      PolicyKeys.kind: rule.kind.name,
      PolicyKeys.value: rule.value,
      PolicyKeys.resolver: rule.resolver,
      PolicyKeys.enabled: rule.enabled,
    };

/// Dropped rather than refused, so one bad row does not cost the policy.
ResolverRule? _decodeResolverRule(Map<String, Object?> json) {
  final rule = parseResolverRule(
    kind:
        enumNamed(RuleKind.values, readString(json, PolicyKeys.kind)) ??
        RuleKind.zone,
    value: readString(json, PolicyKeys.value) ?? '',
    resolver: readString(json, PolicyKeys.resolver) ?? '',
  );
  return rule?.copyWith(enabled: readBool(json, PolicyKeys.enabled) ?? true);
}

/// As a session config carries it too, which holds only the enabled ones.
Map<String, Object?> encodeDnsRecord(DnsRecord record) => <String, Object?>{
  PolicyKeys.name: record.name,
  PolicyKeys.ipv4: ?record.ipv4,
  PolicyKeys.ipv6: ?record.ipv6,
};

/// The first of each name, a bad row dropped as [_decodeResolverRule] does.
List<DnsRecord> _decodeDnsRecords(Map<String, Object?> json) {
  final names = <String>{};
  return [
    for (final entry in readObjectList(json, PolicyKeys.dnsRecords))
      if (parseDnsRecord(
            name: readString(entry, PolicyKeys.name) ?? '',
            ipv4: readString(entry, PolicyKeys.ipv4),
            ipv6: readString(entry, PolicyKeys.ipv6),
            enabled: readBool(entry, PolicyKeys.enabled) ?? true,
          )
          case final DnsRecord record when names.add(record.name))
        record,
  ];
}

Map<String, Object?> _encodeRule(TrafficRule rule) => <String, Object?>{
  PolicyKeys.kind: rule.kind.name,
  PolicyKeys.value: rule.value,
  PolicyKeys.direction: rule.direction.name,
  PolicyKeys.enabled: rule.enabled,
  if (rule.groupId != null) PolicyKeys.groupId: rule.groupId,
  PolicyKeys.table: ?rule.table,
  PolicyKeys.selectorId: ?rule.selectorId,
  ...?encodeFlowCondition(rule.flow),
};

/// Under the same keys in storage and on the wire to the engines.
Map<String, Object?>? encodeFlowCondition(FlowCondition? flow) =>
    switch (flow) {
      null => null,
      FlowCondition(:final network, :final portsText) => <String, Object?>{
        PolicyKeys.network: ?network?.name,
        if (portsText.isNotEmpty) PolicyKeys.ports: portsText,
      },
    };

TrafficRule? _decodeRule(Map<String, Object?> json) {
  final kind = enumNamed(RuleKind.values, readString(json, PolicyKeys.kind));
  final value = readString(json, PolicyKeys.value);
  if (kind == null || value == null) return null;
  // Without its condition the rule would hold for every flow it was kept from.
  final ports = parseRulePorts(readString(json, PolicyKeys.ports) ?? '');
  final networkName = readString(json, PolicyKeys.network);
  final network = enumNamed(RuleNetwork.values, networkName);
  if (!ports.isValid || (networkName != null && network == null)) return null;
  final flow = FlowCondition.of(network: network, ports: ports.ranges);
  if (kind == RuleKind.list &&
      (flow != null || normalizeRuleValue(kind, value) == null)) {
    return null;
  }

  return TrafficRule(
    kind: kind,
    value: value,
    direction:
        enumNamed(
          RuleDirection.values,
          readString(json, PolicyKeys.direction),
        ) ??
        RuleDirection.tunnel,
    enabled: readBool(json, PolicyKeys.enabled) ?? true,
    groupId: readString(json, PolicyKeys.groupId),
    table: readString(json, PolicyKeys.table),
    flow: flow,
    selectorId: readString(json, PolicyKeys.selectorId),
  );
}

String _legacyAppsKey(Map<String, Object?> settings) =>
    (readInt(settings, LegacyPolicyKeys.appsRouteMode) ?? 0) == 1
    ? LegacyPolicyKeys.forwardApps
    : LegacyPolicyKeys.exceptApps;

/// The original's entries carry both `packageName` and `appPath`.
List<String> _legacyApps(
  Map<String, Object?> settings,
  String key,
  String field,
) => [
  for (final entry in readObjectList(settings, key))
    if (readString(entry, field) case final String value) value,
];

/// The legacy single list is split by the path separator no package has. An
/// app a hand-edited document both chooses and blocks stays blocked.
List<String> _appPackages(Map<String, Object?> json, List<String> blocking) {
  final blocked = blocking.toSet();
  return [
    for (final entry in [
      ...readStringList(json, PolicyKeys.appPackages),
      for (final entry in readStringList(json, PolicyKeys.legacyApps))
        if (!_looksLikeAPath(entry)) entry,
    ])
      if (!blocked.contains(entry)) entry,
  ];
}

List<String> _appPaths(Map<String, Object?> json, List<String> blocking) {
  final blocked = {for (final path in blocking) programKey(path)};
  return [
    for (final path in _programPaths([
      ...readStringList(json, PolicyKeys.appPaths),
      for (final entry in readStringList(json, PolicyKeys.legacyApps))
        if (_looksLikeAPath(entry)) entry,
    ]))
      if (!blocked.contains(programKey(path))) path,
  ];
}

List<String> _blockedAppPackages(Map<String, Object?> json) =>
    readStringList(json, PolicyKeys.blockedAppPackages).toSet().toList();

List<String> _blockedAppPaths(Map<String, Object?> json) =>
    _programPaths(readStringList(json, PolicyKeys.blockedAppPaths));

/// Only a package still blocked, an unknown network leaves it blocked on all.
Map<String, AppBlockNetwork> _blockedAppNetworks(Map<String, Object?> json) {
  final blocked = _blockedAppPackages(json).toSet();
  return {
    for (final MapEntry(:key, :value) in readObject(
      json,
      PolicyKeys.blockedAppNetworks,
    ).entries)
      if ((blocked.contains(key), value) case (true, final String name))
        key: ?enumNamed(AppBlockNetwork.values, name),
  };
}

/// Only an app still blocked.
Map<String, DateTime> _blockedAppPauses(Map<String, Object?> json) {
  final blocked = {..._blockedAppPackages(json), ..._blockedAppPaths(json)};
  return {
    for (final MapEntry(:key, :value) in readObject(
      json,
      PolicyKeys.blockedAppPauses,
    ).entries)
      if ((blocked.contains(key), value) case (true, final int millis))
        key: DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true),
  };
}

/// Only a package still blocked.
List<String> _newlyBlockedApps(Map<String, Object?> json) {
  final blocked = _blockedAppPackages(json).toSet();
  return [
    for (final package in readStringList(
      json,
      PolicyKeys.newlyBlockedApps,
    ).toSet())
      if (blocked.contains(package)) package,
  ];
}

/// The original keeps what Qt's picker hands it, `C:/Program Files/app.exe`,
/// and the shell finds no icon under that spelling.
List<String> _programPaths(List<String> paths) => {
  for (final path in paths)
    isWindowsPath(path) ? path.replaceAll('/', r'\') : path,
}.toList();

List<AppGroup> _appGroups(Map<String, Object?> json) => [
  for (final entry in readObjectList(json, PolicyKeys.appGroups))
    if ((readString(entry, PolicyKeys.id), readString(entry, PolicyKeys.name))
        case (final String id, final String name))
      AppGroup(
        id: id,
        name: name,
        enabled: readBool(entry, PolicyKeys.enabled) ?? true,
        icon: ChosenIcon.parse(readString(entry, PolicyKeys.icon)),
      ),
];

/// Only under a group still there. An app these lists do not hold may stand in
/// a profile's, so it stays filed.
Map<String, String> _appGroupOf(Map<String, Object?> json) {
  final known = {for (final group in _appGroups(json)) group.id};
  return {
    for (final MapEntry(:key, :value) in readObject(
      json,
      PolicyKeys.appGroupOf,
    ).entries)
      if (value is String && known.contains(value)) key: value,
  };
}

bool _looksLikeAPath(String value) =>
    value.contains(r'\') || value.contains('/');
