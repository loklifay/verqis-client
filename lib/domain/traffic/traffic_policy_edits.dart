import 'traffic_policy.dart';
import 'traffic_rule.dart';
import 'traffic_selector.dart';

typedef RemovedRule = ({int index, TrafficRule rule});

/// Where moved rules, categories and apps stood, to put them back there:
/// an app not in the list had a null index.
typedef TrafficPlaces = ({
  List<RemovedRule> rules,
  List<({String id, int index})> ruleGroups,
  List<({String id, int index})> appGroups,
  List<({String app, int? index, String? group})> apps,
  bool onDesktop,
});

/// The policy an app group was removed from, for
/// [TrafficPolicyEdits.withAppGroupPutBack].
typedef RemovedAppGroup = ({String id, TrafficPolicy before});

/// The policy a selector was removed from, for
/// [TrafficPolicyEdits.withSelectorPutBack].
typedef RemovedSelector = ({String id, TrafficPolicy before});

/// The parts of a policy a restore takes or leaves one by one.
enum PolicySection { rules, apps, dns, killSwitch }

/// Imported only by the controller that owns the state, screens only read.
extension TrafficPolicyEdits on TrafficPolicy {
  /// Unless an «only these» list acts and still would without [apps], the list
  /// ends up in «all except» mode ([TrafficPolicy.bypassingAppsReplacesList]).
  /// A bypassed app leaves a group switched off, which would keep it inside.
  TrafficPolicy withAppsBypassed(Set<String> apps, {required bool onDesktop}) {
    final spelled = {
      for (final app in apps) listedApp(app, onDesktop: onDesktop) ?? app,
    };
    final listed = onDesktop ? appPaths : appPackages;
    if (appsOnlyListed(onDesktop: onDesktop) &&
        !bypassEmptiesList(apps, onDesktop: onDesktop)) {
      return _withApps([
        for (final app in listed)
          if (!spelled.contains(app)) app,
      ], onDesktop: onDesktop);
    }
    final kept = appsMode == AppsMode.allExceptListed
        ? listed
        : const <String>[];
    return _withApps([
      ...kept,
      for (final app in spelled)
        if (!kept.contains(app)) app,
    ], onDesktop: onDesktop).copyWith(
      appsEnabled: true,
      appsMode: AppsMode.allExceptListed,
      appGroupOf: {
        for (final MapEntry(:key, :value) in appGroupOf.entries)
          if (!spelled.contains(key) || isAppGroupEnabled(value)) key: value,
      },
    );
  }

  /// Into an «only these» list in force. Any other list is [withAppsBypassed].
  TrafficPolicy withAppListed(String app, {required bool onDesktop}) {
    if (!appsOnlyListed(onDesktop: onDesktop)) {
      return withAppsBypassed({app}, onDesktop: onDesktop);
    }
    if (listedApp(app, onDesktop: onDesktop) != null) return this;
    final listed = onDesktop ? appPaths : appPackages;
    return _withApps([...listed, app], onDesktop: onDesktop);
  }

  TrafficPolicy withAppsUnlisted(Set<String> apps, {required bool onDesktop}) {
    final spelled = {
      for (final app in apps) ?listedApp(app, onDesktop: onDesktop),
    };
    if (spelled.isEmpty) return this;
    return _withApps([
      for (final listed in onDesktop ? appPaths : appPackages)
        if (!spelled.contains(listed)) listed,
    ], onDesktop: onDesktop);
  }

  TrafficPolicy _withApps(List<String> apps, {required bool onDesktop}) =>
      onDesktop ? withAppPaths(apps) : withAppPackages(apps);

  /// An app chosen here is no longer blocked. One the list held already stays
  /// so: a profile keeps in its list what the device blocks.
  TrafficPolicy withAppPackages(List<String> packages) => copyWith(
    appPackages: packages,
    blockedAppPackages: _without(
      blockedAppPackages,
      _without(packages, appPackages, onDesktop: false),
      onDesktop: false,
    ),
  ).withAppListsTidied();

  TrafficPolicy withAppPaths(List<String> paths) => copyWith(
    appPaths: paths,
    blockedAppPaths: _without(
      blockedAppPaths,
      _without(paths, appPaths, onDesktop: true),
      onDesktop: true,
    ),
  ).withAppListsTidied();

  /// A null [network] keeps [package] off every network.
  TrafficPolicy withBlockedAppNetwork(
    String package,
    AppBlockNetwork? network,
  ) {
    if (!blockedAppPackages.contains(package)) return this;
    return copyWith(
      blockedAppNetworks: {
        for (final MapEntry(:key, :value) in blockedAppNetworks.entries)
          if (key != package) key: value,
        package: ?network,
      },
    )._withAppSeen(package);
  }

