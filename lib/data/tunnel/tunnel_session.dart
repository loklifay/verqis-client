import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../domain/traffic/telegram_endpoints.dart';
import '../../domain/connection/dual_path_mode.dart';
import '../../domain/connection/ipv6_mode.dart';
import '../../domain/connection/session_terms.dart';
import '../../domain/network/trusted_network.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/server/server.dart';
import '../../domain/settings/notification_parts.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/settings/proxy_profile.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/traffic/dpi_auto_name.dart';
import '../../domain/traffic/dpi_network_rungs.dart';
import '../../domain/traffic/dpi_service.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../domain/traffic/provider_rules.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../domain/traffic/traffic_selector.dart';
import '../config/config_keys.dart';
import '../config/geo_codes.dart';
import '../geo/geo_sets.dart';
import '../install/dns_configurator.dart';
import '../settings/preference_reader.dart';
import '../settings/session_preferences.dart';
import '../traffic/dpi_engine_plan.dart';
import '../traffic/dpi_presets.dart';
import '../traffic/profile_policy.dart';
import '../traffic/rule_translation.dart';
import 'selector_outbound.dart';
import 'session_terms_codec.dart';
import 'tunnel_config_codec.dart';

/// Shared by the window and the console binary, so a server connected from
/// either gets the same config. Every field is required so neither side can
/// forget a new one.
@immutable
final class TunnelSessionSettings {
  const TunnelSessionSettings._({
    required this.policy,
    required this.flowConditions,
    required this.onDesktop,
    required this.routesNames,
    required this.appEngineReady,
    required this.ikev2Available,
    required this.mtu,
    required this.reconnectOnNetworkChange,
    required this.waitForNetwork,
    required this.trustedNetworks,
    required this.bypassLocalNetwork,
    required this.ipv6,
    required this.quietNotification,
    required this.anonymousNotification,
    required this.hiddenOnLockScreen,
    required this.notificationParts,
    required this.overrideLocation,
    required this.proxy,
    required this.dualPath,
    required this.dpiStrategy,
    required this.bypassEverything,
    required this.autoBypassNames,
    required this.networkRungs,
    required this.manualBypassNames,
    required this.dpiClimb,
    required this.climbMarks,
    required this.services,
    required this.telegramRelay,
    required this.telegramEndpoints,
    required this.dpiEngineReady,
    required this.dpiEngineArguments,
    required this.dpiEnginePorts,
    required this.geoSetsReady,
    this.geoSets = GeoSets.empty,
    this.keepsRuleLists = true,
    this.matchesCategories = true,
    this.resolverSets,
    required this.now,
  });

