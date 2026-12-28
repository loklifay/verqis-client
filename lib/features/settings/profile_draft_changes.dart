import 'dart:convert';

import '../../data/settings/settings_profiles_codec.dart';
import '../../data/traffic/traffic_policy_codec.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/provider_rules.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../traffic/rule_labels.dart';
import 'dns_transport_labels.dart';
import 'ipv6_in_effect_caption.dart';

/// One line of the difference, either side missing where there was nothing.
typedef DraftChange = ({String? was, String? now, PrivacyCategory? privacy});

/// More of one kind are counted, not listed.
const int _listed = 3;

/// The standard settings a section not a profile's own takes.
typedef StandardSections = ({SessionPolicy policy, SessionNetwork network});

/// What [edited] changes in [section] of [stored], compared as a session would
/// run under each. A setting with no words of its own here is still told of.
List<DraftChange> draftChangesOf(
  ProfileSection section, {
  required SettingsProfile stored,
  required SettingsProfile edited,
  required StandardSections standard,
  required bool onDesktop,
  required String Function(String app) appName,
  required bool dpiBypass,
  required AppLocalizations l10n,
}) {
  final before = stored.over(standard.policy);
  final after = edited.over(standard.policy);
  final changed = _changedKeys(
    section,
    _whole(stored, standard),
    _whole(edited, standard),
  );
  final lines = <DraftChange>[
    if (stored.owns(section) != edited.owns(section))
      _line(
        stored.owns(section)
            ? l10n.settingsSectionOwn
            : l10n.settingsSectionInherited,
        edited.owns(section)
            ? l10n.settingsSectionOwn
            : l10n.settingsSectionInherited,
      ),
  ];

  void value(String key, String was, String now) {
    if (!changed.contains(key) || was == now) return;
    changed.remove(key);
    lines.add(_line(was, now));
  }

  void toggle(String key, String title, {required bool was}) => value(
    key,
    '$title: ${was ? l10n.commonOn : l10n.commonOff}',
    '$title: ${was ? l10n.commonOff : l10n.commonOn}',
  );

  void listed(String key, List<DraftChange> found) {
    if (!changed.contains(key) || found.isEmpty) return;
    changed.remove(key);
    lines.addAll(found);
  }

  switch (section) {
    case ProfileSection.rules:
      final (was, now) = (before.rules, after.rules);
      String direction(RuleDirection direction) => ruleDirectionLabel(
        direction.withoutTheBypass(enabled: dpiBypass),
        l10n,
      );
      toggle(
        PolicyKeys.rulesEnabled,
        l10n.screenSiteSplit,
        was: was.rulesEnabled,
      );
      value(
        PolicyKeys.defaultDirection,
        '${l10n.splitDefault}: ${direction(was.defaultDirection)}',
        '${l10n.splitDefault}: ${direction(now.defaultDirection)}',
      );
      listed(PolicyKeys.rules, _ruleChanges(was, now, direction, l10n));
      listed(PolicyKeys.groups, [
        ..._gone(
          [for (final group in was.groups) group.name],
          [for (final group in now.groups) group.name],
          l10n,
        ),
      ]);
      toggle(
        PolicyKeys.stunInTunnel,
        l10n.splitStunInTunnel,
        was: was.stunInTunnel,
      );
      toggle(
        PolicyKeys.stalledToTunnel,
        l10n.splitStalled,
        was: was.stalledToTunnel,
      );
      listed(PolicyKeys.favorites, _gone(was.favorites, now.favorites, l10n));
      value(
        PolicyKeys.selectors,
        l10n.selectorsCount(was.selectors.length),
        l10n.selectorsCount(now.selectors.length),
      );
    case ProfileSection.apps:
      final (was, now) = (before.apps, after.apps);
      toggle(PolicyKeys.appsEnabled, l10n.screenAppSplit, was: was.appsEnabled);
      value(
        PolicyKeys.appsMode,
        appsModeLabel(was.appsMode, l10n),
        appsModeLabel(now.appsMode, l10n),
      );
      List<String> names(SessionApps apps) => [
        for (final app in onDesktop ? apps.appPaths : apps.appPackages)
          appName(app),
      ];
      listed(
        onDesktop ? PolicyKeys.appPaths : PolicyKeys.appPackages,
        _gone(names(was), names(now), l10n),
      );
      toggle(
        PolicyKeys.strictSplitTunnel,
        l10n.appSplitStrict,
        was: was.strictSplitTunnel,
      );
    case ProfileSection.dns:
      final (was, now) = (before.dns, after.dns);
      const pair = {
        PolicyKeys.primaryDns,
        PolicyKeys.secondaryDns,
        PolicyKeys.dnsTransport,
      };
      if (changed.intersection(pair).isNotEmpty) {
        changed.removeAll(pair);
        lines.add(_line(_resolvers(was, l10n), _resolvers(now, l10n)));
      }
      toggle(
        PolicyKeys.useAmneziaDns,
        l10n.serviceAmneziaDns,
        was: was.useAmneziaDns,
      );
      toggle(PolicyKeys.systemDns, l10n.dnsSystemTitle, was: was.systemDns);
      toggle(
        PolicyKeys.tunnelOnlyDns,
        l10n.dnsTunnelOnly,
        was: was.tunnelOnlyDns,
      );
      toggle(
        PolicyKeys.resolveBypassLocally,
        l10n.dnsLocalResolver,
        was: was.resolveBypassLocally,
      );
      String answer(DnsRecord record) => [
        '${l10n.dnsRecordsTitle}: ${record.displayName}',
        ...record.addresses,
        if (!record.enabled) l10n.commonOff,
      ].join(' · ');
      listed(
        PolicyKeys.dnsRecords,
        _gone(
          [for (final record in was.records) answer(record)],
          [for (final record in now.records) answer(record)],
          l10n,
        ),
      );
      String named(ResolverRule rule) =>
          '${rule.displayValue} · '
          '${rule.asksNetwork ? l10n.dnsResolverRuleNetwork : rule.resolver}';
      listed(
        PolicyKeys.resolverRules,
        _gone(
          [for (final rule in was.resolverRules) named(rule)],
          [for (final rule in now.resolverRules) named(rule)],
          l10n,
        ),
      );
    case ProfileSection.network:
      final was = stored.overNetwork(standard.network);
      final now = edited.overNetwork(standard.network);
      value(
        ProfileNetworkKeys.ipv6,
        '${l10n.connectionIpv6Title}: ${ipv6StateLabel(l10n, was.ipv6)}',
        '${l10n.connectionIpv6Title}: ${ipv6StateLabel(l10n, now.ipv6)}',
      );
      String size(int? mtu) =>
          '${l10n.connectionMtuHeader}: ${mtu ?? l10n.mtuAutomatic}';
      value(ProfileNetworkKeys.mtu, size(was.mtu), size(now.mtu));
  }
  if (changed.isNotEmpty) lines.add(_line(null, l10n.profileDraftOther));
  return lines;
}