  /// Lets blocked [app] through until [until], or blocks it again at once
  /// with null. Pauses already over by [now] go.
  TrafficPolicy withBlockedAppPaused(
    String app,
    DateTime? until, {
    required DateTime now,
  }) {
    if (!blockedAppPackages.contains(app) && !blockedAppPaths.contains(app)) {
      return this;
    }
    return copyWith(
      blockedAppPauses: {
        for (final MapEntry(:key, :value) in blockedAppPauses.entries)
          if (key != app && value.isAfter(now)) key: value,
        app: ?until?.toUtc(),
      },
    )._withAppSeen(app);
  }

  /// The pauses the session gave on its own, unless a later one is here.
  /// An app not blocked here takes none.
  TrafficPolicy withBlockedAppsLetThrough(
    Map<String, DateTime> given, {
    required DateTime now,
  }) {
    var policy = this;
    for (final MapEntry(key: app, value: until) in given.entries) {
      if (!until.isAfter(now)) continue;
      if (policy.blockedAppPauses[app] case final held?
          when !held.isBefore(until)) {
        continue;
      }
      policy = policy.withBlockedAppPaused(app, until, now: now);
    }
    return policy;
  }

  TrafficPolicy _withAppSeen(String app) => newlyBlockedApps.contains(app)
      ? copyWith(
          newlyBlockedApps: [
            for (final package in newlyBlockedApps)
              if (package != app) package,
          ],
        )
      : this;

  /// Turned on, counts apps as new from [now]. Turned off, forgets which apps
  /// it blocked, which stay blocked.
  TrafficPolicy withNewAppsBlocked({
    required bool blocked,
    required DateTime now,
  }) {
    if (blocked == (blockNewAppsSince != null)) return this;
    return copyWith(
      blockNewApps: (since: blocked ? now.toUtc() : null),
      newlyBlockedApps: const [],
    );
  }

  /// Blocks the [installed] packages, firmware apps left out by the caller,
  /// newer than [TrafficPolicy.blockNewAppsSince] and moves it past them.
  /// Under an «only these» list it only moves the moment.
  TrafficPolicy withNewAppsTaken(Map<String, DateTime> installed) {
    final since = blockNewAppsSince;
    if (since == null) return this;
    final fresh = {
      for (final MapEntry(:key, :value) in installed.entries)
        if (value.isAfter(since)) key: value,
    };
    if (fresh.isEmpty) return this;
    final latest = fresh.values.reduce((a, b) => a.isAfter(b) ? a : b);
    final moved = copyWith(blockNewApps: (since: latest.toUtc()));
    if (appsOnlyListed(onDesktop: false)) return moved;
    final taken = [
      for (final package in fresh.keys)
        if (!blockedAppPackages.contains(package) &&
            !appPackages.contains(package))
          package,
    ];
    if (taken.isEmpty) return moved;
    return moved.copyWith(
      blockedAppPackages: [...blockedAppPackages, ...taken],
      newlyBlockedApps: [...newlyBlockedApps, ...taken],
    );
  }

  /// [networks] win over the ones here. An app not blocked takes none.
  TrafficPolicy withBlockedAppNetworksJoined(
    Map<String, AppBlockNetwork> networks,
  ) =>
      copyWith(blockedAppNetworks: {...blockedAppNetworks, ...networks})
          .withAppListsTidied();

  /// A blocked app leaves the split list: it goes nowhere at all.
  TrafficPolicy withBlockedAppPackages(List<String> packages) => copyWith(
    blockedAppPackages: packages,
    appPackages: _without(appPackages, packages, onDesktop: false),
  ).withAppListsTidied();

  TrafficPolicy withBlockedAppPaths(List<String> paths) => copyWith(
    blockedAppPaths: paths,
    appPaths: _without(appPaths, paths, onDesktop: true),
  ).withAppListsTidied();

  /// A program an update moved: [replacement] takes [path]'s place in the list
  /// that holds it and in its group. One listed already only sees the old path
  /// go.
  TrafficPolicy withAppPathReplaced(String path, String replacement) {
    final listed =
        appPaths.contains(replacement) || blockedAppPaths.contains(replacement);
    final membership = {...appGroupOf};
    final group = membership.remove(path);
    if (group != null && !listed) membership[replacement] = group;
    List<String> replaced(List<String> paths) => [
      for (final entry in paths)
        if (entry != path) entry else if (!listed) replacement,
    ];
    return copyWith(
      appPaths: replaced(appPaths),
      blockedAppPaths: replaced(blockedAppPaths),
      appGroupOf: membership,
    ).withAppListsTidied();
  }

  TrafficPolicy withAppGroup(AppGroup group) => copyWith(
    appGroups: [
      for (final existing in appGroups)
        if (existing.id == group.id) group else existing,
      if (!appGroups.contains(group)) group,
    ],
  );

