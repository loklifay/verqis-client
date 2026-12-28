import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../config/saved_xray_sets.dart';
import '../config/server_codec.dart';
import '../storage/secure_store.dart';
import '../traffic/site_list_codec.dart';
import '../traffic/traffic_policy_codec.dart';
import '../config/saved_awg_sets.dart';
import 'backup_codec.dart';
import 'backup_repository.dart';

/// [json] is null when nothing is left for the original. [serversLeftOut] had
/// no container it knows, [jumpHostsLeftOut] reach their SSH only through a jump
/// host. [rulesLeftOut] are rules its one list of sites cannot say.
typedef CompatibleBackup = ({
  String? json,
  int serversLeftOut,
  int jumpHostsLeftOut,
  int rulesLeftOut,
  int awgSetsLeftOut,
});

const List<String> _originalServerKeys = <String>[
  ConfigKeys.description,
  ConfigKeys.hostName,
  ConfigKeys.dns1,
  ConfigKeys.dns2,
  ConfigKeys.userName,
  ConfigKeys.password,
  ConfigKeys.port,
];

/// Only what the original reads: its restore keeps every key it is given, so an
/// empty list would erase its own. [policy] stands in for the stored one,
/// [resolved] has the addresses of the rule names, which it never looks up.
CompatibleBackup compatibleBackup(
  Map<String, Object?> entries, {
  Map<String, List<String>> resolved = const {},
  TrafficPolicy? policy,
}) {
  final servers = <Map<String, Object?>>[];
  var serversLeftOut = 0;
  var jumpHostsLeftOut = 0;
  for (final server in readObjectList(entries, StorageKeys.serversList)) {
    final containers = [
      for (final container in readObjectList(
        withLegacyXray(server),
        ConfigKeys.containers,
      ))
        ?_originalContainer(container),
    ];
    if (containers.isEmpty) {
      serversLeftOut++;
      continue;
    }
    if (server.containsKey(jumpHostKey)) jumpHostsLeftOut++;
    final names = [
      for (final container in containers) container[ConfigKeys.container],
    ];
    final preferred = server[ConfigKeys.defaultContainer];
    servers.add({
      for (final key in _originalServerKeys)
        if (server[key] case final Object value) key: value,
      ConfigKeys.formatVersion: 1,
      if (readString(server, storedServerIdKey) case final String id)
        originalServerIdKey: id,
      ConfigKeys.containers: containers,
      ConfigKeys.defaultContainer: names.contains(preferred)
          ? preferred
          : names.first,
    });
  }

  final defaultId = readString(entries, StorageKeys.defaultServerId);
  final kept = {for (final server in servers) server[originalServerIdKey]};
  final (:settings, :rulesLeftOut) = entries.containsKey(PolicyKeys.policy)
      ? _originalPolicy(
          policy ?? readStoredPolicy(entries),
          heldSections(entries),
          resolved,
        )
      : (settings: const <String, Object?>{}, rulesLeftOut: 0);
  final document = <String, Object?>{
    if (servers.isNotEmpty) StorageKeys.serversList: servers,
    if (defaultId != null && kept.contains(defaultId))
      StorageKeys.defaultServerId: defaultId,
    if (entries[savedXraySetsKey] case final List<Object?> sets
        when sets.isNotEmpty)
      savedXraySetsKey: sets,
    ...settings,
  };
  return (
    json: document.isEmpty ? null : encodeCompatibleBackup(document),
    serversLeftOut: serversLeftOut,
    jumpHostsLeftOut: jumpHostsLeftOut,
    rulesLeftOut: rulesLeftOut,
    awgSetsLeftOut: SavedAwgSets.countIn(entries),
  );
}

/// The original's `RouteMode` and `AppsRouteMode`: everything, only the listed
/// ones through the VPN, all but the listed ones.
const int _onlyListed = 1;
const int _allExceptListed = 2;