DraftChange _line(String? was, String? now) =>
    (was: was, now: now, privacy: null);

/// [profile] with every section in place, as a session takes it.
SettingsProfile _whole(SettingsProfile profile, StandardSections standard) =>
    SettingsProfile(
      id: profile.id,
      name: profile.name,
      rules: profile.rules ?? standard.policy.rules,
      apps: profile.apps ?? standard.policy.apps,
      dns: profile.dns ?? standard.policy.dns,
      network: profile.network ?? standard.network,
    );

Set<String> _changedKeys(
  ProfileSection section,
  SettingsProfile before,
  SettingsProfile after,
) {
  final was = encodeProfileSection(before, section) ?? const {};
  final now = encodeProfileSection(after, section) ?? const {};
  return {
    for (final key in {...was.keys, ...now.keys})
      if (jsonEncode(was[key]) != jsonEncode(now[key])) key,
  };
}

/// What left and what came, the first few by name.
List<DraftChange> _gone(
  List<String> was,
  List<String> now,
  AppLocalizations l10n,
) {
  final left = {...was}.difference({...now});
  final came = {...now}.difference({...was});
  return [
    if (left.isNotEmpty || came.isNotEmpty)
      (
        was: _some(left, l10n),
        now: _some(came, l10n),
        privacy: PrivacyCategory.rules,
      ),
  ];
}

String? _some(Iterable<String> names, AppLocalizations l10n) {
  if (names.isEmpty) return null;
  final more = names.length - _listed;
  return [
    ...names.take(_listed),
    if (more > 0) l10n.profileDraftMore(more),
  ].join(', ');
}

List<DraftChange> _ruleChanges(
  SessionRules was,
  SessionRules now,
  String Function(RuleDirection direction) directionName,
  AppLocalizations l10n,
) {
  String? categoryOf(TrafficRule rule) {
    for (final group in [...now.groups, ...was.groups]) {
      if (group.id == rule.groupId) return group.name;
    }
    return null;
  }

  String named(TrafficRule rule, RuleDirection direction) => [
    // A list is called by its file's digest, its category says more.
    rule.kind == RuleKind.list
        ? categoryOf(rule) ?? ruleKindLabel(rule.kind, l10n)
        : rule.displayValue,
    ?rule.flow?.label,
    directionName(direction),
  ].join(' · ');

  final diff = diffRules(was.rules, now.rules);
  final turned = diff.redirected.length - _listed;
  return [
    for (final rule in diff.redirected.take(_listed))
      (
        was: named(rule, diff.previous[rule] ?? rule.direction),
        now: named(rule, rule.direction),
        privacy: PrivacyCategory.rules,
      ),
    if (turned > 0) _line(null, l10n.profileDraftMore(turned)),
    ..._gone(
      [for (final rule in diff.removed) named(rule, rule.direction)],
      [for (final rule in diff.added) named(rule, rule.direction)],
      l10n,
    ),
  ];
}

String _resolvers(SessionDns dns, AppLocalizations l10n) {
  final chosen = [?dns.primaryDns, ?dns.secondaryDns];
  return [
    chosen.isEmpty ? l10n.mtuAutomatic : chosen.join(', '),
    dnsTransportName(l10n, dns.dnsTransport),
  ].join(' · ');
}