  /// A group holds chosen and blocked apps only, so one put into it that is
  /// neither is chosen.
  TrafficPolicy withAppsChosen(Set<String> apps, {required bool onDesktop}) {
    final listed = onDesktop ? appPaths : appPackages;
    final blocked = onDesktop ? blockedAppPaths : blockedAppPackages;
    final added = [
      for (final app in apps)
        if (!listed.contains(app) && !blocked.contains(app)) app,
    ];
    if (added.isEmpty) return this;
    return _withApps([...listed, ...added], onDesktop: onDesktop);
  }

  /// A null [groupId] takes [apps] out of any group.
  TrafficPolicy withAppsFiled(Set<String> apps, String? groupId) {
    final membership = {...appGroupOf};
    for (final app in apps) {
      if (groupId == null) {
        membership.remove(app);
      } else {
        membership[app] = groupId;
      }
    }
    return copyWith(appGroupOf: membership).withAppListsTidied();
  }

  /// Off the list and off the blocked ones, whatever group they are in.
  TrafficPolicy withoutApps(Set<String> apps) {
    List<String> kept(List<String> listed) => [
      for (final app in listed)
        if (!apps.contains(app)) app,
    ];
    return copyWith(
      appPackages: kept(appPackages),
      appPaths: kept(appPaths),
      blockedAppPackages: kept(blockedAppPackages),
      blockedAppPaths: kept(blockedAppPaths),
    ).withAppListsTidied();
  }

  /// [withApps] unticks and unblocks the group's apps as well, otherwise they
  /// stay as they are, ungrouped.
  TrafficPolicy withoutAppGroup(String id, {required bool withApps}) {
    final left = withApps ? withoutApps(appsOfGroup(id)) : this;
    return left
        .copyWith(
          appGroups: [
            for (final group in appGroups)
              if (group.id != id) group,
          ],
        )
        .withAppListsTidied();
  }

  /// The group back at its old place, and each of its apps back at its old
  /// place with its network and pause. An app listed again meanwhile keeps its
  /// place, one filed elsewhere its group.
  TrafficPolicy withAppGroupPutBack(RemovedAppGroup removed) {
    final RemovedAppGroup(:id, :before) = removed;
    final index = before.appGroups.indexWhere((group) => group.id == id);
    if (index < 0) return this;
    final members = before.appsOfGroup(id);
    final returning = members.difference({
      ...appPackages,
      ...appPaths,
      ...blockedAppPackages,
      ...blockedAppPaths,
    });
    List<String> putBack(List<String> current, List<String> old) =>
        listedAgain(current, old, returning);

    final group = before.appGroups[index];
    return copyWith(
      appGroups: appGroups.contains(group)
          ? appGroups
          : ([...appGroups]..insert(index.clamp(0, appGroups.length), group)),
      appPackages: putBack(appPackages, before.appPackages),
      appPaths: putBack(appPaths, before.appPaths),
      blockedAppPackages: putBack(
        blockedAppPackages,
        before.blockedAppPackages,
      ),
      blockedAppPaths: putBack(blockedAppPaths, before.blockedAppPaths),
      blockedAppNetworks: {
        ...blockedAppNetworks,
        for (final MapEntry(:key, :value) in before.blockedAppNetworks.entries)
          if (returning.contains(key)) key: value,
      },
      blockedAppPauses: {
        ...blockedAppPauses,
        for (final MapEntry(:key, :value) in before.blockedAppPauses.entries)
          if (returning.contains(key)) key: value,
      },
      newlyBlockedApps: [
        ...newlyBlockedApps,
        for (final app in before.newlyBlockedApps)
          if (returning.contains(app)) app,
      ],
      appGroupOf: {
        ...appGroupOf,
        for (final app in members)
          if (!appGroupOf.containsKey(app)) app: id,
      },
    ).withAppListsTidied();
  }

  /// [groups] join by id, and [groupOf] files only the apps it names.
  TrafficPolicy withAppGroupsJoined(
    List<AppGroup> groups,
    Map<String, String> groupOf,
  ) {
    final known = {for (final group in appGroups) group.id};
    return copyWith(
      appGroups: [
        ...appGroups,
        for (final group in groups)
          if (!known.contains(group.id)) group,
      ],
      appGroupOf: {...appGroupOf, ...groupOf},
    ).withAppListsTidied();
  }

  /// [apps] and those of this policy, chosen or blocked, stay in their groups,
  /// any other leaves. The groups serve the list of every profile, so only who
  /// sees them all can tell an app none of them holds.
  TrafficPolicy withOnlyFiled(Set<String> apps) {
    final held = {
      ...apps,
      ...appPackages,
      ...appPaths,
      ...blockedAppPackages,
      ...blockedAppPaths,
    };
    return appGroupOf.keys.every(held.contains)
        ? this
        : copyWith(
            appGroupOf: {
              for (final MapEntry(:key, :value) in appGroupOf.entries)
                if (held.contains(key)) key: value,
            },
          );
  }