  /// Readings of the settings live here, not at either call site.
  factory TunnelSessionSettings({
    required TrafficPolicy policy,
    required bool onDesktop,
    required bool routesNames,
    required bool appEngineReady,
    required bool ikev2Available,
    required int? mtu,
    required bool reconnectOnNetworkChange,
    required bool waitForNetwork,
    required List<TrustedNetwork> trustedNetworks,
    required bool networkRulesInService,
    required bool bypassLocalNetwork,
    required Ipv6Mode ipv6,
    required bool quietNotification,
    required bool anonymousNotification,
    required bool hiddenOnLockScreen,
    required NotificationParts notificationParts,
    required bool overrideLocation,
    required ProxyProfile proxy,
    required DualPathMode dualPath,
    required bool flowConditions,
    required bool dpiBypassEnabled,
    required DpiStrategy dpiStrategy,
    required bool bypassEverything,
    required bool autoLearnNames,
    required List<DpiAutoName> autoNames,
    required DpiNetworkRungs networkRungs,
    required List<String> manualNames,
    required bool climbStrategies,
    required List<DpiStrategy> climbOrder,
    required bool streamFakeAccepted,
    required Set<DpiService> services,
    required bool telegramRelay,
    required TelegramEndpoints telegramEndpoints,
    required bool dpiEngineReady,
    required List<String> dpiEngineArguments,
    required DpiEnginePorts dpiEnginePorts,
    required bool? geoSetsReady,
    GeoSets geoSets = GeoSets.empty,
    bool keepsRuleLists = true,
    bool matchesCategories = true,
    RuleSets? resolverSets,
    required DateTime now,
  }) {
    final climb = dpiClimbOf(climbOrder);
    final marks = dpiClimbMarks(climb);
    return TunnelSessionSettings._(
      policy: policy,
      flowConditions: flowConditions,
      onDesktop: onDesktop,
      routesNames: routesNames,
      appEngineReady: appEngineReady,
      ikev2Available: ikev2Available,
      mtu: mtu,
      reconnectOnNetworkChange: reconnectOnNetworkChange,
      waitForNetwork: waitForNetwork,
      // The service keeps its own copy, a second one would read as drift.
      trustedNetworks: networkRulesInService ? const [] : trustedNetworks,
      bypassLocalNetwork: bypassLocalNetwork,
      ipv6: ipv6,
      quietNotification: quietNotification,
      anonymousNotification: anonymousNotification,
      hiddenOnLockScreen: hiddenOnLockScreen,
      notificationParts: notificationParts,
      overrideLocation: overrideLocation,
      proxy: proxy,
      dualPath: dualPath,
      dpiStrategy: !dpiBypassEnabled
          ? DpiStrategy.none
          : streamFakeAccepted
          ? dpiStrategy
          : dpiStrategy.withoutStreamFake,
      bypassEverything: dpiBypassEnabled && bypassEverything,
      // Null, not empty: the router reads absence as «learn nothing».
      autoBypassNames: dpiBypassEnabled && autoLearnNames
          ? [
              for (final learned in autoNames)
                learned.onClimb(marks).cooledAt(now, marks),
            ]
          : null,
      networkRungs: dpiBypassEnabled && autoLearnNames
          ? networkRungs
                .prunedAt(now)
                .map((learned) => learned.onClimb(marks).cooledAt(now, marks))
          : const DpiNetworkRungs(),
      manualBypassNames: dpiBypassEnabled ? manualNames : const [],
      // In the screen's order, so a winner can be read off the same list.
      dpiClimb: dpiBypassEnabled && climbStrategies
          ? dpiWrittenClimb(climb, streamFakeAccepted: streamFakeAccepted)
          : const [],
      climbMarks: dpiBypassEnabled && climbStrategies ? marks : const [],
      services: dpiBypassEnabled
          ? dpiServiceStrategies(
              services,
              streamFakeAccepted: streamFakeAccepted,
            )
          : const {},
      telegramRelay: dpiBypassEnabled && telegramRelay,
      telegramEndpoints: dpiBypassEnabled
          ? telegramEndpoints
          : TelegramEndpoints.none,
      dpiEngineReady: dpiEngineReady,
      dpiEngineArguments: dpiBypassEnabled ? dpiEngineArguments : const [],
      dpiEnginePorts: dpiBypassEnabled
          ? dpiEnginePorts
          : standardDpiEnginePorts,
      geoSetsReady: geoSetsReady,
      geoSets: geoSets,
      keepsRuleLists: keepsRuleLists,
      matchesCategories: matchesCategories,
      resolverSets: resolverSets,
      now: now,
    );
  }

  /// For the side with no providers, what is not in the document is passed in.
  factory TunnelSessionSettings.fromPreferences(
    PreferenceReader preferences, {
    required TrafficPolicy policy,
    required List<TrustedNetwork> trustedNetworks,
    required ProxyProfile proxy,
    required bool onDesktop,
    required bool routesNames,
    required bool networkRulesInService,
    required bool appEngineReady,
    required bool dpiEngineReady,
    required bool? geoSetsReady,
    GeoSets geoSets = GeoSets.empty,
    bool keepsRuleLists = true,
    bool matchesCategories = true,
    RuleSets? resolverSets,
    required DateTime now,
  }) => TunnelSessionSettings(
    policy: policy,
    onDesktop: onDesktop,
    routesNames: routesNames,
    appEngineReady: appEngineReady,
    ikev2Available: false,
    mtu: storedMtu(preferences),
    reconnectOnNetworkChange: storedReconnect(preferences),
    waitForNetwork: storedWaitForNetwork(preferences),
    trustedNetworks: trustedNetworks,
    networkRulesInService: networkRulesInService,
    bypassLocalNetwork: storedLocalNetworkBypass(preferences),
    ipv6: storedIpv6Mode(preferences),
    quietNotification: storedQuietNotification(preferences),
    anonymousNotification: storedPrivacy(preferences)
        .hides(PrivacyCategory.notification),
    hiddenOnLockScreen: storedLockScreenNotificationHidden(preferences),
    notificationParts: storedNotificationParts(preferences),
    overrideLocation: storedLocationOverride(preferences),
    proxy: proxy,
    dualPath: storedDualPath(preferences),
    flowConditions: storedRuleFlowConditions(preferences),
    dpiBypassEnabled: storedDpiBypassEnabled(preferences),
    dpiStrategy: storedDpiStrategy(preferences),
    bypassEverything: storedBypassEverything(preferences),
    autoLearnNames: storedDpiAutoLearn(preferences),
    autoNames: storedDpiAutoNames(preferences),
    networkRungs: storedDpiNetworkRungs(preferences),
    manualNames: storedDpiManualNames(preferences),
    climbStrategies: storedDpiAutoStrategy(preferences),
    climbOrder: storedDpiClimbOrder(preferences),
    streamFakeAccepted: storedStreamFakeAccepted(preferences),
    services: storedDpiServices(preferences),
    telegramRelay: storedDpiTelegramRelay(preferences),
    telegramEndpoints: storedTelegramEndpoints(preferences),
    dpiEngineReady: dpiEngineReady,
    dpiEngineArguments: storedDpiEngineArguments(preferences),
    dpiEnginePorts: storedDpiEnginePorts(preferences),
    geoSetsReady: geoSetsReady,
    geoSets: geoSets,
    keepsRuleLists: keepsRuleLists,
    matchesCategories: matchesCategories,
    resolverSets: resolverSets,
    now: now,
  );