/// [decodeLegacyPolicy] read backwards. The original keeps one list, of the
/// way the default does not go. A rule going the default's way, switched off,
/// or of another kind than a name or an address has no place in it.
({Map<String, Object?> settings, int rulesLeftOut}) _originalPolicy(
  TrafficPolicy policy,
  Set<BackupSection> held,
  Map<String, List<String>> resolved,
) {
  final settings = <String, Object?>{};
  var rulesLeftOut = 0;

  if (held.contains(BackupSection.rules)) {
    final listed = policy.listedDirection;
    final active = Set<TrafficRule>.identity()..addAll(policy.activeRules);
    final sites = <String, Object?>{};
    for (final rule in policy.rules) {
      final fits =
          writtenForOriginal(rule) &&
          rule.direction == listed &&
          active.contains(rule);
      if (!fits) {
        rulesLeftOut++;
        continue;
      }
      final name = siteNameForOriginal(rule);
      sites[name] = rule.kind == RuleKind.ip
          ? [name]
          : resolved[rule.value] ?? const <String>[];
    }
    final onlyListed = listed == RuleDirection.tunnel;
    // The switch and the mode alone would act on the original's own list.
    if (sites.isNotEmpty) {
      settings
        ..[LegacyPolicyKeys.sitesEnabled] = policy.rulesEnabled
        ..[LegacyPolicyKeys.routeMode] = onlyListed
            ? _onlyListed
            : _allExceptListed
        ..[onlyListed
                ? LegacyPolicyKeys.forwardSites
                : LegacyPolicyKeys.exceptSites] =
            sites;
    }
  }

  if (held.contains(BackupSection.apps)) {
    final onlyListed = policy.appsMode == AppsMode.onlyListed;
    // The original has no groups, so it gets the list in force.
    final apps = [
      for (final package in policy.activeAppPackages)
        {'appName': package, 'packageName': package, 'appPath': ''},
      for (final path in policy.activeAppPaths)
        {
          'appName': path.split(RegExp(r'[\\/]')).last,
          'packageName': '',
          'appPath': path,
        },
    ];
    if (apps.isNotEmpty) {
      settings
        ..[LegacyPolicyKeys.appsEnabled] = policy.appsEnabled
        ..[LegacyPolicyKeys.appsRouteMode] = onlyListed
            ? _onlyListed
            : _allExceptListed
        ..[onlyListed
                ? LegacyPolicyKeys.forwardApps
                : LegacyPolicyKeys.exceptApps] =
            apps;
    }
  }

  if (held.contains(BackupSection.dns)) {
    settings[LegacyPolicyKeys.useAmneziaDns] = policy.useAmneziaDns;
    if (policy.allowedDnsServers.isNotEmpty) {
      settings[LegacyPolicyKeys.allowedDnsServers] = policy.allowedDnsServers;
    }
    if (policy.primaryDns case final String primary) {
      settings[LegacyPolicyKeys.primaryDns] = primary;
    }
    if (policy.secondaryDns case final String secondary) {
      settings[LegacyPolicyKeys.secondaryDns] = secondary;
    }
  }

  if (held.contains(BackupSection.killSwitch)) {
    settings
      ..[LegacyPolicyKeys.killSwitchEnabled] =
          policy.killSwitch != KillSwitchMode.off
      ..[LegacyPolicyKeys.strictKillSwitch] =
          policy.killSwitch == KillSwitchMode.strict;
  }

  return (settings: settings, rulesLeftOut: rulesLeftOut);
}

Map<String, Object?>? _originalContainer(Map<String, Object?> container) {
  final name = readString(container, ConfigKeys.container);
  final known = name == null ? null : DockerContainer.fromWireName(name);
  if (known == null || !known.knownToOriginal) return null;
  final protocol = known.protocol.wireName;
  final settings = readObject(container, protocol);
  return {
    ConfigKeys.container: name,
    protocol: known.protocol == VpnProtocol.xray
        ? xrayInOriginalNesting(settings)
        : settings,
  };
}