  /// Drops membership of a gone group, and the network, pause and mark of an
  /// app no longer blocked.
  TrafficPolicy withAppListsTidied() {
    final known = {for (final group in appGroups) group.id};
    final tidied = {
      for (final MapEntry(:key, :value) in appGroupOf.entries)
        if (known.contains(value)) key: value,
    };
    final blocked = blockedAppPackages.toSet();
    final networks = {
      for (final MapEntry(:key, :value) in blockedAppNetworks.entries)
        if (blocked.contains(key)) key: value,
    };
    final everyBlocked = {...blocked, ...blockedAppPaths};
    final pauses = {
      for (final MapEntry(:key, :value) in blockedAppPauses.entries)
        if (everyBlocked.contains(key)) key: value,
    };
    final newly = [
      for (final package in newlyBlockedApps)
        if (blocked.contains(package)) package,
    ];
    return tidied.length == appGroupOf.length &&
            networks.length == blockedAppNetworks.length &&
            pauses.length == blockedAppPauses.length &&
            newly.length == newlyBlockedApps.length
        ? this
        : copyWith(
            appGroupOf: tidied,
            blockedAppNetworks: networks,
            blockedAppPauses: pauses,
            newlyBlockedApps: newly,
          );
  }

  /// Replaces a rule with the same kind and value.
  TrafficPolicy withRule(TrafficRule rule) => copyWith(
    rules: [
      for (final existing in rules)
        if (existing != rule) existing,
      rule,
    ],
  );

  /// An existing rule keeps its place and group, and acts as [rule] says.
  TrafficPolicy withMergedRule(TrafficRule rule) => copyWith(
    rules: rules.contains(rule)
        ? [
            for (final existing in rules)
              existing == rule
                  ? existing.copyWith(
                      direction: rule.direction,
                      enabled: true,
                      clearSelector: true,
                    )
                  : existing,
          ]
        : [...rules, rule],
  );

  /// Every list gains what it lacks. Single-valued settings stay, a mode taken
  /// from the file would change how the kept list reads.
  TrafficPolicy mergedWith(TrafficPolicy other) {
    final seen = rules.toSet();
    final known = {for (final group in groups) group.id};
    final knownApps = {for (final group in appGroups) group.id};
    final knownSelectors = {for (final selector in selectors) selector.id};
    final joinedFavorites = <String>{
      ...favorites,
      ...other.favorites,
    }.take(favoritesLimit).toList();
    return copyWith(
      rules: [
        ...rules,
        for (final rule in other.rules)
          if (seen.add(rule)) rule,
      ],
      groups: [
        ...groups,
        for (final group in other.groups)
          if (!known.contains(group.id)) group,
      ],
      selectors: [
        ...selectors,
        for (final selector in other.selectors)
          if (!knownSelectors.contains(selector.id)) selector,
      ],
      appPackages: _without(
        <String>{...appPackages, ...other.appPackages}.toList(),
        [...blockedAppPackages, ...other.blockedAppPackages],
        onDesktop: false,
      ),
      appPaths: _without(<String>{...appPaths, ...other.appPaths}.toList(), [
        ...blockedAppPaths,
        ...other.blockedAppPaths,
      ], onDesktop: true),
      blockedAppPackages: <String>{
        ...blockedAppPackages,
        ...other.blockedAppPackages,
      }.toList(),
      blockedAppPaths: <String>{
        ...blockedAppPaths,
        ...other.blockedAppPaths,
      }.toList(),
      appGroups: [
        ...appGroups,
        for (final group in other.appGroups)
          if (!knownApps.contains(group.id)) group,
      ],
      appGroupOf: {...other.appGroupOf, ...appGroupOf},
      favorites: joinedFavorites,
      controlRoutes: _routesAmong(joinedFavorites, {
        ...other.controlRoutes,
        ...controlRoutes,
      }),
      blockedAppNetworks: {...other.blockedAppNetworks, ...blockedAppNetworks},
      resolverRules: [
        ...resolverRules,
        for (final rule in other.resolverRules)
          if (!resolverRules.contains(rule)) rule,
      ],
      dnsRecords: [
        ...dnsRecords,
        for (final record in other.dnsRecords)
          if (!dnsRecords.any((existing) => existing.name == record.name))
            record,
      ],
    ).withAppListsTidied();
  }

  /// A favorite taken off the list takes its control route with it.
  TrafficPolicy withFavorites(List<String> favorites) => copyWith(
    favorites: favorites,
    controlRoutes: _routesAmong(favorites, controlRoutes),
  );

  /// [name] among the favorites, to go [way]. A null [way] leaves it there with
  /// nothing expected of it. A full list takes no new name.
  TrafficPolicy withControlRoute(String name, RuleDirection? way) {
    final known = favorites.contains(name);
    if (!known && (way == null || favorites.length >= favoritesLimit)) {
      return this;
    }
    return copyWith(
      favorites: known ? favorites : [...favorites, name],
      controlRoutes: {
        for (final MapEntry(:key, :value) in controlRoutes.entries)
          if (key != name) key: value,
        name: ?way,
      },
    );
  }