  final TrafficPolicy policy;

  /// The switch of the advanced rules, off for a profile's rules as well.
  final bool flowConditions;
  final bool onDesktop;
  final bool routesNames;
  final bool appEngineReady;

  /// The console runs on the desktop, where no system raises IKEv2.
  final bool ikev2Available;
  final int? mtu;
  final bool reconnectOnNetworkChange;

  /// Read by the Windows service alone.
  final bool waitForNetwork;
  final List<TrustedNetwork> trustedNetworks;
  final bool bypassLocalNetwork;
  final Ipv6Mode ipv6;
  final bool quietNotification;
  final bool anonymousNotification;

  /// Android only: the desktop service writes into no shade.
  final bool hiddenOnLockScreen;
  final NotificationParts notificationParts;

  /// Android only: the service stands in for the location providers.
  final bool overrideLocation;

  /// A document of its own, since it holds a password.
  final ProxyProfile proxy;
  final DualPathMode dualPath;
  final DpiStrategy dpiStrategy;
  final bool bypassEverything;
  final List<DpiAutoName>? autoBypassNames;

  /// The rungs of those names on each network they were learned on, the
  /// service picks by the network under the session.
  final DpiNetworkRungs networkRungs;

  /// Written with the bypass in a session with no server, learning or not.
  final List<String> manualBypassNames;
  final List<DpiStrategy> dpiClimb;

  /// The mark of each set of [dpiClimb], which a learned rung follows when the
  /// climb is reordered.
  final List<String> climbMarks;

  /// What each chosen service is written with, empty while the bypass is off.
  final Map<DpiService, DpiStrategy> services;

  /// Bridges flows to a blocked Telegram datacenter over a WebSocket.
  final bool telegramRelay;

  /// What the relay tries before the direct endpoint.
  final TelegramEndpoints telegramEndpoints;

  /// Windows: the service holds winws2, so the bypass is the real zapret2.
  final bool dpiEngineReady;

  /// winws2's own arguments for the names written by hand.
  final List<String> dpiEngineArguments;

  final DpiEnginePorts dpiEnginePorts;

  /// Null while unknown, which refuses nothing. Both tables are cut down, so a
  /// device with tables may still lack a set a rule names.
  final bool? geoSetsReady;

  /// The sets the installed tables name: a set they do not would make the
  /// core refuse the whole config, so the session is refused here, by name.
  final GeoSets geoSets;

  /// False under a desktop service that keeps no list files, where a list
  /// rule acts on nothing.
  final bool keepsRuleLists;

  /// Whether a WireGuard-family engine matches categories of `geosite.dat`.
  final bool matchesCategories;

  /// What the lists and categories hold of the names with a resolver of their
  /// own, by which the core's question to it goes the way of the name.
  final RuleSets? resolverSets;

  /// What a server's flag that runs out is read against.
  final DateTime now;