  static Map<String, RuleDirection> _routesAmong(
    List<String> favorites,
    Map<String, RuleDirection> routes,
  ) => {for (final name in favorites) name: ?routes[name]};

  TrafficPolicy withoutRule(TrafficRule rule) => withoutRules({rule});

  TrafficPolicy withoutRules(Set<TrafficRule> gone) => copyWith(
    rules: [
      for (final existing in rules)
        if (!gone.contains(existing)) existing,
    ],
  );

  /// Each rule back at its old index, by ascending index. One whose category
  /// has gone comes back uncategorised, one already here stays.
  TrafficPolicy withRulesPutBack(List<RemovedRule> removed) {
    final known = {for (final group in groups) group.id};
    final present = rules.toSet();
    final restored = <TrafficRule>[];
    var kept = 0;
    for (final (:index, :rule) in [
      ...removed,
    ]..sort((first, second) => first.index.compareTo(second.index))) {
      if (!present.add(rule)) continue;
      final at = index.clamp(0, restored.length + rules.length - kept);
      if (restored.length < at) {
        final upTo = kept + at - restored.length;
        restored.addAll(rules.getRange(kept, upTo));
        kept = upTo;
      }
      // A second rule of one index goes ahead of the first.
      restored.insert(
        at,
        known.contains(rule.groupId) ? rule : rule.copyWith(clearGroup: true),
      );
    }
    return copyWith(rules: restored..addAll(rules.skip(kept)));
  }

  /// Each rule of [moved] keeps its place and changes only its category. A null
  /// [groupId] takes them out of any.
  TrafficPolicy withRulesMoved(Set<TrafficRule> moved, String? groupId) =>
      copyWith(
        rules: [
          for (final rule in rules)
            moved.contains(rule)
                ? rule.copyWith(groupId: groupId, clearGroup: groupId == null)
                : rule,
        ],
      );

  /// [placed] take [beside]'s category and stand next to it in the order they
  /// had, which the routing does not read. [beside] among them gathers the rest
  /// at its place.
  TrafficPolicy withRulesPlaced(
    List<TrafficRule> placed,
    TrafficRule beside, {
    required bool after,
  }) {
    final groupId = beside.groupId;
    final moving = placed.toSet();
    TrafficRule moved(TrafficRule rule) => moving.contains(rule)
        ? rule.copyWith(groupId: groupId, clearGroup: groupId == null)
        : rule;
    return copyWith(
      rules: _placed(
        [for (final rule in rules) moved(rule)],
        [for (final rule in placed) moved(rule)],
        moved(beside),
        after: after,
      ),
    );
  }

  TrafficPolicy withGroupPlaced(
    String id,
    String beside, {
    required bool after,
  }) {
    final byId = {for (final group in groups) group.id: group};
    final group = byId[id];
    final other = byId[beside];
    if (group == null || other == null) return this;
    return copyWith(groups: _placed(groups, [group], other, after: after));
  }

  /// [apps] take [beside]'s group, or none, and the places next to it in the
  /// list. Those not chosen yet are chosen.
  TrafficPolicy withAppsPlaced(
    List<String> apps,
    String beside, {
    required bool after,
    required bool onDesktop,
  }) {
    final chosen = withAppsChosen(apps.toSet(), onDesktop: onDesktop);
    final listed = onDesktop ? chosen.appPaths : chosen.appPackages;
    return chosen
        ._withApps(
          _placed(listed, apps, beside, after: after),
          onDesktop: onDesktop,
        )
        .withAppsFiled(apps.toSet(), appGroupOf[beside]);
  }

  TrafficPolicy withAppGroupPlaced(
    String id,
    String beside, {
    required bool after,
  }) {
    final byId = {for (final group in appGroups) group.id: group};
    final group = byId[id];
    final other = byId[beside];
    if (group == null || other == null) return this;
    return copyWith(
      appGroups: _placed(appGroups, [group], other, after: after),
    );
  }

  /// Keeps the rules for which [keep] holds. A hand-made category left empty
  /// goes too, a fetched one stays as its next fetch refills it.
  TrafficPolicy onlyRulesWhere(bool Function(TrafficRule rule) keep) {
    final kept = rules.where(keep).toList();
    final filled = {for (final rule in kept) rule.groupId};
    return copyWith(
      rules: kept,
      groups: [
        for (final group in groups)
          if (group.isFetched || filled.contains(group.id)) group,
      ],
    );
  }

  /// Files every uncategorised rule under [group], added only if it gets any.
  TrafficPolicy filedUnder(RuleGroup group) {
    if (rules.every((rule) => rule.groupId != null)) return this;
    return copyWith(
      rules: [
        for (final rule in rules)
          rule.groupId == null ? rule.copyWith(groupId: group.id) : rule,
      ],
      groups: [...groups, group],
    );
  }

  /// [from]'s values for [sections], everything else stays as it is here.
  TrafficPolicy withSectionsOf(
    TrafficPolicy from,
    Set<PolicySection> sections,
  ) {
    TrafficPolicy of(PolicySection section) =>
        sections.contains(section) ? from : this;
    final rules = of(PolicySection.rules);
    final apps = of(PolicySection.apps);
    final dns = of(PolicySection.dns);
    final killSwitch = of(PolicySection.killSwitch);
    return TrafficPolicy(
      rulesEnabled: rules.rulesEnabled,
      defaultDirection: rules.defaultDirection,
      rules: rules.rules,
      groups: rules.groups,
      domainStrategy: rules.domainStrategy,
      stunInTunnel: rules.stunInTunnel,
      stalledToTunnel: rules.stalledToTunnel,
      favorites: rules.favorites,
      controlRoutes: rules.controlRoutes,
      checksListUpdates: rules.checksListUpdates,
      selectors: rules.selectors,

      extraLocalNetworks: rules.extraLocalNetworks,
      localNetworksInTunnel: rules.localNetworksInTunnel,
      localNetworksConnectedOnly: rules.localNetworksConnectedOnly,
      localNetworkRoutes: rules.localNetworkRoutes,
      appsEnabled: apps.appsEnabled,
      appsMode: apps.appsMode,
      appPackages: apps.appPackages,
      appPaths: apps.appPaths,
      blockedAppPackages: apps.blockedAppPackages,
      blockedAppPaths: apps.blockedAppPaths,
      blockedAppNetworks: apps.blockedAppNetworks,
      blockedAppPauses: apps.blockedAppPauses,
      blockNewAppsSince: apps.blockNewAppsSince,
      newlyBlockedApps: apps.newlyBlockedApps,
      blockedAppsNotify: apps.blockedAppsNotify,
      appGroups: apps.appGroups,
      appGroupOf: apps.appGroupOf,
      strictSplitTunnel: apps.strictSplitTunnel,
      killSwitch: killSwitch.killSwitch,
      pauseOpensNetwork: killSwitch.pauseOpensNetwork,
      exhaustionOpensNetwork: killSwitch.exhaustionOpensNetwork,
      allowedDnsServers: killSwitch.allowedDnsServers,
      invisibleOnLan: killSwitch.invisibleOnLan,
      primaryDns: dns.primaryDns,
      secondaryDns: dns.secondaryDns,
      useAmneziaDns: dns.useAmneziaDns,
      resolveBypassLocally: dns.resolveBypassLocally,
      resolverRules: dns.resolverRules,
      dnsRecords: dns.dnsRecords,
      dnsTransport: dns.dnsTransport,
      systemDns: dns.systemDns,
      tunnelOnlyDns: dns.tunnelOnlyDns,
    );
  }

  /// In the place of [replaced], of the rule for the same name when null, or
  /// last.
  TrafficPolicy withResolverRule(ResolverRule rule, {ResolverRule? replaced}) {
    final at = resolverRules.indexOf(replaced ?? rule);
    return copyWith(
      resolverRules: [
        for (final (index, existing) in resolverRules.indexed)
          if (index == at) rule else if (existing != rule) existing,
        if (at < 0) rule,
      ],
    );
  }

  TrafficPolicy withoutResolverRule(ResolverRule rule) => copyWith(
    resolverRules: [
      for (final existing in resolverRules)
        if (existing != rule) existing,
    ],
  );

  /// In the place of the record [replaced] names, its own name when null, or last.
  TrafficPolicy withDnsRecord(DnsRecord record, {String? replaced}) {
    final at = dnsRecords.indexWhere(
      (existing) => existing.name == (replaced ?? record.name),
    );
    return copyWith(
      dnsRecords: [
        for (final (index, existing) in dnsRecords.indexed)
          if (index == at)
            record
          else if (existing.name != record.name)
            existing,
        if (at < 0) record,
      ],
    );
  }

  TrafficPolicy withoutDnsRecord(String name) => copyWith(
    dnsRecords: [
      for (final existing in dnsRecords)
        if (existing.name != name) existing,
    ],
  );