  /// Refuses a session naming a missing country or category, as dropping those
  /// rules would send that traffic the other way. [fromSource] is a server a
  /// subscription or a gateway placed, [providerRules] its accepted set.
  Result<Map<String, Object?>> configFor(
    Server server, {
    required bool fromSource,
    required SettingsProfile? profile,
    Iterable<Server> servers = const [],
    String? containerName,
    int? endpointPort,
    bool cutHandshake = false,
    XrayEntrance? entrance,
    List<String> subscriptionResolvers = const [],
    List<TrafficRule> providerRules = const [],
    Map<String, String> selectorChoices = const {},
    Map<String, Duration> selectorAnswers = const {},
    String? anchorServerId,
  }) {
    final chosen = policyUnder(policy, profile);
    final resolved = flowConditions ? chosen : chosen.withoutFlowConditions;
    // From the profile's selectors: a server's own settings may carry others.
    final selectorPicks = {
      for (final selector in resolved.selectors)
        if (selector.enabled)
          selector.id: ?selectorPick(
            selector,
            chosen: selectorChoices[selector.id],
            answers: selectorAnswers,
            leadsTo: (id) => selectorOutboundOf(servers.withId(id)) != null,
          ),
    };
    final network =
        profile?.overNetwork(SessionNetwork(ipv6: ipv6, mtu: mtu)) ??
        SessionNetwork(ipv6: ipv6, mtu: mtu);
    final built = _build(
      server,
      policy: resolved,
      network: network,
      servers: servers,
      containerName: containerName,
      endpointPort: endpointPort,
      cutHandshake: cutHandshake,
      entrance: entrance,
      seekAmneziaDns: seeksAmneziaDns(server, resolved, fromSource: fromSource),
      subscriptionResolvers: subscriptionResolvers,
      providerRules: providerRules,
      selectorPicks: selectorPicks,
    );
    if (built case Success(:final value)) {
      if (geoSets.firstUnnamed(geoCodesInTunnelConfig(value)) case (
        :final code,
        kind: _,
      )) {
        return Result.failure(
          ConfigFailure(ConfigFailureReason.geoSetUnknown, detail: code),
        );
      }
    }
    if (built case Success(:final value)
        when geoSetsReady == false && tunnelConfigNamesGeoSets(value)) {
      return const Result.failure(
        ConfigFailure(ConfigFailureReason.geoTablesMissing),
      );
    }
    final terms = encodeSessionTerms(
      SessionTerms(
        anchorServerId: anchorServerId,
        endpointPort: endpointPort,
        answers: _pinnedAnswers(resolved, selectorPicks, selectorAnswers),
      ),
    );
    return switch (built) {
      Success(:final value) when terms != null => Result.success({
        ...value,
        ConfigKeys.sessionTerms: terms,
      }),
      _ => built,
    };
  }

  /// The servers pinned alone lead each selector to the same pick again. Null
  /// with no selector pinned for the session.
  static Map<String, Duration>? _pinnedAnswers(
    TrafficPolicy policy,
    Map<String, SelectorPick> picks,
    Map<String, Duration> answers,
  ) {
    final pinned = policy.selectors.where(
      (selector) =>
          selector.enabled &&
          selector.mode == SelectorMode.auto &&
          selector.autoPick == SelectorAutoPick.session,
    );
    if (pinned.isEmpty) return null;
    return {
      for (final selector in pinned)
        if (picks[selector.id] case SelectorPickServer(:final serverId))
          serverId: ?answers[serverId],
    };
  }

  Result<Map<String, Object?>> _build(
    Server server, {
    required TrafficPolicy policy,
    required SessionNetwork network,
    required Iterable<Server> servers,
    required String? containerName,
    required int? endpointPort,
    required bool cutHandshake,
    required XrayEntrance? entrance,
    required bool seekAmneziaDns,
    required List<String> subscriptionResolvers,
    required List<TrafficRule> providerRules,
    required Map<String, SelectorPick> selectorPicks,
  }) => buildTunnelConfig(
    server,
    servers: servers,
    containerName: containerName,
    endpointPort: endpointPort,
    cutHandshake: cutHandshake,
    entrance: entrance,
    seekAmneziaDns: seekAmneziaDns,
    subscriptionResolvers: subscriptionResolvers,
    policy: withProviderRules(
      withActingResolverDirections(
        policy,
        protocol:
            (containerName == null
                    ? server.defaultContainer
                    : server.tunnelContainerNamed(containerName))
                ?.container
                ?.protocol,
        onDesktop: onDesktop,
        routesNames: routesNames,
      ),
      providerRules,
    ),
    selectorPicks: selectorPicks,
    now: now,
    onDesktop: onDesktop,
    routesNames: routesNames,
    appEngineReady: appEngineReady,
    keepsRuleLists: keepsRuleLists,
    matchesCategories: matchesCategories,
    resolverSets: resolverSets,
    ikev2Available: ikev2Available,
    mtu: network.mtu,
    reconnectOnNetworkChange: reconnectOnNetworkChange,
    waitForNetwork: waitForNetwork,
    trustedNetworks: trustedNetworks,
    bypassLocalNetwork: bypassLocalNetwork,
    ipv6: network.ipv6,
    quietNotification: quietNotification,
    anonymousNotification: anonymousNotification,
    hiddenOnLockScreen: hiddenOnLockScreen,
    notificationParts: notificationParts,
    overrideLocation: overrideLocation,
    proxy: proxy,
    dualPath: dualPath,
    dpiStrategy: dpiStrategy,
    bypassEverything: bypassEverything,
    autoBypassNames: autoBypassNames,
    networkRungs: networkRungs,
    manualBypassNames: manualBypassNames,
    dpiClimb: dpiClimb,
    dpiClimbMarks: climbMarks,
    services: services,
    telegramRelay: telegramRelay,
    telegramEndpoints: telegramEndpoints,
    dpiEngineReady: dpiEngineReady,
    dpiEngineArguments: dpiEngineArguments,
    dpiEnginePorts: dpiEnginePorts,
  );
}