  /// A rule switched off by hand stays off, a list told by its direction, as
  /// each fetch names a new file. Of two equally close rules the earlier acts,
  /// so the group stays among the lists, behind the rules added by hand.
  TrafficPolicy withSourceRules(RuleGroup group, List<TrafficRule> fetched) {
    final switches = <TrafficRule, bool>{
      for (final rule in rules)
        if (rule.groupId == group.id && !rule.enabled) rule: false,
    };
    final listSwitches = <RuleDirection, bool>{
      for (final rule in rules)
        if (rule.groupId == group.id &&
            rule.kind == RuleKind.list &&
            !rule.enabled)
          rule.direction: false,
    };
    final listed = {
      for (final existing in groups)
        if (existing.source != null) existing.id,
      group.id,
    };
    final (before, after) = _aroundSource(group.id, listed);
    return copyWith(
      groups: [
        for (final existing in groups)
          if (existing.id == group.id) group else existing,
        if (!groups.contains(group)) group,
      ],
      rules: [
        for (final rule in rules)
          if (!listed.contains(rule.groupId)) rule,
        ...before,
        for (final rule in fetched)
          rule.copyWith(
            groupId: group.id,
            enabled:
                switches[rule] ??
                (rule.kind == RuleKind.list
                    ? listSwitches[rule.direction]
                    : null) ??
                true,
          ),
        ...after,
      ],
    );
  }

  /// The rules of the other [listed] groups on each side of [groupId], which
  /// stands by the order of the groups while it has no rules.
  (List<TrafficRule>, List<TrafficRule>) _aroundSource(
    String groupId,
    Set<String> listed,
  ) {
    final later = {
      for (final group in groups.skipWhile((group) => group.id != groupId))
        if (group.id != groupId) group.id,
    };
    final filled = rules.any((rule) => rule.groupId == groupId);
    final before = <TrafficRule>[];
    final after = <TrafficRule>[];
    var passed = false;
    for (final rule in rules) {
      if (rule.groupId == groupId) {
        passed = true;
      } else if (listed.contains(rule.groupId)) {
        passed = passed || !filled && later.contains(rule.groupId);
        (passed ? after : before).add(rule);
      }
    }
    return (before, after);
  }

  /// Each category filled from a list keeps its address and settings alone and
  /// is due at once, as the files of its list do not travel.
  TrafficPolicy withoutFetchedLists() {
    final fetched = {
      for (final group in groups)
        if (group.source != null) group.id,
    };
    if (fetched.isEmpty) return this;
    return copyWith(
      groups: [
        for (final group in groups)
          switch (group.source) {
            final source? => group.copyWith(
              source: RuleSource(
                url: source.url,
                direction: source.direction,
                schedule: source.schedule,
                viaTunnel: source.viaTunnel,
              ),
            ),
            null => group,
          },
      ],
      rules: [
        for (final rule in rules)
          if (!fetched.contains(rule.groupId)) rule,
      ],
    );
  }

  TrafficPolicy withGroup(RuleGroup group) => copyWith(
    groups: [
      for (final existing in groups)
        if (existing.id == group.id) group else existing,
      if (!groups.contains(group)) group,
    ],
  );

  TrafficPolicy withSelector(TrafficSelector selector) => copyWith(
    selectors: [
      for (final existing in selectors)
        if (existing.id == selector.id) selector else existing,
      if (!selectors.any((existing) => existing.id == selector.id)) selector,
    ],
  );

  /// The rules and categories that pointed at it go the session's way again.
  TrafficPolicy withoutSelector(String id) => copyWith(
    selectors: [
      for (final selector in selectors)
        if (selector.id != id) selector,
    ],
    rules: [
      for (final rule in rules)
        if (rule.selectorId == id) rule.copyWith(clearSelector: true) else rule,
    ],
    groups: [
      for (final group in groups)
        if (group.selectorId == id)
          group.copyWith(clearSelector: true)
        else
          group,
    ],
  );

  /// The selector at its old index, with the rules and categories that pointed
  /// at it. One sent through another selector meanwhile stays there.
  TrafficPolicy withSelectorPutBack(RemovedSelector removed) {
    final (:id, :before) = removed;
    final index = before.selectors.indexWhere((selector) => selector.id == id);
    if (index < 0 || selectors.any((selector) => selector.id == id)) {
      return this;
    }
    final ledRules = {
      for (final rule in before.rules)
        if (rule.selectorId == id) rule,
    };
    final ledGroups = {
      for (final group in before.groups)
        if (group.selectorId == id) group.id,
    };
    return copyWith(
      selectors: [...selectors]
        ..insert(index.clamp(0, selectors.length), before.selectors[index]),
      rules: [
        for (final rule in rules)
          if (rule.selectorId == null && ledRules.contains(rule))
            rule.copyWith(selectorId: id)
          else
            rule,
      ],
      groups: [
        for (final group in groups)
          if (group.selectorId == null && ledGroups.contains(group.id))
            group.copyWith(selectorId: id)
          else
            group,
      ],
    );
  }

  /// A null [selectorId] returns the category to the session's own way.
  TrafficPolicy withGroupSelector(String groupId, String? selectorId) =>
      switch (groupOf(groupId)) {
        null => this,
        final group => withGroup(
          selectorId == null
              ? group.copyWith(clearSelector: true)
              : group.copyWith(selectorId: selectorId),
        ),
      };

  TrafficPolicy withoutGroup(String id) => copyWith(
    groups: [
      for (final group in groups)
        if (group.id != id) group,
    ],
    rules: [
      for (final rule in rules)
        if (rule.groupId != id) rule,
    ],
  );

  /// Where these stand now, for [withPlacesBack] after a move.
  TrafficPlaces placesOf({
    Iterable<TrafficRule> rules = const [],
    Iterable<String> ruleGroups = const [],
    Iterable<String> appGroups = const [],
    Iterable<String> apps = const [],
    bool onDesktop = false,
  }) {
    final listed = onDesktop ? appPaths : appPackages;
    final moved = rules.toSet();
    return (
      rules: [
        for (final (index, rule) in this.rules.indexed)
          if (moved.contains(rule)) (index: index, rule: rule),
      ],
      ruleGroups: [
        for (final id in ruleGroups)
          (id: id, index: groups.indexWhere((group) => group.id == id)),
      ],
      appGroups: [
        for (final id in appGroups)
          (id: id, index: this.appGroups.indexWhere((group) => group.id == id)),
      ],
      apps: [
        for (final app in apps)
          (
            app: app,
            index: listed.contains(app) ? listed.indexOf(app) : null,
            group: appGroupOf[app],
          ),
      ],
      onDesktop: onDesktop,
    );
  }

  /// Puts what a move took back where [places] says it stood, front ones
  /// first. Whatever else changed meanwhile stays.
  TrafficPolicy withPlacesBack(TrafficPlaces places) {
    var policy = this;
    if (places.rules.isNotEmpty) {
      final moved = {for (final (:rule, index: _) in places.rules) rule};
      policy = policy
          .copyWith(
            rules: [
              for (final rule in policy.rules)
                if (!moved.contains(rule)) rule,
            ],
          )
          .withRulesPutBack(places.rules);
    }
    List<T> reordered<T>(
      List<T> items,
      List<({String id, int index})> back,
      String Function(T item) idOf,
    ) {
      final restored = [...items];
      for (final (:id, :index) in [
        ...back,
      ]..sort((one, other) => one.index.compareTo(other.index))) {
        final at = restored.indexWhere((item) => idOf(item) == id);
        if (at < 0 || index < 0) continue;
        final item = restored.removeAt(at);
        restored.insert(index.clamp(0, restored.length), item);
      }
      return restored;
    }

    policy = policy.copyWith(
      groups: reordered(policy.groups, places.ruleGroups, (group) => group.id),
      appGroups: reordered(
        policy.appGroups,
        places.appGroups,
        (group) => group.id,
      ),
    );
    if (places.apps.isEmpty) return policy;
    final onDesktop = places.onDesktop;
    final moving = {for (final (:app, index: _, group: _) in places.apps) app};
    final listed = [
      for (final app in onDesktop ? policy.appPaths : policy.appPackages)
        if (!moving.contains(app)) app,
    ];
    final membership = {...policy.appGroupOf};
    for (final (:app, :index, :group) in [
      ...places.apps,
    ]..sort((one, other) => (one.index ?? 0).compareTo(other.index ?? 0))) {
      if (index != null) listed.insert(index.clamp(0, listed.length), app);
      if (group == null) {
        membership.remove(app);
      } else {
        membership[app] = group;
      }
    }
    return policy
        ._withApps(listed, onDesktop: onDesktop)
        .copyWith(appGroupOf: membership)
        .withAppListsTidied();
  }
}

/// Windows compares paths without case.
List<String> _without(
  List<String> apps,
  List<String> gone, {
  required bool onDesktop,
}) {
  String spelled(String app) => onDesktop ? app.toLowerCase() : app;
  final dropped = {for (final app in gone) spelled(app)};
  return [
    for (final app in apps)
      if (!dropped.contains(spelled(app))) app,
  ];
}

/// [items] out of [list] and back in next to [beside], in the order [list]
/// had them. [list] is unchanged when [beside] is not in it. [beside] among
/// [items] gathers them where it stood.
List<T> _placed<T>(
  List<T> list,
  List<T> items,
  T beside, {
  required bool after,
}) {
  if (!list.contains(beside)) return list;
  final moving = items.toSet();
  final found = [
    for (final entry in list)
      if (moving.contains(entry)) entry,
  ];
  final rest = [
    for (final entry in list)
      if (!moving.contains(entry)) entry,
  ];
  final missing = moving.difference(found.toSet());
  final ordered = [
    ...found,
    for (final item in items)
      if (missing.contains(item)) item,
  ];
  final at = moving.contains(beside)
      ? list
            .takeWhile((entry) => entry != beside)
            .where((entry) => !moving.contains(entry))
            .length
      : rest.indexOf(beside) + (after ? 1 : 0);
  return rest..insertAll(at, ordered);
}
