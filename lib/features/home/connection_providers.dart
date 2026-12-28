import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/ip/local_networks.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/config/second_obfuscation.dart';
import '../../data/config/config_keys.dart';
import '../../data/desktop/service_client.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/geo/geo_providers.dart';
import '../../data/geo/geo_sets.dart';
import '../../data/geo/geo_tables.dart';
import '../../data/net/https_fetch.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/config/ipv6_family.dart';
import '../../data/config/json_read.dart';
import '../../data/settings/proxy_codec.dart';
import '../../data/config/port_range_codec.dart';
import '../../data/tunnel/server_circle_config.dart';
import '../../data/tunnel/endpoint_choice.dart';
import '../../data/tunnel/selector_outbound.dart';
import '../../data/tunnel/server_resolvers.dart';
import '../../data/tunnel/handshake_probe.dart';
import '../../data/tunnel/knock.dart';
import '../../data/config/traffic_cover_codec.dart';
import '../../data/tunnel/tunnel_channel.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../data/traffic/dns_transport_effect.dart';
import '../../data/traffic/profile_policy.dart';
import '../../data/traffic/rule_translation.dart';
import '../../data/tunnel/tunnel_config_codec.dart';
import '../../data/tunnel/tunnel_session.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/dual_path_mode.dart';
import '../../domain/connection/live_answer.dart';
import '../../domain/connection/ipv6_mode.dart';
import '../../domain/connection/connection_variant.dart';
import '../../domain/connection/session_terms.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/settings/experimental_feature.dart';
import '../../domain/traffic/key_bound_rules.dart';
import '../../domain/traffic/provider_rules.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/port_range.dart';
import '../../domain/server/knock.dart';
import '../../domain/server/local_session.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_catalog.dart';
import '../../domain/settings/settings_profile.dart';
import '../../domain/server/traffic_cover.dart';
import '../../domain/settings/proxy_profile.dart';
import '../networks/network_servers_config.dart';
import '../networks/trusted_networks_providers.dart';
import '../servers/liveness_providers.dart';
import '../servers/premium_providers.dart';
import '../servers/provider_geo_tables_providers.dart';
import '../servers/provider_rules_providers.dart';
import '../servers/servers_providers.dart';
import '../settings/local_network_routes_providers.dart';
import '../settings/privacy_providers.dart';
import '../settings/proxy_providers.dart';
import '../settings/settings_profiles_providers.dart';
import '../settings/settings_providers.dart';
import '../settings/widget_look_providers.dart';
import '../traffic/apps_providers.dart';
import '../traffic/dpi_auto_providers.dart';
import '../traffic/dpi_engine_providers.dart';
import '../traffic/rule_list_providers.dart';
import '../traffic/selector_providers.dart';
import '../traffic/split_driver_providers.dart';
import '../traffic/telegram_community_providers.dart';
import '../traffic/geo_tables_providers.dart';
import '../traffic/traffic_providers.dart';
import 'live_reconfigure_providers.dart';
import 'next_attempt_providers.dart';
import 'server_switch_providers.dart';
import '../../data/traffic/name_probe.dart';

part 'connection_providers.g.dart';

const AppLogger _logger = AppLogger('connection');

/// As a circle of servers: both travel to the Android service in one message.
const int _spareBudgetChars = serverCircleBudgetChars;

/// How long a stop is waited on before the tunnel is taken as down anyway.
@Riverpod(keepAlive: true)
Duration disconnectTimeout(Ref ref) => const Duration(seconds: 5);

/// The config for the next connection. Null with no server, a failure when the
/// server has nothing this port can raise a tunnel with.
@Riverpod(keepAlive: true)
Result<Map<String, Object?>>? activeTunnelConfig(Ref ref) =>
    _activeConfigUnder(ref, null);

/// [activeTunnelConfig] with [unstored] in place of what is stored: a draft is
/// offered to the live session before it is written. Its own provider, so the
/// settings it watches subscribe it rather than the caller.
@riverpod
Result<Map<String, Object?>>? draftTunnelConfig(
  Ref ref,
  UnstoredSettings unstored,
) => _activeConfigUnder(ref, unstored);

Result<Map<String, Object?>>? _activeConfigUnder(
  Ref ref,
  UnstoredSettings? unstored,
) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final settings = _sessionSettingsOf(
    ref,
    standard: switch (unstored?.standard) {
      final standard? => policyInForce(
        standard,
        onDesktop: ref.watch(onDesktopHostProvider),
      ),
      null => null,
    },
  );
  final profile = unstored?.profile;
  final terms = ref.watch(sessionTermsControllerProvider);
  final endpointPort = terms.portOf(server.id);
  final anchor = _serverOf(ref, terms.anchorOf(server.id));
  final built = tunnelConfigWith(
    ref,
    settings,
    server,
    endpointPort: endpointPort,
    anchor: anchor,
    unstoredProfile: profile,
  );
  // Listed for a later move, a server goes under its own profile and port.
  final listedAsBuilt = endpointPort == null && anchor == null;
  final others = <(String, String?), Result<Map<String, Object?>>>{};
  Result<Map<String, Object?>> configOf(Server other, {String? containerName}) {
    final chosen = other.entersBy(containerName);
    if (chosen && other.id == server.id && listedAsBuilt) return built;
    return others.putIfAbsent(
      (other.id, chosen ? null : containerName),
      () => tunnelConfigWith(
        ref,
        settings,
        other,
        containerName: chosen ? null : containerName,
        unstoredProfile: profile,
      ),
    );
  }

  final withRules = withNetworkServers(ref, built, configOf: configOf);
  // The notification's «Change server» and the widget's larger faces step it.
  final stepped =
      settings.notificationParts.nextServer ||
      (ref.watch(widgetPlacedProvider).value ?? false);
  if (settings.onDesktop || !stepped) return withRules;
  final servers = ref.watch(serversControllerProvider).value;
  if (servers == null) return withRules;
  return withServerCircle(
    withRules,
    activeId: server.id,
    catalog: servers.catalog,
    servers: servers.servers.byId(),
    configOf: configOf,
  );
}

Server? _serverOf(Ref ref, String? serverId) =>
    serverId == null ? null : ref.watch(serverByIdProvider(serverId));

/// The terms of the session up or of the last one: read again on a rebuild,
/// they would make the config look drifted.
@Riverpod(keepAlive: true)
class SessionTermsController extends _$SessionTermsController {
  @override
  SessionTerms build() => const SessionTerms();

  void hold(SessionTerms terms) => state = terms;
}

/// The server a chain set out from, while its session stands on another one.
@Riverpod(keepAlive: true)
Server? sessionAnchor(Ref ref) {
  final serverId = ref.watch(activeServerProvider)?.id;
  if (serverId == null) return null;
  return _serverOf(
    ref,
    ref.watch(sessionTermsControllerProvider).anchorOf(serverId),
  );
}

@Riverpod(keepAlive: true)
Map<String, Duration>? sessionAnswers(Ref ref) =>
    ref.watch(sessionTermsControllerProvider).answers;

/// What a selector pinned for the session picks by, over the entrance it would
/// lead through alone.
Map<String, Duration> freshSelectorAnswers(Ref ref) {
  final servers = ref.read(serversControllerProvider).value?.servers;
  return ref.read(serverLivenessControllerProvider).freshAnswersOf([
    for (final server in servers ?? const <Server>[])
      ?selectorEntranceOf(server),
  ]);
}

/// Separate from [activeTunnelConfig], which the drift notice compares against.
/// Not kept alive, as the drawn port is a part of the key.
@riverpod
Result<Map<String, Object?>>? variantTunnelConfig(
  Ref ref,
  ConnectionVariant variant, {
  String? anchorServerId,
}) {
  final server = ref
      .watch(serversControllerProvider)
      .value
      ?.servers
      .where((candidate) => candidate.id == variant.serverId)
      .firstOrNull;
  if (server == null) return null;
  final container = server.containers
      .where((container) => container.containerName == variant.containerName)
      .firstOrNull;
  final switched = switch (variant) {
    ConnectionVariant(secondSet: true) when container != null =>
      switchedObfuscation(container),
    ConnectionVariant(viaSpareEntry: true) => container?.throughSpareEntry,
    _ => null,
  };
  return tunnelConfigOf(
    ref,
    switched == null ? server : server.withContainer(switched),
    containerName: variant.containerName,
    endpointPort: variant.endpointPort,
    cutHandshake: variant.cutHandshake,
    entrance: variant.entrance,
    anchor: anchorServerId == server.id ? null : _serverOf(ref, anchorServerId),
  );
}

/// Everything but the server is decided once, so two ways into one server get
/// the same settings.
Result<Map<String, Object?>> tunnelConfigOf(
  Ref ref,
  Server server, {
  String? containerName,
  int? endpointPort,
  bool cutHandshake = false,
  XrayEntrance? entrance,
  Server? anchor,
}) => tunnelConfigWith(
  ref,
  _sessionSettingsOf(ref),
  server,
  containerName: containerName,
  endpointPort: endpointPort,
  cutHandshake: cutHandshake,
  entrance: entrance,
  anchor: anchor,
);

bool _policyUnread(AsyncValue<TrafficPolicy> read) =>
    read.hasError || identical(read.value, unreadTrafficPolicy);

/// [tunnelConfigOf] on settings already read, for several servers of one
/// recomputation. The profile is [anchor]'s where one is named, and
/// [unstoredProfile] stands in for the stored one under its id.
Result<Map<String, Object?>> tunnelConfigWith(
  Ref ref,
  TunnelSessionSettings settings,
  Server server, {
  String? containerName,
  int? endpointPort,
  bool cutHandshake = false,
  XrayEntrance? entrance,
  Server? anchor,
  SettingsProfile? unstoredProfile,
}) {
  final List<TrafficRule> providerRules;
  switch (ref.watch(ruleSetsOfServerProvider(server.id))) {
    case Success(:final value):
      providerRules = value;
    case Failure(:final failure):
      return Result.failure(failure);
  }
  // Rules unknown are a refusal, not none at all.
  if (_policyUnread(ref.watch(trafficPolicyControllerProvider))) {
    return const Result.failure(
      StorageFailure(StorageFailureReason.unreadable),
    );
  }
  // A server's own settings unknown is a refusal, not the standard ones.
  final SettingsProfiles profiles;
  switch (ref.watch(sessionProfilesProvider)) {
    case Success(:final value):
      profiles =
          unstoredProfile != null && value.byId(unstoredProfile.id) != null
          ? value.withProfile(unstoredProfile)
          : value;
    case Failure(:final failure):
      return Result.failure(failure);
  }
  final catalog =
      ref.read(serversControllerProvider).value?.catalog ?? ServerCatalog.empty;
  final group = catalog.groupOf(server.id);
  return settings.configFor(
    server,
    profile: sessionProfile(
      profiles,
      catalog,
      anchor ?? server,
      containerName: anchor == null ? containerName : null,
    ),
    // Read, not watched: the autotune writes to the list mid-run.
    servers: ref.read(serversControllerProvider).value?.servers ?? const [],
    containerName: containerName,
    endpointPort: endpointPort,
    cutHandshake: cutHandshake,
    entrance: entrance,
    fromSource: group?.isManaged ?? false,
    subscriptionResolvers: group?.subscription?.serverResolvers ?? const [],
    providerRules: providerRules,
    selectorChoices: ref.watch(selectorChoicesProvider),
    selectorAnswers:
        ref.watch(sessionAnswersProvider) ?? freshSelectorAnswers(ref),
    anchorServerId: anchor?.id,
  );
}

/// Every setting a session carries besides its server and that server's
/// profile, read once. [standard] stands in for the stored policy.
TunnelSessionSettings _sessionSettingsOf(
  Ref ref, {
  TrafficPolicy? standard,
}) => TunnelSessionSettings(
  now: DateTime.now(),
  policy: standard ?? ref.watch(standardTrafficPolicyProvider),
  onDesktop: ref.watch(onDesktopHostProvider),
  routesNames: ref.watch(nameRoutingProvider),
  appEngineReady:
      ref.watch(splitDriverControllerProvider).value?.ready ?? false,
  ikev2Available: ref.watch(deviceTraitsControllerProvider).supportsIkev2,
  mtu: ref.watch(mtuControllerProvider),
  reconnectOnNetworkChange: ref.watch(reconnectControllerProvider),
  waitForNetwork: ref.watch(waitForNetworkControllerProvider),
  // Not even read where the service holds the list: it is a disk read.
  trustedNetworks: ref.watch(networkRulesInServiceProvider)
      ? const []
      : ref.watch(trustedNetworksControllerProvider).value ?? const [],
  networkRulesInService: ref.watch(networkRulesInServiceProvider),
  bypassLocalNetwork: ref.watch(localNetworkControllerProvider),
  ipv6: ref.watch(ipv6ModeControllerProvider),
  quietNotification: ref.watch(quietNotificationControllerProvider),
  anonymousNotification: ref.watch(
    privacyHidesProvider(PrivacyCategory.notification),
  ),
  hiddenOnLockScreen: ref.watch(lockScreenNotificationControllerProvider),
  notificationParts: ref.watch(notificationPartsControllerProvider),
  overrideLocation: ref.watch(locationOverrideControllerProvider),
  proxy: ref.watch(activeProxyProfileProvider),
  dualPath: ref.watch(dualPathControllerProvider),
  flowConditions: ref.watch(ruleFlowConditionsControllerProvider),
  dpiBypassEnabled: ref.watch(dpiBypassEnabledControllerProvider),
  dpiStrategy: ref.watch(dpiStrategyControllerProvider),
  bypassEverything: ref.watch(dpiBypassEverythingControllerProvider),
  autoLearnNames: ref.watch(dpiAutoLearnControllerProvider),
  autoNames: ref.watch(dpiAutoNamesControllerProvider),
  networkRungs: ref.watch(dpiNetworkRungsControllerProvider),
  manualNames: ref.watch(dpiManualNamesControllerProvider),
  climbStrategies: ref.watch(dpiAutoStrategyControllerProvider),
  climbOrder: ref.watch(dpiClimbOrderControllerProvider),
  streamFakeAccepted: ref
      .watch(experimentalAcceptanceControllerProvider)
      .contains(ExperimentalFeature.dpiFakeStream),
  services: ref.watch(dpiServicesControllerProvider),
  telegramRelay: ref.watch(dpiTelegramRelayControllerProvider),
  telegramEndpoints: ref.watch(telegramEndpointsProvider),
  dpiEngineReady: ref.watch(dpiEngineControllerProvider).value?.ready ?? false,
  dpiEngineArguments: ref.watch(dpiEngineArgumentsControllerProvider),
  dpiEnginePorts: ref.watch(dpiEnginePortsControllerProvider),
  geoSetsReady: switch (ref.watch<AsyncValue<GeoTablesManifest?>>(
    installedGeoTablesProvider,
  )) {
    AsyncData(:final value) => value != null && _carriesWhatIsNamed(ref, value),
    _ => null,
  },
  geoSets: ref.watch(installedGeoTablesProvider).value?.sets ?? GeoSets.empty,
  keepsRuleLists: ref.watch(serviceKeepsRuleListsProvider).value ?? true,
  matchesCategories: ref.watch(serviceMatchesCategoriesProvider),
  resolverSets: ref.watch(resolverSetsProvider).value,
);

/// Whether the categories table carries every set the rules name. If not, the
/// session is refused over the tables.
bool _carriesWhatIsNamed(Ref ref, GeoTablesManifest manifest) {
  for (final code in ref.watch(geoCodesInUseProvider).categories) {
    if (manifest.sets.knowsCategory(code) &&
        !manifest.sets.carriesCategory(code)) {
      return false;
    }
  }
  return true;
}

/// Whether the server issued a second-family address, asked of the config so a
/// server patched by hand answers truthfully.
@Riverpod(keepAlive: true)
bool ipv6AddressIssued(Ref ref) {
  final client = ref
      .watch(activeServerProvider)
      ?.defaultContainer
      ?.protocolConfig
      .client;
  if (client == null) return false;
  return carriesIpv6Address(readString(client, ConfigKeys.clientIp));
}

/// The config the live session carries, as far as this window can vouch for
/// it: the one it raised or last sent, else the next connection's while the
/// platform's digest matches. The platform's digest wins over the window's.
@Riverpod(keepAlive: true)
LiveSessionConfig liveSessionConfig(Ref ref) {
  final digest = ref.watch(runningConfigDigestControllerProvider);
  if (ref.watch(runningTunnelConfigProvider) case final running?
      when digest == null ||
          running[ConfigKeys.sessionConfigDigest] == digest) {
    return LiveSessionRead(running);
  }
  if (ref.watch(connectionStateControllerProvider).isDown) {
    return const NoLiveSession();
  }
  if (digest == null) return const LiveSessionUnread();
  return switch (ref.watch(activeTunnelConfigProvider)) {
    Success(:final value)
        when value[ConfigKeys.sessionConfigDigest] == digest =>
      LiveSessionRead(value),
    _ => const LiveSessionUnread(),
  };
}

sealed class LiveSessionConfig {
  const LiveSessionConfig();
}

final class NoLiveSession extends LiveSessionConfig {
  const NoLiveSession();
}

final class LiveSessionRead extends LiveSessionConfig {
  const LiveSessionRead(this.config);

  final Map<String, Object?> config;

  @override
  bool operator ==(Object other) =>
      other is LiveSessionRead && identical(other.config, config);

  @override
  int get hashCode => identityHashCode(config);
}

/// Raised past this window, by the console or before it opened, under a
/// config it cannot match.
final class LiveSessionUnread extends LiveSessionConfig {
  const LiveSessionUnread();
}

/// What the session does with the second family, read off the routes and
/// address it carries: a live edit it refused, or a fallback onto another
/// server, leaves it running otherwise than the setting says.
@Riverpod(keepAlive: true)
Ipv6InEffect ipv6InEffect(Ref ref) {
  final next = _nextIpv6(ref);
  return switch (ref.watch(liveSessionConfigProvider)) {
    NoLiveSession() => next,
    LiveSessionUnread() => _reportedIpv6(
      ref.watch(runningSessionControllerProvider),
      next,
    ),
    LiveSessionRead(:final config) => _sessionIpv6(config, next),
  };
}

/// A session this window cannot read is taken at its engine's word, where the
/// platform gives one.
Ipv6InEffect _reportedIpv6(RunningSession? session, Ipv6InEffect next) =>
    switch (session) {
      RunningSession(ipv6: final mode?, :final protocol) => _ipv6(
        mode,
        onXray: protocol == VpnProtocol.xray,
        next: next.mode,
      ),
      _ => _unread(next),
    };

/// [mode] is the live session's where it can be read, else the next
/// connection's. [next] is the next connection's where the two differ.
/// [unread] is a session up whose routes this window cannot read.
typedef Ipv6InEffect = ({
  Ipv6Mode mode,
  bool onXray,
  bool ownRoutes,
  Ipv6Mode? next,
  bool unread,
});

Ipv6InEffect _nextIpv6(Ref ref) {
  final chosen = ref.watch(activeSessionNetworkProvider).ipv6;
  if (ref.watch(activeServerOnXrayProvider)) {
    return _ipv6(xrayIpv6Mode(chosen), onXray: true);
  }
  final client = ref
      .watch(activeServerProvider)
      ?.defaultContainer
      ?.protocolConfig
      .client;
  if (client != null) {
    if (ipv6ModeOfRoutes(withIpv6Mode(client, chosen)) case final mode?) {
      return _ipv6(mode, ownRoutes: namesOwnRoutes(client));
    }
  }
  return _ipv6(
    chosen.effectiveFor(addressIssued: ref.watch(ipv6AddressIssuedProvider)),
  );
}

Ipv6InEffect _sessionIpv6(Map<String, Object?> running, Ipv6InEffect next) {
  if (enumNamed(Ipv6Mode.values, readString(running, ConfigKeys.ipv6Mode))
      case final Ipv6Mode xray) {
    return _ipv6(xray, onXray: true, next: next.mode);
  }
  final protocol = VpnProtocol.fromWireName(
    readString(running, ConfigKeys.protocol) ?? '',
  );
  if (protocol == null) return _unread(next);
  final data = readObject(running, protocol.configDataKey);
  final mode = ipv6ModeOfRoutes(data);
  if (mode == null) return _unread(next);
  return _ipv6(mode, ownRoutes: namesOwnRoutes(data), next: next.mode);
}

Ipv6InEffect _ipv6(
  Ipv6Mode mode, {
  bool onXray = false,
  bool ownRoutes = false,
  Ipv6Mode? next,
}) => (
  mode: mode,
  onXray: onXray,
  ownRoutes: ownRoutes,
  next: next == mode ? null : next,
  unread: false,
);

Ipv6InEffect _unread(Ipv6InEffect next) => (
  mode: next.mode,
  onXray: next.onXray,
  ownRoutes: next.ownRoutes,
  next: null,
  unread: true,
);

/// The live session's protocol, else the chosen server's: a session raised by
/// the fallback on another server is that server's.
@Riverpod(keepAlive: true)
bool sessionRunsInSystem(Ref ref) {
  final running = ref.watch(runningTunnelConfigProvider);
  final name = running == null
      ? ref.watch(activeProtocolProvider)?.wireName
      : readString(running, ConfigKeys.protocol);
  return name != null &&
      (VpnProtocol.fromWireName(name)?.runsInSystem ?? false);
}

/// XRay is issued no address of the family at all, which a patch does not
/// change, unlike a WireGuard server short of one.
@Riverpod(keepAlive: true)
bool activeServerOnXray(Ref ref) =>
    ref.watch(activeServerProvider)?.defaultContainer?.protocolConfig
        is XrayProtocolConfig;

/// [ConnectionStateController.carries] for a widget. A session nobody names is
/// taken for the chosen server's.
@riverpod
bool tunnelCarries(Ref ref, String serverId) =>
    !ref.watch(connectionStateControllerProvider).isDown &&
    (_carried(
          serverId,
          session: ref.watch(runningSessionControllerProvider),
          running: ref.watch(runningTunnelConfigProvider),
        ) ??
        ref.watch(activeServerProvider)?.id == serverId);

/// The container of [serverId] the tunnel rides, null while it rides none. A
/// session that names none is taken for the server's default one.
@riverpod
String? carriedContainer(Ref ref, String serverId) {
  if (!ref.watch(tunnelCarriesProvider(serverId))) return null;
  return ref.watch(runningSessionControllerProvider)?.container ??
      readString(
        ref.watch(runningTunnelConfigProvider) ?? const {},
        ConfigKeys.sessionContainer,
      ) ??
      ref.watch(serverByIdProvider(serverId))?.defaultContainer?.containerName;
}

@riverpod
bool tunnelCarriesContainer(Ref ref, String serverId, String containerName) =>
    ref.watch(carriedContainerProvider(serverId)) == containerName;

/// Null when neither the platform nor this window names the session.
bool? _carried(
  String? serverId, {
  required RunningSession? session,
  required Map<String, Object?>? running,
}) {
  if (serverId == null) return false;
  if (session != null) return session.belongsTo(serverId);
  if (running == null) return null;
  return running[ConfigKeys.sessionServerId] == serverId;
}

/// Asked of the config rather than the setting alone: a config that names its
/// own addresses is left as it is.
@Riverpod(keepAlive: true)
bool ipv6LeavesTheTunnel(Ref ref) {
  final config = ref
      .watch(activeServerProvider)
      ?.defaultContainer
      ?.protocolConfig;
  if (config == null) return false;
  return leavesIpv6OutsideTheTunnel(
    config,
    ref.watch(activeSessionNetworkProvider).ipv6,
  );
}

/// Whether the session routes IPv6 into the tunnel: the family then has
/// somewhere to go, so a tunnel with no named rule into it is still not idle.
@Riverpod(keepAlive: true)
bool ipv6EntersTheTunnel(Ref ref) {
  final client = ref
      .watch(activeServerProvider)
      ?.defaultContainer
      ?.protocolConfig
      .client;
  if (client == null) return false;
  return carriesIpv6InsideTheTunnel(
    client,
    ref.watch(activeSessionNetworkProvider).ipv6,
  );
}

/// The rules the default container's config arrived under. A fallback on
/// another container reads that one's.
@Riverpod(keepAlive: true)
KeyBoundRules activeKeyBoundRules(Ref ref) =>
    ref.watch(activeServerProvider)?.defaultContainer?.keyBoundRules ??
    KeyBoundRules.empty;

/// The device rules over the subscription's set, with the key's laid over
/// both. Never what the screens edit or export, which must not include
/// somebody else's rules. A session refused over the set has none of it.
@Riverpod(keepAlive: true)
TrafficPolicy effectiveTrafficPolicy(Ref ref) {
  final server = ref.watch(activeServerProvider);
  return rulesInEffect(
    ref.watch(activeTrafficPolicyProvider),
    server: server,
    flowConditions: ref.watch(ruleFlowConditionsControllerProvider),
    providerRules: switch (ref.watch(ruleSetsOfServerProvider(server?.id))) {
      Success(:final value) => value,
      Failure() => const [],
    },
    onDesktop: ref.watch(onDesktopHostProvider),
    routesNames: ref.watch(nameRoutingProvider),
  );
}

/// Whether the flow classifier decides this session instead of the interface.
@Riverpod(keepAlive: true)
bool classifyingSession(Ref ref) {
  final protocol = ref.watch(activeProtocolProvider);
  if (protocol == null) return false;
  return nameRulesAct(
    ref.watch(effectiveTrafficPolicyProvider),
    protocol: protocol,
    onDesktop: ref.watch(onDesktopHostProvider),
    routesNames: ref.watch(nameRoutingProvider),
  );
}

/// The Windows service estimates from the physical link what a WireGuard-family
/// session leaves past the tunnel. XRay and the proxy port get no estimate.
@Riverpod(keepAlive: true)
bool bypassEstimateSupported(Ref ref) => Platform.isWindows;

@Riverpod(keepAlive: true)
bool estimatingBypass(Ref ref) {
  if (!ref.watch(bypassEstimateSupportedProvider) ||
      ref.watch(activeProxyProfileProvider).enabled) {
    return false;
  }
  return switch (ref.watch(activeProtocolProvider)) {
    VpnProtocol.awg || VpnProtocol.wireGuard => true,
    _ => false,
  };
}

/// Whether this session carries anything at all, and whether the answer is the
/// one the policy asked for.
@Riverpod(keepAlive: true)
UnusedTunnel unusedTunnel(Ref ref) {
  final protocol = ref.watch(activeProtocolProvider);
  if (protocol == null) return UnusedTunnel.no;
  final policy = ref.watch(effectiveTrafficPolicyProvider);
  final onDesktop = ref.watch(onDesktopHostProvider);
  if (!policy.emptiesTunnel(onDesktop: onDesktop)) return UnusedTunnel.no;

  // A family the site default never named still enters it.
  if (ref.watch(ipv6EntersTheTunnelProvider)) return UnusedTunnel.no;

  return defaultDirectionActs(
        protocol: protocol,
        onDesktop: onDesktop,
        routesNames: ref.watch(nameRoutingProvider),
      )
      ? UnusedTunnel.carriesNothing
      : UnusedTunnel.choiceIgnored;
}

/// Whether this session hands the routes to the desktop service, and the DNS
/// restriction of the tunnel service along with them.
@Riverpod(keepAlive: true)
bool nameBypassSession(Ref ref) {
  final protocol = ref.watch(activeProtocolProvider);
  if (protocol == null) return false;
  final policy = ref.watch(effectiveTrafficPolicyProvider);
  // The driver's status is a call to the service, asked only under a list.
  final listsPrograms =
      policy.appsEnabled && policy.appsFor(onDesktop: true).isNotEmpty;
  return serviceOwnsRoutes(
    policy,
    protocol: protocol,
    onDesktop: ref.watch(onDesktopHostProvider),
    routesNames: ref.watch(nameRoutingProvider),
    bypassLocalNetwork: ref.watch(localNetworkControllerProvider),
    bypassIpv6: ref.watch(ipv6LeavesTheTunnelProvider),
    appEngineReady:
        listsPrograms &&
        (ref.watch(splitDriverControllerProvider).value?.ready ?? false),
    keepsRuleLists: ref.watch(serviceKeepsRuleListsProvider).value ?? true,
    matchesCategories: ref.watch(serviceMatchesCategoriesProvider),
  );
}

/// Whether the resolver of this session has a second place to ask, and was
/// asked to use it.
@Riverpod(keepAlive: true)
bool namesAskedOnTheNetwork(Ref ref) {
  final protocol = ref.watch(activeProtocolProvider);
  if (protocol == null) return false;
  final policy = ref.watch(effectiveTrafficPolicyProvider);
  if (!policy.resolveBypassLocally || policy.tunnelOnlyDns) return false;
  return namesLeaveTheTunnel(
    policy,
    protocol: protocol,
    routesNames: ref.watch(nameRoutingProvider),
    keepsRuleLists: ref.watch(serviceKeepsRuleListsProvider).value ?? true,
    matchesCategories: ref.watch(serviceMatchesCategoriesProvider),
  );
}

/// Whether a rule naming the resolver to ask acts on this session.
@Riverpod(keepAlive: true)
bool namesAskedByRule(Ref ref) {
  final networkIdle = ref.watch(networkResolverIdleProvider);
  return ref
      .watch(activeTrafficPolicyProvider)
      .activeResolverRules
      .any((rule) => !rule.asksNetwork || !networkIdle);
}

/// Whether a rule naming the network's own resolver would not act here: the
/// XRay core is never told that resolver, and an older service drops the rule.
@Riverpod(keepAlive: true)
bool networkResolverIdle(Ref ref) =>
    (ref.watch(activeProtocolProvider)?.runsOnXray ?? false) ||
    !ref.watch(serviceAsksNetworkResolverProvider);

/// What the chosen transport does to this connection, and where the queries it
/// carries actually go.
@Riverpod(keepAlive: true)
DnsTransportEffect dnsTransportEffectState(Ref ref) {
  final server = ref.watch(activeServerProvider);
  final policy = ref.watch(activeTrafficPolicyProvider);
  if (server == null) return DnsTransportEffect.off;

  return dnsTransportEffect(
    policy,
    primaryResolver: primaryResolverOf(server, policy),
    protocol: server.defaultContainer?.container?.protocol,
    onDesktop: ref.watch(onDesktopHostProvider),
    viaProxy: ref.watch(activeProxyProfileProvider).enabled,
  );
}

/// The resolver a session config names, with the transport as it reached the
/// engine rather than as chosen.
typedef SessionResolver = ({
  String? address,
  DnsTransport? transport,
  bool systemDns,
  bool tunnelOnly,
  String? serverId,
});

/// What the platform says the session's engine runs, for a session whose
/// config this window cannot read. It does not say [SessionResolver.tunnelOnly],
/// so the session is credited with none.
SessionResolver? reportedResolverOf(RunningSession? session) =>
    switch (session) {
      RunningSession(resolver: final resolver?, :final serverId) => (
        address: resolver.address,
        transport: resolver.transport,
        systemDns: resolver.systemDns,
        tunnelOnly: false,
        serverId: serverId,
      ),
      _ => null,
    };

SessionResolver sessionResolverOf(Map<String, Object?> config) => (
  address: readString(config, ConfigKeys.dns1),
  transport: enumNamed(
    DnsTransport.values,
    readString(config, ConfigKeys.dnsTransport),
  ),
  systemDns: config[ConfigKeys.systemDns] == true,
  tunnelOnly: config[SplitTunnelKeys.tunnelOnlyDns] == true,
  serverId: readString(config, ConfigKeys.sessionServerId),
);

/// [dnsTransportEffectState] for the live session: what its config names, the
/// policy for the rest. Null where no session config can be read.
@Riverpod(keepAlive: true)
DnsTransportEffect? sessionDnsTransportEffect(Ref ref) {
  if (ref.watch(liveSessionConfigProvider) case LiveSessionRead(
    :final config,
  )) {
    final session = sessionResolverOf(config);
    return dnsTransportEffect(
      ref
          .watch(activeTrafficPolicyProvider)
          .copyWith(
            dnsTransport: session.transport ?? DnsTransport.plain,
            systemDns: session.systemDns,
            tunnelOnlyDns: session.tunnelOnly,
          ),
      primaryResolver: session.address ?? '',
      protocol: VpnProtocol.fromWireName(
        readString(config, ConfigKeys.protocol) ?? '',
      ),
      onDesktop: ref.watch(onDesktopHostProvider),
      viaProxy: readObject(config, ConfigKeys.proxy).isNotEmpty,
    );
  }
  return null;
}

/// The port the app's own fetches fall back to: in proxy mode they go
/// directly, as everything that does not ask for the port does.
@Riverpod(keepAlive: true)
HttpsProxy? ownFetchProxy(Ref ref) {
  if (ref.watch(connectionStateControllerProvider) !=
      ConnectionStatus.connected) {
    return null;
  }
  final live = ref.watch(liveProxyProfileProvider);
  if (live == null) return null;
  return (port: live.port, user: live.user, password: live.password);
}

/// The listener as the live session's config has it, port as bound. Null with
/// no port up or no vouched credentials.
@Riverpod(keepAlive: true)
ProxyProfile? liveProxyProfile(Ref ref) {
  final bound = ref.watch(proxySessionControllerProvider).port;
  if (bound == null) return null;
  if (ref.watch(liveSessionConfigProvider) case LiveSessionRead(
    :final config,
  )) {
    final block = readObject(config, ConfigKeys.proxy);
    if (block.isEmpty) return null;
    return decodeProxyProfile(block).copyWith(port: bound);
  }
  return null;
}

/// The config the live tunnel was raised with, kept whole because a screen
/// shows what went to the engine.
@Riverpod(keepAlive: true)
class RunningTunnelConfig extends _$RunningTunnelConfig {
  @override
  Map<String, Object?>? build() => null;

  void started(Map<String, Object?> config) => state = config;

  void stopped() => state = null;
}

/// Whether the settings have moved away from what the live tunnel carries.
/// The platform's word comes first: the tunnel may have been raised by the
/// console, by the service after its restart, or before this window opened.
@Riverpod(keepAlive: true)
bool tunnelConfigDrift(Ref ref) {
  final running =
      ref.watch(runningConfigDigestControllerProvider) ??
      ref.watch(runningTunnelConfigProvider)?[ConfigKeys.sessionConfigDigest];
  if (running == null) return false;
  return switch (ref.watch(activeTunnelConfigProvider)) {
    Success(:final value) => value[ConfigKeys.sessionConfigDigest] != running,
    _ => false,
  };
}

/// Null for a session that stays where it entered. A function rather than a
/// provider: nobody asks for it, it is pushed at a live tunnel.
PortHoppingPlan? _hopPlanOf(ServersState? servers) {
  final container = servers?.activeServer?.defaultContainer;
  return container == null ? null : portHoppingPlan(container);
}

/// Null for a session that covers nothing, read off the hop plan's container.
_CoverPlan? _coverPlanOf(ServersState? servers, TrafficPolicy policy) {
  final server = servers?.activeServer;
  final container = server?.defaultContainer;
  if (server == null || container == null || !container.cover.isEnabled) {
    return null;
  }
  final targets = coverTargets(
    container,
    resolvers: resolversOf(server, policy),
  );
  return targets.isEmpty
      ? null
      : _CoverPlan(cover: container.cover, targets: targets);
}

@immutable
final class _CoverPlan {
  const _CoverPlan({required this.cover, required this.targets});

  final TrafficCover cover;
  final List<String> targets;

  @override
  bool operator ==(Object other) =>
      other is _CoverPlan &&
      other.cover == cover &&
      listEquals([...other.targets]..sort(), [...targets]..sort());

  @override
  int get hashCode => Object.hash(cover, Object.hashAllUnordered(targets));
}

/// A seam: the knock puts bytes on the network before a tunnel exists, which a
/// test must not do.
typedef KnockRunner = Future<List<KnockOutcome>> Function(ServerKnock knock);

@Riverpod(keepAlive: true)
KnockRunner knockRunner(Ref ref) => performKnock;

typedef EndpointChooser = Future<Map<String, Object?>> Function(
  Map<String, Object?> config,
);

@Riverpod(keepAlive: true)
EndpointChooser endpointChooser(Ref ref) =>
    (config) => withAnsweringEndpoint(
      config,
      lookup: (host) => lookupServer(
        ref.read(tunnelChannelProvider),
        host,
        readStringList(config, ConfigKeys.serverResolvers),
        onDesktop: ref.read(onDesktopHostProvider),
      ),
      probe: (target) => probeHandshake(
        host: target.host,
        port: target.port,
        clientPrivateKey: target.clientPrivateKey,
        serverPublicKey: target.serverPublicKey,
        presharedKey: target.presharedKey,
        obfuscation: target.obfuscation,
        timeout: endpointBudget,
      ),
      xrayProbe: (documents) =>
          ref.read(xrayProbeRunnerProvider)(documents, timeout: endpointBudget),
    );

@Riverpod(keepAlive: true)
class ConnectionStateController extends _$ConnectionStateController {
  StreamSubscription<TunnelStatus>? _subscription;

  /// The service reports the error and the disconnect that follows it in either
  /// order, so a failure outlives one `disconnected` and is cleared by anything else.
  bool _failed = false;

  bool _stopUnconfirmed = false;

  /// The next echo of a stop is of this window's own, so the settings the chain
  /// holds outlive it.
  bool _stopIsInterim = false;

  Completer<void>? _awaitingDisconnect;

  /// Until the platform first answers, [state] is a guess rather than its word.
  Completer<void> _known = Completer<void>();

  /// The newest intent and a count of its changes: a stop from any source must
  /// overtake a raise still seconds away from the platform call.
  int _intent = 0;
  bool _wantedUp = false;

  /// What the running session was last told, seeded from its config.
  PortHoppingPlan? _hopPlan;

  DualPathMode? _dualPath;

  _CoverPlan? _cover;

  /// A move onto the active server already under way, joined by a second ask
  /// for the same server. It rolls back only if every asker wants that.
  Future<void>? _following;
  String? _followingTo;
  bool _followingRollsBack = true;

  /// The server the platform took during [_following], ahead of the status
  /// that names it.
  String? _took;

  /// The way in [_chooseMoved] followed last.
  (String, String)? _movedTo;

  /// Configs reach the session one after another. Null while none is asked.
  Future<void>? _turn;

  @override
  ConnectionStatus build() {
    final channel = ref.watch(tunnelChannelProvider);
    _known = Completer<void>();
    _subscription = channel.status.listen(_onStatus, onError: _onError);
    ref
      ..onDispose(() => _subscription?.cancel())
      ..onDispose(_markKnown);
    // A session gone, from here or the platform, takes its switch watch along.
    listenSelf((_, next) {
      if (next != ConnectionStatus.connected) {
        ref.read(serverSwitchWatchProvider.notifier).forget();
      }
    });
    ref.listen(
      activeServerProvider,
      (previous, next) =>
          unawaited(_onActiveServerChanged(previous?.id, next?.id)),
    );
    // Reaches a live tunnel without a reconnect, which would reset the cadence.
    ref.listen(serversControllerProvider, (previous, next) {
      if (previous?.value == null) {
        _chooseMoved(ref.read(runningSessionControllerProvider));
      }
      if (!carries(next.value?.activeServer?.id)) return;
      unawaited(_sendHopPlan(_hopPlanOf(next.value)));
      unawaited(
        _sendCover(
          _coverPlanOf(next.value, ref.read(effectiveTrafficPolicyProvider)),
        ),
      );
    });
    // Only when the second link is used reaches a live session, its room is settled at raise.
    ref.listen(
      dualPathControllerProvider,
      (previous, next) => unawaited(_sendDualPath(next)),
    );
    unawaited(_askFirstStatus(channel));
    return ConnectionStatus.disconnected;
  }

  Future<void> _askFirstStatus(TunnelChannel channel) async {
    try {
      await channel.requestStatus();
    } on AppFailure catch (failure) {
      _logger.failure('Status request failed', failure);
      if (!ref.mounted || !_answersOnceReady(failure)) _markKnown();
    } catch (error, stackTrace) {
      _logger.error('Unexpected status request error', error, stackTrace);
      _markKnown();
    }
  }

  /// Whether the service is not there to ask. It tells its state itself once
  /// it is.
  bool _answersOnceReady(AppFailure failure) => switch (failure) {
    TunnelFailure(
      reason: TunnelFailureReason.serviceUnavailable ||
          TunnelFailureReason.serviceOutdated ||
          TunnelFailureReason.applicationOutdated,
    ) =>
      ref.read(serviceClientProvider).status != ServiceStatus.ready,
    _ => false,
  };

  /// Completes once the platform has said what the tunnel is, or failed to. A
  /// desktop service not there yet is waited for.
  Future<void> whenKnown() => _known.future;

  void _markKnown() {
    if (!_known.isCompleted) _known.complete();
  }

  Future<void> toggle() {
    switch (state) {
      case ConnectionStatus.disconnected:
      case ConnectionStatus.failed:
        return connect();
      case ConnectionStatus.connecting:
      case ConnectionStatus.connected:
        return disconnect();
      case ConnectionStatus.disconnecting:
        return Future<void>.value();
    }
  }

  bool get _isUpOrComing =>
      state == ConnectionStatus.connecting ||
      state == ConnectionStatus.connected;

  /// Asking again for what is already wanted keeps the token, so a nested call
  /// does not overtake its caller.
  int _want({required bool up}) {
    if (_wantedUp != up) {
      _wantedUp = up;
      _intent++;
    }
    return _intent;
  }

  /// Overtakes every raise under way, one of the same direction included.
  int _wantAnew() {
    _wantedUp = true;
    return ++_intent;
  }

  /// Anything holding an older token has been overtaken and stops, and so does
  /// a token outliving its controller.
  bool _holds(int intent) => ref.mounted && _intent == intent;

  /// The plain connection with no fallback. [ConnectionFallbackController]
  /// decides what to raise and drives this.
  Future<void> connect() async {
    if (_isUpOrComing) return;
    if (ref.read(obfuscationTuningActiveProvider)) return;
    _clearFailure();
    final intent = _want(up: true);
    await ref.read(serversControllerProvider.future);
    if (_isUpOrComing || !_holds(intent)) return;
    await _raise(null, intent);
  }

  /// For a chain about to walk the ways in: the active server is made ready
  /// first and left down. False when that failed or was called off.
  Future<bool> prepare() async {
    final serverId = ref.read(activeServerProvider)?.id;
    if (_isUpOrComing || !_needsPreparing(serverId)) return true;
    _clearFailure();
    final ready = await _prepare(serverId, _want(up: true));
    if (ready) state = ConnectionStatus.disconnected;
    return ready;
  }

  bool _needsPreparing(String? serverId) =>
      serverId != null &&
      ref.read(premiumControllerProvider.notifier).needsIssue(serverId);

  /// Gets the config of a server issued only on connect, such as a Premium
  /// country, and shows the wait as connecting. A gateway out of reach with no
  /// network is asked again once there is one.
  Future<bool> _prepare(String? serverId, int intent) async {
    if (serverId == null) return true;
    final premium = ref.read(premiumControllerProvider.notifier);
    state = ConnectionStatus.connecting;
    _preparing = true;
    try {
      for (;;) {
        final prepared = await premium.prepare(serverId);
        if (!_holds(intent)) return false;
        switch (prepared) {
          case Success():
            return true;
          case Failure(
                failure: PremiumFailure(reason: PremiumFailureReason.unreached),
              )
              when _offline && _waitsForNetwork:
            if (!await _networkBack(intent)) return false;
          case Failure(:final failure):
            _fail(failure);
            return false;
        }
      }
    } finally {
      _preparing = false;
    }
  }

  bool get _offline =>
      ref.read(networkReachabilityControllerProvider).isOffline;

  bool get _waitsForNetwork =>
      ref.read(waitForNetworkSupportedProvider) &&
      ref.read(waitForNetworkControllerProvider);

  /// Ended by a stop as well as by the network.
  Completer<void>? _networkWait;

  /// False once overtaken.
  Future<bool> _networkBack(int intent) async {
    final stage = ref.read(connectingStageControllerProvider.notifier)
      ..report(ConnectingStage.waitingForNetwork);
    final back = _networkWait = Completer<void>();
    void end() {
      if (!back.isCompleted) back.complete();
    }

    final watching = ref.listen(networkReachabilityControllerProvider, (
      _,
      next,
    ) {
      if (!next.isOffline) end();
    });
    final asking = Timer.periodic(networkPoll, (_) {
      if (ref.mounted) {
        unawaited(askStatus());
      } else {
        end();
      }
    });
    try {
      if (_offline) await back.future;
      return _holds(intent);
    } finally {
      watching.close();
      asking.cancel();
      _networkWait = null;
      if (ref.mounted) stage.report(ConnectingStage.initial);
    }
  }

  /// The config drops the chosen programs while the driver is unasked, so a
  /// start right after the window opens waits for the answer.
  bool _driverUnasked() {
    final policy = ref.read(effectiveTrafficPolicyProvider);
    final driver = ref.read(splitDriverControllerProvider);
    return ref.read(onDesktopHostProvider) &&
        policy.appsEnabled &&
        policy.appsFor(onDesktop: true).isNotEmpty &&
        !driver.hasValue &&
        !driver.hasError;
  }

  /// A server whose provider set is on waits for the sets to be read: raised
  /// before that, it would go without the owner's blocks. A reading that
  /// failed is tried again once per start rather than kept for the process.
  bool _ruleSetsUnread(String? serverId) {
    if (serverId == null) return false;
    if (ref.read(providerRulesControllerProvider) case AsyncData(
      value: ProviderRules(unreadable: null),
    )) {
      return false;
    }
    final snapshot = ref.read(serversControllerProvider).value?.snapshot;
    if (snapshot == null) return false;
    final groupId = snapshot.catalog.groupOf(serverId)?.id;
    return ruleSetOwnersOf(
      serverId,
      groupId: groupId,
    ).any(snapshot.ownersWithSetOn.contains);
  }

  Future<bool> _ruleSetsRead(int intent) async {
    state = ConnectionStatus.connecting;
    if (ref.read(providerRulesControllerProvider).value?.unreadable != null) {
      ref.invalidate(providerRulesControllerProvider);
    }
    try {
      await ref.read(providerRulesControllerProvider.future);
    } on Object catch (error) {
      _logger.warning('The provider rule sets could not be read', error);
    }
    return _holds(intent);
  }

  /// Raised before they are read, a session would go under the standard
  /// settings. A reading that failed is tried again once per start.
  bool get _settingsUnread =>
      !ref.read(sessionSettingsReadProvider) ||
      _policyUnread(ref.read(trafficPolicyControllerProvider)) ||
      ref.read(sessionProfilesProvider) is Failure;

  Future<bool> _settingsRead(int intent) async {
    state = ConnectionStatus.connecting;
    if (_policyUnread(ref.read(trafficPolicyControllerProvider))) {
      ref.invalidate(trafficPolicyControllerProvider);
    }
    final profiles = ref.read(settingsProfilesControllerProvider);
    if (profiles.hasError ||
        identical(profiles.value, unreadSettingsProfiles)) {
      ref.invalidate(settingsProfilesControllerProvider);
    }
    try {
      await ref.read(trafficPolicyControllerProvider.future);
      if (ref.mounted && ref.read(profilesEnabledControllerProvider)) {
        await ref.read(settingsProfilesControllerProvider.future);
      }
      if (ref.mounted) await ref.read(proxyProfileControllerProvider.future);
      if (ref.mounted) await ref.read(networkRulesControllerProvider.future);
      if (ref.mounted) await _resolverSetsRead();
    } on Object catch (error) {
      _logger.warning('The settings could not be read', error);
    }
    return _holds(intent);
  }

  /// The listener keeps the future answered when a table or a profile changes
  /// during the reading.
  Future<void> _resolverSetsRead() async {
    final reading = ref.container.listen(resolverSetsProvider, (_, _) {});
    try {
      await ref.read(resolverSetsProvider.future);
    } finally {
      reading.close();
    }
  }

  Future<bool> _driverAsked(int intent) async {
    state = ConnectionStatus.connecting;
    try {
      await ref.read(splitDriverControllerProvider.future);
    } on Object catch (error) {
      _logger.warning('The split driver could not be asked', error);
    }
    return _holds(intent);
  }

  /// Nothing is up yet while a config is got: calling it off is only saying so.
  bool _preparing = false;

  /// While the chain's own stop is under way, whose echo is nobody's stop.
  bool _abandoning = false;

  /// Raises the tunnel on one particular way in, taking down whatever is up.
  /// [passed] is what [encodePassedWays] says of the ways tried before it.
  /// The platform may leave it for [spare] once, with no window to do it.
  Future<void> raise(
    ConnectionVariant variant, {
    ConnectionVariant? spare,
    SessionTerms? terms,
    Future<Map<String, Object?>?>? passed,
  }) =>
      _downThenUp(variant: variant, spare: spare, terms: terms, passed: passed);

  /// Takes the tunnel down after a chain ran out, leaving a reasonless failure.
  /// The stop also says whether strict mode lifts, even over a failed tunnel.
  Future<void> abandon() async {
    _abandoning = true;
    try {
      await _abandon();
    } finally {
      _abandoning = false;
    }
  }

  Future<void> _abandon() async {
    await _downThenUp(raiseAgain: false);
    final lifts = ref
        .read(activeTrafficPolicyProvider)
        .exhaustionLiftsKillSwitch;
    _forgetAnchor();
    if (lifts) {
      try {
        await ref.read(tunnelChannelProvider).stop(openNetwork: true);
      } on AppFailure catch (failure) {
        _logger.failure('The network was not opened', failure);
      }
    }
    _fail(const TunnelFailure(TunnelFailureReason.startFailed));
  }

  /// Down until a moment the outliving side raises it again. The moment, not
  /// the length, travels, so a client started mid-pause shows the same count.
  Future<Result<void>> pause(Duration duration, {bool? openNetwork}) async {
    final policy = ref.read(activeTrafficPolicyProvider);
    try {
      await ref
          .read(tunnelChannelProvider)
          .pause(
            DateTime.now().add(duration),
            openNetwork: openNetwork ?? policy.pauseLeavesNetworkOpen,
          );
      return const Success<void>(null);
    } on AppFailure catch (failure) {
      _logger.failure('The tunnel was not paused', failure);
      return Failure<void>(failure);
    }
  }

  /// Back now on the session the pause took down, its kill switch first, as
  /// the outliving side does when the moment comes.
  Future<Result<void>> resumeNow() async {
    try {
      await ref.read(tunnelChannelProvider).resumeNow();
      return const Success<void>(null);
    } on AppFailure catch (failure) {
      _logger.failure('The tunnel did not come back from the pause', failure);
      return Failure<void>(failure);
    }
  }

  /// Silent while nothing is up, and never twice: restating a band restarts its
  /// cadence.
  Future<void> _sendHopPlan(PortHoppingPlan? plan) async {
    if (plan == _hopPlan) return;
    _hopPlan = plan;
    if (state == ConnectionStatus.disconnected ||
        state == ConnectionStatus.failed) {
      return;
    }
    try {
      await ref.read(tunnelChannelProvider).setPortHopping(plan);
    } on AppFailure catch (failure) {
      _logger.failure('The session kept its old cadence', failure);
    }
  }

  /// On the terms of [_sendHopPlan]. Restating a profile costs seconds of
  /// finding a target again.
  Future<void> _sendCover(_CoverPlan? plan) async {
    if (plan == _cover) return;
    _cover = plan;
    if (state == ConnectionStatus.disconnected ||
        state == ConnectionStatus.failed) {
      return;
    }
    try {
      await ref
          .read(tunnelChannelProvider)
          .setTrafficCover(plan?.cover, plan?.targets ?? const []);
    } on AppFailure catch (failure) {
      _logger.failure('The session kept its old cover', failure);
    }
  }

  /// The config a session is raised or moved with carries the active server's
  /// hopping and cover.
  void _noteExtrasSent(ServersState? servers) {
    _hopPlan = _hopPlanOf(servers);
    _cover = _coverPlanOf(servers, ref.read(effectiveTrafficPolicyProvider));
  }

  /// On the terms of [_sendHopPlan].
  Future<void> _sendDualPath(DualPathMode mode) async {
    if (mode == _dualPath) return;
    _dualPath = mode;
    if (state == ConnectionStatus.disconnected ||
        state == ConnectionStatus.failed) {
      return;
    }
    try {
      await ref.read(tunnelChannelProvider).setDualPath(mode);
    } on AppFailure catch (failure) {
      _logger.failure('The session kept its old channels', failure);
    }
  }

  Future<void> retrySecondChannel() => ref
      .read(tunnelChannelProvider)
      .retrySecondChannel()
      .onError<AppFailure>(
        (failure, _) =>
            _logger.failure('The second channel was not asked again', failure),
      );

  /// Asks the platform to repeat its status, which is how the state of the
  /// network is read while nothing is up.
  Future<void> askStatus() => ref
      .read(tunnelChannelProvider)
      .requestStatus()
      .onError<AppFailure>(
        (failure, _) => _logger.failure('Status request failed', failure),
      );

  Future<void> _raise(
    ConnectionVariant? variant,
    int intent, {
    ConnectionVariant? spare,
    SessionTerms? terms,
    Future<Map<String, Object?>?>? passed,
  }) async {
    _clearFailure();
    // Awaited only when needed: a second tap in the same frame must find the first connecting.
    if (_settingsUnread && !await _settingsRead(intent)) return;
    final serverId = variant?.serverId ?? ref.read(activeServerProvider)?.id;
    ref
        .read(sessionTermsControllerProvider.notifier)
        .hold(
          (terms ?? SessionTerms(answers: freshSelectorAnswers(ref))).onto(
            serverId,
            endpointPort: variant == null
                ? _drawnPort(ref.read(activeServerProvider))
                : variant.endpointPort,
          ),
        );
    _noteExtrasSent(ref.read(serversControllerProvider).value);
    _dualPath = ref.read(dualPathControllerProvider);

    if (_needsPreparing(serverId) && !await _prepare(serverId, intent)) return;
    if (_driverUnasked() && !await _driverAsked(intent)) return;
    if (_ruleSetsUnread(serverId) && !await _ruleSetsRead(intent)) return;
    switch (_configFor(variant)) {
      case null:
        _fail(const ConfigFailure(ConfigFailureReason.missing));
        return;
      case Failure(:final failure):
        _fail(failure);
        return;
      case Success(value: final built):
        final value = variant == null
            ? built
            : <String, Object?>{
                ...built,
                ConfigKeys.sessionVariant: variant.encode(),
              };
        state = ConnectionStatus.connecting;
        if (await _localNetworkWithheld(serverId)) {
          if (_holds(intent)) {
            _fail(const TunnelFailure(TunnelFailureReason.localNetworkDenied));
          }
          return;
        }
        if (!_holds(intent)) return;
        ref.read(runningTunnelConfigProvider.notifier).started(value);
        await _knock(variant);
        if (!_holds(intent)) return;
        final raised = _filtersHoldTheMachine()
            ? value
            : await ref.read(endpointChooserProvider)(value);
        if (!_holds(intent)) return;
        try {
          await ref
              .read(providerGeoTablesControllerProvider.notifier)
              .handOver(raised);
          final spareWay = spare == null ? null : await _spareWay(spare);
          final passedWays = passed == null ? null : await passed;
          if (!_holds(intent)) return;
          await ref.read(tunnelChannelProvider).start({
            ...ref.read(onDesktopHostProvider)
                ? ({...raised}..remove(ConfigKeys.sessionVariant))
                : {...raised, ConfigKeys.spareVariant: ?spareWay},
            ConfigKeys.passedWays: ?passedWays,
          });
        } on AppFailure catch (failure) {
          if (!_holds(intent)) return;
          if (failure case TunnelFailure(
            reason: TunnelFailureReason.alreadyRunning,
          )) {
            await _followRunningSession();
          } else {
            _fail(failure);
          }
        }
    }
  }

  static int? _drawnPort(Server? server) => switch (server?.defaultContainer) {
    final container? => portRangeEntrances(container).firstOrNull,
    null => null,
  };

  /// Null where the spare cannot be raised from here: the session goes without.
  Future<Map<String, Object?>?> _spareWay(ConnectionVariant spare) async {
    if (ref.read(onDesktopHostProvider)) return null;
    final config = switch (_configFor(spare)) {
      Success(:final value) => <String, Object?>{
        ...value,
        ConfigKeys.sessionVariant: spare.encode(),
      },
      _ => null,
    };
    if (config == null) return null;
    if (jsonEncode(config).length > _spareBudgetChars) {
      _logger.info('The spare way in is too long to travel with the session');
      return null;
    }
    try {
      await ref
          .read(providerGeoTablesControllerProvider.notifier)
          .handOver(config);
    } on AppFailure catch (failure) {
      _logger.failure('The spare way in has no tables to run on', failure);
      return null;
    }
    final container = ref
        .read(serverByIdProvider(spare.serverId))
        ?.tunnelContainerNamed(spare.containerName);
    final entry = spare.viaSpareEntry
        ? container?.spareEntry
        : container?.clientEntry;
    return {'config': config, 'through': ?entry?.serverId};
  }

  /// Android 17 refuses the engine's socket to a server in the LAN with a bare
  /// EPERM, which would read as a server that never answered.
  Future<bool> _localNetworkWithheld(String? serverId) async {
    final host = serverId == null
        ? null
        : ref.read(serverByIdProvider(serverId))?.hostName;
    if (host == null || !isLanHost(host)) return false;
    try {
      return !await ref.read(systemChannelProvider).localNetworkGranted();
    } on AppFailure catch (failure) {
      _logger.failure('The local network permission was not read', failure);
      return false;
    }
  }

  /// A session raised before this window, or by the service itself, is the
  /// tunnel wanted, not a failure. It was not raised with this config.
  Future<void> _followRunningSession() async {
    _logger.info('A tunnel is already up; following it');
    ref.read(runningTunnelConfigProvider.notifier).stopped();
    ref
        .read(sessionTermsControllerProvider.notifier)
        .hold(const SessionTerms());
    try {
      await ref.read(tunnelChannelProvider).requestStatus();
    } on AppFailure catch (failure) {
      _fail(failure);
    }
  }

  /// Awaited, since a knock must arrive first. The tunnel is tried whatever it
  /// comes to.
  Future<void> _knock(ConnectionVariant? variant) async {
    final server = variant == null
        ? ref.read(activeServerProvider)
        : ref.read(serverByIdProvider(variant.serverId));
    final knock = server?.knock;
    if (knock == null || !knock.acts) return;
    await ref.read(knockRunnerProvider)(knock);
  }

  /// No probe of this process gets past such filters, and waiting out its
  /// budget would only delay the start.
  bool _filtersHoldTheMachine() =>
      switch (ref.read(killSwitchStateControllerProvider)) {
        KillSwitchState.off ||
        KillSwitchState.tunnel ||
        KillSwitchState.failed ||
        KillSwitchState.switchedOff => false,
        KillSwitchState.blocking ||
        KillSwitchState.waiting ||
        KillSwitchState.orphaned ||
        KillSwitchState.kept => true,
      };

  /// A null variant is «whatever the active server chose», which is every
  /// connection the chain is not driving.
  Result<Map<String, Object?>>? _configFor(ConnectionVariant? variant) =>
      variant == null
      ? ref.read(activeTunnelConfigProvider)
      // A single read keeps nothing alive, which the lint on `ref` cannot tell.
      : ref.container.read(
          variantTunnelConfigProvider(
            variant,
            anchorServerId: ref
                .read(sessionTermsControllerProvider)
                .anchorOf(variant.serverId),
          ),
        );

  Future<void> reconnect() async {
    if (state == ConnectionStatus.disconnected ||
        state == ConnectionStatus.failed) {
      return connect();
    }
    if (_keptOverRefusal()) return;
    await _downThenUp();
  }

  /// A refusal of this device's own settings meets the next session too, so
  /// the running one is kept rather than traded for it, and the refusal is
  /// said without failing the tunnel.
  bool _keptOverRefusal() {
    if (state == ConnectionStatus.disconnected ||
        state == ConnectionStatus.failed) {
      return false;
    }
    if (_configFor(null) case Failure(:final failure)
        when refusesProxySettings(failure)) {
      _logger.failure('The running session was kept over a refusal', failure);
      ref.read(tunnelFailureControllerProvider.notifier)
        ..clear()
        ..report(failure);
      return true;
    }
    return false;
  }

  /// The service ignores a second `CONNECT` while up, so this waits for the
  /// tunnel to come down. A removed server is not replaced by its successor.
  Future<void> _onActiveServerChanged(String? previous, String? next) async {
    if (previous == null || previous == next) return;
    if (_following == null && carries(next)) return;
    if (state == ConnectionStatus.disconnected ||
        state == ConnectionStatus.failed) {
      return;
    }
    final servers = ref.read(serversControllerProvider).value?.servers;
    final removed =
        servers != null &&
        previous != localSessionId &&
        !servers.any((server) => server.id == previous);

    if (next == null || removed) return _downThenUp(raiseAgain: false);
    await followActiveServer(previous: previous);
  }

  /// Carries the session onto the protocol just chosen for the server it is
  /// on: in place where the engine takes it, else down and up.
  Future<void> followActiveContainer() async {
    if (!_isUpOrComing) return;
    final server = ref.read(activeServerProvider);
    if (server == null || !carries(server.id)) return;
    final carried = ref.read(sessionWayProvider).container;
    if (carried == server.defaultContainerName) return;
    ref.read(serverSwitchWatchProvider.notifier).forget();
    if (state == ConnectionStatus.connected && await _switchLive()) return;
    if (_keptOverRefusal()) {
      if (carried != null) {
        final back = await ref
            .read(serversControllerProvider.notifier)
            .setDefaultContainer(server.id, carried);
        if (back case Failure(:final failure)) {
          _logger.failure('The choice did not follow the session', failure);
        }
      }
      return;
    }
    await _downThenUp();
  }

  /// In place where the engine allows, else down and up. [rollBack] returns to
  /// [previous] when the new server answers nothing. A later choice is followed
  /// after the config already sent is answered.
  Future<void> followActiveServer({
    String? previous,
    bool rollBack = true,
  }) async {
    final target = ref.read(activeServerProvider)?.id;
    if (target == null || !_isUpOrComing) return;
    final joined = _following;
    if (joined == null && carries(target)) return;
    if (joined != null && _followingTo == target) {
      _followingRollsBack &= rollBack;
      return joined;
    }
    _followingTo = target;
    _followingRollsBack = rollBack;
    ref.read(sessionMovingControllerProvider.notifier).report(moving: true);
    final follow = _follow(target, previous);
    _following = follow;
    try {
      await follow;
    } finally {
      if (identical(_following, follow)) {
        _following = null;
        _followingTo = null;
        _took = null;
        if (ref.mounted) {
          ref
              .read(sessionMovingControllerProvider.notifier)
              .report(moving: false);
        }
      }
    }
  }

  Future<void> _follow(String target, String? chosenOver) async {
    final watch = ref.read(serverSwitchWatchProvider.notifier);
    watch.forget();
    final returning = watch.takeReturn(target);
    // A pause leaves the intent as it was, hence the stop asked for.
    final asked = ref.read(stopAskedControllerProvider);
    bool overtaken() =>
        !ref.mounted ||
        ref.read(activeServerProvider)?.id != target ||
        !asked && ref.read(stopAskedControllerProvider);

    var previous = chosenOver;
    if (_following != null) {
      ref.read(serverSwitchProbeProvider.notifier).drop();
      await _turn;
      if (overtaken() || !_isUpOrComing) return;
      final carried = _took ?? ref.read(sessionWayProvider).serverId;
      if (carried == target) return;
      previous = carried;
    }
    if (previous != null && !returning && await _heldBack(target, previous)) {
      return;
    }
    final before = ref.read(tunnelStatisticsControllerProvider);
    if (state == ConnectionStatus.connected &&
        await _switchLive(onto: target)) {
      if (previous != null &&
          _followingRollsBack &&
          !returning &&
          !overtaken()) {
        watch.watch(from: previous, to: target, before: before);
      }
      return;
    }
    if (overtaken()) return;
    if (_keptOverRefusal()) {
      return _chooseCarried(ref.read(runningSessionControllerProvider));
    }
    await _downThenUp();
  }

  /// Whether the session stays on [previous] because [target] did not answer.
  /// A choice or a stop made during the probe overtakes it.
  Future<bool> _heldBack(String target, String previous) async {
    if (state != ConnectionStatus.connected || !carries(previous)) return false;
    final probe = ref.read(serverSwitchProbeProvider.notifier);
    final answered = await probe.answers(target);
    if (!ref.mounted ||
        ref.read(activeServerProvider)?.id != target ||
        state != ConnectionStatus.connected) {
      return true;
    }
    if (answered || !carries(previous)) return false;
    await probe.holdBack(silent: target, stayed: previous);
    return true;
  }

  Future<T> _inTurn<T>(Future<T> Function() work) async {
    final earlier = _turn;
    final done = Completer<void>();
    final turn = _turn = done.future;
    try {
      if (earlier != null) await earlier;
      return await work();
    } finally {
      if (identical(_turn, turn)) _turn = null;
      done.complete();
    }
  }

  /// Hands the live session an edit of its own config. Null where the session
  /// or the choice moved before its turn came. [taken] runs before the next
  /// config is sent.
  Future<LiveAnswer?> reconfigure(
    Map<String, Object?> config, {
    required ConnectionStatus over,
    void Function(LiveAnswer answer)? taken,
  }) => _inTurn(() async {
    if (!ref.mounted || state != over || !_isOnWayOf(config)) return null;
    final answer = await ref.read(tunnelChannelProvider).reconfigure(config);
    if (ref.mounted && answer.applied) taken?.call(answer);
    return answer;
  });

  bool _isOnWayOf(Map<String, Object?> config) {
    final server = ref.read(activeServerProvider);
    return server?.id == config[ConfigKeys.sessionServerId] &&
        server?.defaultContainer?.containerName ==
            config[ConfigKeys.sessionContainer] &&
        (state.isDown || ref.read(sessionOnActiveServerProvider));
  }

  /// Answers whether the move is settled here: the session took the server, or
  /// something asked since overtook it.
  Future<bool> _switchLive({String? onto}) => _inTurn(() async {
    if (!ref.mounted) return true;
    if (onto != null && ref.read(activeServerProvider)?.id != onto) return true;
    final terms = ref.read(sessionTermsControllerProvider.notifier);
    final left = ref.read(sessionTermsControllerProvider);
    final server = ref.read(activeServerProvider);
    if (server == null) return false;
    final moved = left.movedTo(server.id, endpointPort: _drawnPort(server));
    terms.hold(moved);
    final config = switch (_configFor(null)) {
      Success(:final value) => value,
      _ => null,
    };
    if (config == null) {
      terms.hold(left);
      return false;
    }
    final intent = _want(up: true);
    final servers = ref.read(serversControllerProvider).value;
    var taken = false;
    try {
      taken = (await ref.read(tunnelChannelProvider).reconfigure(config))
          .applied;
    } on AppFailure catch (failure) {
      _logger.failure('The session did not take the other server', failure);
    }
    if (!_holds(intent)) return true;
    if (!taken) {
      // Another move may have begun meanwhile.
      if (ref.read(sessionTermsControllerProvider) == moved) terms.hold(left);
      return false;
    }
    _logger.info('The session moved to the other server while up');
    if (_following != null) _took = server.id;
    ref.read(runningTunnelConfigProvider.notifier).started(config);
    _noteExtrasSent(servers);
    return true;
  });

  /// Waits only when something was up: a down tunnel never reports it again.
  /// The intent is claimed before the shutdown, so a disconnect asked for
  /// during it overtakes the raise.
  Future<void> _downThenUp({
    bool raiseAgain = true,
    ConnectionVariant? variant,
    ConnectionVariant? spare,
    SessionTerms? terms,
    Future<Map<String, Object?>?>? passed,
  }) async {
    final intent = raiseAgain ? _wantAnew() : _want(up: false);
    final timeout = ref.read(disconnectTimeoutProvider);
    ref.read(serverSwitchWatchProvider.notifier).forget();
    if (state != ConnectionStatus.disconnected &&
        state != ConnectionStatus.failed) {
      final completer = _awaitingDisconnect ??= Completer<void>();
      await _stop(switching: raiseAgain, interim: true);
      await completer.future.timeout(
        timeout,
        onTimeout: () =>
            _logger.warning('The tunnel did not report a shutdown'),
      );
      if (identical(_awaitingDisconnect, completer)) _awaitingDisconnect = null;
    }
    if (!raiseAgain || !_holds(intent)) return;
    await _raise(variant, intent, spare: spare, terms: terms, passed: passed);
  }

  /// Raises an unstored config, for the obfuscation autotune only: storing a
  /// candidate to raise it would be the very rotation being decided.
  Future<void> raiseForMeasurement(Map<String, Object?> config) async {
    await _downThenUp(raiseAgain: false);
    _want(up: true);
    _clearFailure();
    state = ConnectionStatus.connecting;
    ref.read(runningTunnelConfigProvider.notifier).started(config);
    try {
      await ref.read(tunnelChannelProvider).start(config);
    } on AppFailure catch (failure) {
      _fail(failure);
    }
  }

  /// Leaves the tunnel down, for an operation that reaches the server through
  /// it: recreating the far interface kills the channel its reply rides.
  Future<void> standDown() => _downThenUp(raiseAgain: false);

  /// [standDownForAny] for one server.
  Future<Result<bool>> standDownFor(String serverId) =>
      standDownForAny({serverId});

  /// [standDown] only for a session that rides one of [serverIds], answering
  /// whether one went down and is the caller's to raise again. A stop refused
  /// or not confirmed is a failure: the session may still ride the server.
  Future<Result<bool>> standDownForAny(Set<String> serverIds) async {
    if (state.isDown || !_ridesAny(serverIds)) {
      return const Result.success(false);
    }
    await standDown();
    if (state == ConnectionStatus.disconnected) {
      return const Result.success(true);
    }
    return Result.failure(
      ref.read(tunnelFailureControllerProvider) ??
          const TunnelFailure(TunnelFailureReason.serviceUnavailable),
    );
  }

  /// Settles for no tunnel: nothing raises it again, and the network the soft
  /// kill switch held opens. Unlike [disconnect] it is sent with nothing up.
  Future<Result<void>> giveUp() async {
    _want(up: false);
    _clearFailure();
    try {
      await ref.read(tunnelChannelProvider).stop();
      return const Success<void>(null);
    } on AppFailure catch (failure) {
      _logger.failure('The next try was not called off', failure);
      _fail(failure);
      return Failure<void>(failure);
    }
  }

  Future<void> disconnect({bool interim = false}) async {
    // Claimed first: a raise not yet `connecting` is still overtaken by this.
    _want(up: false);
    if (_networkWait case final wait? when !wait.isCompleted) wait.complete();
    if (_preparing) {
      state = ConnectionStatus.disconnected;
      return;
    }
    await _stop(interim: interim);
  }

  /// [switching]: the stop of a down-then-up, under which the network stays
  /// closed. [interim]: this app raises the session again after its errand.
  Future<void> _stop({bool switching = false, bool interim = false}) async {
    if (state == ConnectionStatus.disconnected ||
        state == ConnectionStatus.disconnecting) {
      // No status follows, so a chain waiting for the network ends here.
      if (!interim && state == ConnectionStatus.disconnected) _forgetAnchor();
      return;
    }
    _clearFailure();
    _stopIsInterim = interim;
    state = ConnectionStatus.disconnecting;
    try {
      await ref
          .read(tunnelChannelProvider)
          .stop(switching: switching, interim: interim);
    } on AppFailure catch (failure) {
      _stopUnconfirmed = state != ConnectionStatus.disconnected;
      _fail(failure);
    }
  }

  /// Whether the last stop was refused and the platform has told no state
  /// since: a failed tunnel may then still be up.
  bool stopIsUnconfirmed() => _stopUnconfirmed;

  /// Whether the live tunnel is a way into [serverId], as the platform names
  /// it or, where it names none, as this window raised it.
  bool carries(String? serverId) =>
      _carried(
        serverId,
        session: ref.read(runningSessionControllerProvider),
        running: ref.read(runningTunnelConfigProvider),
      ) ??
      false;

  /// [tunnelCarries] for a caller no widget keeps alive.
  bool isCarrying(String serverId) => !state.isDown && _ridesAny({serverId});

  /// [carries] for several, where a session nobody names is the active
  /// server's, as [tunnelCarries] takes it.
  bool _ridesAny(Set<String> serverIds) {
    final session = ref.read(runningSessionControllerProvider);
    final running = ref.read(runningTunnelConfigProvider);
    final active = ref.read(activeServerProvider)?.id;
    return serverIds.any(
      (id) => _carried(id, session: session, running: running) ?? id == active,
    );
  }

  /// The chosen server is the one the tunnel carries, whoever raised it. A
  /// person choosing another moves the session first, which [_following] and
  /// [_awaitingDisconnect] mark, so the choice is not pulled back meanwhile.
  void _followSession(TunnelStatus status) {
    if (_awaitingDisconnect != null || _following != null) return;
    if (status.status != ConnectionStatus.connecting &&
        status.status != ConnectionStatus.connected) {
      return;
    }
    _chooseCarried(status.session);
    _chooseMoved(status.session);
  }

  /// The container a network's rule named becomes the chosen one of its server,
  /// so edits reach the session. Once per move, so a later choice by hand
  /// stays.
  void _chooseMoved(RunningSession? session) {
    if (session == null || !session.movedByNetwork) {
      _movedTo = null;
      return;
    }
    final (serverId, container) = (session.serverId, session.container);
    if (serverId == null || container == null) return;
    final servers = ref.read(serversControllerProvider).value?.servers;
    if (servers == null || _movedTo == (serverId, container)) return;
    _movedTo = (serverId, container);
    final server = servers.withId(serverId);
    if (server == null ||
        server.entersBy(container) ||
        server.tunnelContainerNamed(container) == null) {
      return;
    }
    unawaited(
      ref
          .read(serversControllerProvider.notifier)
          .setDefaultContainer(serverId, container)
          .then((result) {
            if (result case Failure(:final failure)) {
              _logger.failure('The choice did not follow the session', failure);
            }
          }),
    );
  }

  /// A session this window did not raise keeps the terms it was raised on, so
  /// the next edit carries the same profile, port and picks.
  void _followTerms(TunnelStatus status) {
    final session = status.session;
    final terms = session?.terms;
    if (terms == null ||
        ref.read(runningTunnelConfigProvider) != null ||
        _awaitingDisconnect != null ||
        _following != null) {
      return;
    }
    if (status.status != ConnectionStatus.connecting &&
        status.status != ConnectionStatus.connected) {
      return;
    }
    final container = session?.container;
    final chosen = ref
        .read(serverByIdProvider(terms.serverId ?? ''))
        ?.defaultContainerName;
    // The port of another container is not the chosen one's.
    final elsewhere =
        container != null && chosen != null && container != chosen;
    ref
        .read(sessionTermsControllerProvider.notifier)
        .hold(
          elsewhere ? terms.onto(terms.serverId, endpointPort: null) : terms,
        );
  }

  /// The Android service moves to the spare way in, and back, by itself. A way
  /// into another container, or none named, leaves the port.
  void _followEntrance(TunnelStatus status) {
    if (_awaitingDisconnect != null || _following != null) return;
    if (status.status != ConnectionStatus.connecting &&
        status.status != ConnectionStatus.connected) {
      return;
    }
    final way = ConnectionVariant.decode(status.session?.variant);
    if (way == null ||
        ref.read(serverByIdProvider(way.serverId))?.defaultContainerName !=
            way.containerName) {
      return;
    }
    ref
        .read(sessionTermsControllerProvider.notifier)
        .hold(
          ref
              .read(sessionTermsControllerProvider)
              .movedTo(way.serverId, endpointPort: way.endpointPort),
        );
  }

  void _chooseCarried(RunningSession? session) {
    final Object? carried = switch (session) {
      final session? => session.serverId,
      null => ref.read(
        runningTunnelConfigProvider,
      )?[ConfigKeys.sessionServerId],
    };
    if (carried is! String) return;
    final servers = ref.read(serversControllerProvider).value;
    if (servers == null || servers.activeServer?.id == carried) return;
    if (!servers.servers.any((server) => server.id == carried)) return;
    unawaited(
      ref.read(serversControllerProvider.notifier).activate(carried).then((
        result,
      ) {
        if (result case Failure(:final failure)) {
          _logger.failure('The choice did not follow the session', failure);
        }
      }),
    );
  }

  void _forgetAnchor() => ref
      .read(sessionTermsControllerProvider.notifier)
      .hold(ref.read(sessionTermsControllerProvider).withoutAnchor);

  void _onStatus(TunnelStatus status) {
    _markKnown();
    _stopUnconfirmed = false;
    final interim = _stopIsInterim;
    if (status.status == ConnectionStatus.disconnected) {
      _stopIsInterim = false;
      _awaitingDisconnect?.complete();
      _awaitingDisconnect = null;
    }
    // Machine facts, reported even over a failure: the stop after running out lifts the mode.
    ref
        .read(killSwitchStateControllerProvider.notifier)
        .report(status.killSwitch);
    ref
        .read(killSwitchShortfallControllerProvider.notifier)
        .report(status.killSwitchShortfall);
    ref
        .read(killSwitchProgramsControllerProvider.notifier)
        .report(status.killSwitchPrograms);
    ref
        .read(invisibilityStateControllerProvider.notifier)
        .report(status.invisibility);
    ref.read(appBlockStateControllerProvider.notifier).report(status.appBlock);
    ref
        .read(appsLetThroughIntakeProvider.notifier)
        .report(status.appsLetThrough);
    ref
        .read(appBlockShortfallControllerProvider.notifier)
        .report(status.appBlockShortfall);
    ref
        .read(killSwitchLiftedControllerProvider.notifier)
        .report(lifted: status.killSwitchLifted);
    ref
        .read(killSwitchTrialEndControllerProvider.notifier)
        .report(status.killSwitchTrialLeft);
    ref
        .read(networkHeldControllerProvider.notifier)
        .report(held: status.networkHeld);
    ref
        .read(serviceAttemptControllerProvider.notifier)
        .report(status.retryLeft, wait: status.retryWait);
    ref
        .read(unsavedSettingsControllerProvider.notifier)
        .report(unsaved: status.unsaved);
    ref
        .read(foreignTunnelsControllerProvider.notifier)
        .report(status.foreignTunnels);
    ref
        .read(unreachableGatewaysControllerProvider.notifier)
        .report(status.unreachableGateways);
    ref
        .read(localNetworksBehindControllerProvider.notifier)
        .report(
          behind:
              status.localNetworksBehind &&
              status.status == ConnectionStatus.connected,
        );
    _followTerms(status);
    _followEntrance(status);
    ref
        .read(appsBehindControllerProvider.notifier)
        .report(
          behind:
              status.appsBehind && status.status == ConnectionStatus.connected,
        );
    // Not while going down: a switch of server would flash the old one.
    ref
        .read(runningSessionControllerProvider.notifier)
        .report(
          status.status == ConnectionStatus.disconnecting
              ? null
              : status.session,
        );
    ref
        .read(runningConfigDigestControllerProvider.notifier)
        .report(
          status.status == ConnectionStatus.disconnecting
              ? null
              : status.configDigest,
        );
    ref.read(sessionEntryControllerProvider.notifier).report(status.entry);
    final broughtDown =
        !_abandoning && status.status == ConnectionStatus.disconnected;
    // Ahead of the state, which its listeners read it on.
    ref
        .read(stopAskedControllerProvider.notifier)
        .report(
          asked: broughtDown && (status.stopAsked || status.pauseLeft != null),
        );
    // A pause returns to the same session, after a stop the next is a new one.
    if (broughtDown &&
        !interim &&
        status.stopAsked &&
        status.pauseLeft == null) {
      _forgetAnchor();
    }
    // The desktop service reconnects while it says so.
    ref
        .read(starvedSessionControllerProvider.notifier)
        .report(
          starved:
              status.starved &&
              (status.status == ConnectionStatus.connected ||
                  status.status == ConnectionStatus.connecting),
        );
    ref
        .read(sessionSettlingControllerProvider.notifier)
        .report(settling: status.settling);
    ref
        .read(networkReachabilityControllerProvider.notifier)
        .report(status.network);
    ref
        .read(serviceNetworkControllerProvider.notifier)
        .report(status.currentNetwork);
    // An accepted pause is what the tunnel is doing, whatever failed before it.
    if (_failed &&
        status.status == ConnectionStatus.disconnected &&
        status.pauseLeft == null) {
      return;
    }
    _failed = false;
    // Nothing is up while a server is readied, and the start is this window's.
    if (!_preparing || status.status != ConnectionStatus.disconnected) {
      state = status.status;
      ref.read(connectingStageControllerProvider.notifier).report(status.stage);
    }
    ref.read(dnsGuardControllerProvider.notifier).report(status.dnsGuard);
    ref
        .read(nameRoutingStateControllerProvider.notifier)
        .report(status.nameRouting);
    ref.read(resolverStateControllerProvider.notifier).report(status.resolver);
    ref.read(pausedUntilControllerProvider.notifier).report(status.pauseLeft);
    ref
        .read(systemAlwaysOnControllerProvider.notifier)
        .report(
          alwaysOn: status.systemAlwaysOn,
          lockdown: status.systemLockdown,
        );
    ref
        .read(trustedNetworkHoldControllerProvider.notifier)
        .report(down: status.downInTrustedNetwork);
    ref
        .read(portalHoldControllerProvider.notifier)
        .report(down: status.downForPortal);
    ref.read(proxySessionControllerProvider.notifier).report(status.proxy);
    ref
        .read(dpiEngineStateControllerProvider.notifier)
        .report(status.dpiEngine);
    final metrics = ref.read(tunnelStatisticsControllerProvider.notifier);
    final duration = ref.read(connectionDurationControllerProvider.notifier);
    if (status.status == ConnectionStatus.connected) {
      duration.start(status.connectedFor);
    } else {
      metrics.reset();
      duration.stop();
      if (status.status == ConnectionStatus.disconnected) {
        ref.read(runningTunnelConfigProvider.notifier).stopped();
      }
    }
    _followSession(status);
  }

  void _onError(Object error, StackTrace stackTrace) {
    _markKnown();
    if (error is AppFailure) {
      _fail(error);
      return;
    }
    _logger.error('Unexpected tunnel stream error', error, stackTrace);
    _fail(const TunnelFailure(TunnelFailureReason.startFailed));
  }

  void _fail(AppFailure reported) {
    final failure = _diagnosed(reported);
    _logger.failure('The tunnel failed', failure);
    _failed = true;
    // Ahead of the status: a listener judging the failure reads its cause.
    ref.read(tunnelFailureControllerProvider.notifier).report(failure);
    state = ConnectionStatus.failed;
    ref
        .read(connectingStageControllerProvider.notifier)
        .report(ConnectingStage.initial);
    ref.read(dnsGuardControllerProvider.notifier).report(DnsGuard.off);
    ref
        .read(nameRoutingStateControllerProvider.notifier)
        .report(NameRoutingState.off);
    ref
        .read(resolverStateControllerProvider.notifier)
        .report(ResolverState.off);
    ref.read(tunnelStatisticsControllerProvider.notifier).reset();
    ref.read(connectionDurationControllerProvider.notifier).stop();
    ref.read(runningTunnelConfigProvider.notifier).stopped();
  }

  /// The network is read as last reported: it may be back before anyone looks.
  AppFailure _diagnosed(AppFailure failure) =>
      switch ((failure, ref.read(networkReachabilityControllerProvider))) {
        (
          TunnelFailure(
            reason: TunnelFailureReason.handshakeTimeout ||
                TunnelFailureReason.serverUnresolved,
          ),
          NetworkReachability.portal,
        ) =>
          const TunnelFailure(TunnelFailureReason.captivePortal),
        (
          TunnelFailure(
            reason: TunnelFailureReason.handshakeTimeout ||
                TunnelFailureReason.serverUnresolved,
          ),
          NetworkReachability.unvalidated,
        ) =>
          const TunnelFailure(TunnelFailureReason.noInternet),
        _ => failure,
      };

  void _clearFailure() {
    _failed = false;
    ref.read(tunnelFailureControllerProvider.notifier).clear();
  }
}

/// Whether the tunnel that is up is the one this server raised.
@riverpod
bool sessionRunsOn(Ref ref, String serverId) =>
    ref.watch(connectionStateControllerProvider) ==
        ConnectionStatus.connected &&
    ref.watch(activeServerProvider)?.id == serverId;

/// Whether names are kept inside the tunnel. Its own leaf: it answers seconds
/// after connected and changes without the connection changing.
@Riverpod(keepAlive: true)
class DnsGuardController extends _$DnsGuardController {
  @override
  DnsGuard build() => DnsGuard.off;

  void report(DnsGuard guard) => state = guard;
}

/// The port the session is heard on, off the session rather than the profile:
/// the sharing mode asks for every interface.
@Riverpod(keepAlive: true)
class ProxySessionController extends _$ProxySessionController {
  @override
  ProxySession build() => ProxySession.none;

  void report(ProxySession session) => state = session;
}

/// The network a neighbour is pointed at, chosen before the start or during the
/// session. Not stored past it, since another start may stand on other networks.
@Riverpod(keepAlive: true)
class ProxyShareChoice extends _$ProxyShareChoice {
  @override
  String? build() {
    ref.listen(proxySessionControllerProvider, (previous, next) {
      if (previous?.running == true && !next.running) state = null;
    });
    return null;
  }

  void choose(String address) => state = address;
}

/// The running port's address as the screens name it.
@riverpod
String proxyAddress(Ref ref) => ref
    .watch(proxySessionControllerProvider)
    .addressVia(ref.watch(proxyShareChoiceProvider));

/// Whether a rule about a name acts for the session that is up.
@Riverpod(keepAlive: true)
class NameRoutingStateController extends _$NameRoutingStateController {
  @override
  NameRoutingState build() => NameRoutingState.off;

  void report(NameRoutingState routing) => state = routing;
}

/// The session's resolver, which can change with the network under a live tunnel.
@Riverpod(keepAlive: true)
class ResolverStateController extends _$ResolverStateController {
  @override
  ResolverState build() => ResolverState.off;

  void report(ResolverState resolver) => state = resolver;
}

/// What the kill switch has in place, as opposed to the mode. Not cleared on a
/// failure: strict mode blocking with nothing up is its whole point.
@Riverpod(keepAlive: true)
class KillSwitchStateController extends _$KillSwitchStateController {
  @override
  KillSwitchState build() => KillSwitchState.off;

  void report(KillSwitchState state) => this.state = state;
}

/// As the platform last said. Not cleared on a failure, which says nothing
/// about the network.
@Riverpod(keepAlive: true)
class NetworkReachabilityController extends _$NetworkReachabilityController {
  @override
  NetworkReachability build() => NetworkReachability.unknown;

  void report(NetworkReachability reachability) => state = reachability;
}

/// Tunnels whose routes outrank the session's. Kept through a failure, where
/// the name matters most.
@Riverpod(keepAlive: true)
class ForeignTunnelsController extends _$ForeignTunnelsController {
  @override
  List<ForeignTunnel> build() => const <ForeignTunnel>[];

  void report(List<ForeignTunnel> tunnels) {
    if (listEquals(tunnels, state)) return;
    state = tunnels;
  }
}

/// As the platform last reported it, null where it reports none.
@Riverpod(keepAlive: true)
class RunningConfigDigestController extends _$RunningConfigDigestController {
  @override
  String? build() => null;

  void report(String? digest) {
    if (digest == state) return;
    state = digest;
  }
}

/// The server address the service last named for the session, null where it
/// names none.
@Riverpod(keepAlive: true)
class SessionEntryController extends _$SessionEntryController {
  @override
  InternetAddress? build() => null;

  void report(InternetAddress? entry) {
    if (entry == state) return;
    state = entry;
  }
}

/// As the service last named it, null where it names none.
@Riverpod(keepAlive: true)
class RunningSessionController extends _$RunningSessionController {
  @override
  RunningSession? build() => null;

  void report(RunningSession? session) {
    if (session == state) return;
    state = session;
  }
}

/// The running session when the choice could not follow it: a server this
/// window does not hold, or a config raised past every window.
@Riverpod(keepAlive: true)
RunningSession? foreignSession(Ref ref) {
  if (ref.watch(sessionMovingControllerProvider)) return null;
  final session = ref.watch(runningSessionControllerProvider);
  if (session == null) return null;
  return session.belongsTo(ref.watch(activeServerProvider)?.id)
      ? null
      : session;
}

/// Whether this window is moving the session onto the server just chosen: the
/// service names the new server only once it took it, and until then the old
/// session is the one being left, not a foreign one.
@Riverpod(keepAlive: true)
class SessionMovingController extends _$SessionMovingController {
  @override
  bool build() => false;

  void report({required bool moving}) => state = moving;
}

/// Whether the tunnel is down because somebody stopped or paused it, here or
/// from another client, rather than by a failure.
@Riverpod(keepAlive: true)
class StopAskedController extends _$StopAskedController {
  @override
  bool build() => false;

  void report({required bool asked}) => state = asked;
}

/// Whether the server of the live XRay session answers only in scraps.
@Riverpod(keepAlive: true)
class StarvedSessionController extends _$StarvedSessionController {
  @override
  bool build() => false;

  void report({required bool starved}) => state = starved;
}

/// Whether the desktop session is still laying its routes and resolver.
@Riverpod(keepAlive: true)
class SessionSettlingController extends _$SessionSettlingController {
  @override
  bool build() => false;

  void report({required bool settling}) => state = settling;
}

/// Connected with its routes and resolver in: what the session's checks wait
/// for, since a desktop session reads connected before it carries anything.
@Riverpod(keepAlive: true)
bool sessionSettled(Ref ref) =>
    ref.watch(connectionStateControllerProvider) ==
        ConnectionStatus.connected &&
    !ref.watch(sessionSettlingControllerProvider);

/// Beside [KillSwitchStateController], which every other reader switches on.
@Riverpod(keepAlive: true)
class KillSwitchShortfallController extends _$KillSwitchShortfallController {
  @override
  KillSwitchShortfall build() => KillSwitchShortfall.none;

  void report(KillSwitchShortfall shortfall) => state = shortfall;
}

/// [TunnelStatus.killSwitchPrograms], beside [KillSwitchStateController].
@Riverpod(keepAlive: true)
class KillSwitchProgramsController extends _$KillSwitchProgramsController {
  @override
  int build() => 0;

  void report(int programs) => state = programs;
}

@Riverpod(keepAlive: true)
class InvisibilityStateController extends _$InvisibilityStateController {
  @override
  InvisibilityState build() => InvisibilityState.off;

  void report(InvisibilityState state) => this.state = state;
}

/// What the desktop service has in place for the blocked apps.
@Riverpod(keepAlive: true)
class AppBlockStateController extends _$AppBlockStateController {
  @override
  AppBlockState build() => AppBlockState.off;

  void report(AppBlockState state) => this.state = state;
}

/// Beside [AppBlockStateController]: the programs an active desktop block left
/// out.
@Riverpod(keepAlive: true)
class AppBlockShortfallController extends _$AppBlockShortfallController {
  @override
  AppBlockShortfall? build() => null;

  void report(AppBlockShortfall? shortfall) => state = shortfall;
}

/// What the session does with the blocked apps, wherever it is said. An equal
/// answer on the next sample notifies no one.
@Riverpod(keepAlive: true)
AppBlockState sessionAppBlock(Ref ref) => ref.watch(onDesktopHostProvider)
    ? ref.watch(appBlockStateControllerProvider)
    : ref.watch(tunnelStatisticsControllerProvider).appBlock;

/// Whether the kill switch is off until the next connection. Kept through a
/// failure.
@Riverpod(keepAlive: true)
class KillSwitchLiftedController extends _$KillSwitchLiftedController {
  @override
  bool build() => false;

  void report({required bool lifted}) => state = lifted;
}

/// Whether the soft kill switch closed the network after a session that broke.
/// Kept through a failure.
@Riverpod(keepAlive: true)
class NetworkHeldController extends _$NetworkHeldController {
  @override
  bool build() => false;

  void report({required bool held}) => state = held;
}

/// When a trial of the strict kill switch ends by itself, null while none
/// runs. Kept through a failure.
@Riverpod(keepAlive: true)
class KillSwitchTrialEndController extends _$KillSwitchTrialEndController {
  @override
  PauseEnd? build() => null;

  void report(Duration? left) => state = left == null ? null : PauseEnd(left);

  @override
  bool updateShouldNotify(PauseEnd? previous, PauseEnd? next) =>
      PauseEnd.moved(previous, next);
}

/// Whether the desktop service holds a setting it could not write down. Kept
/// through a failure.
@Riverpod(keepAlive: true)
class UnsavedSettingsController extends _$UnsavedSettingsController {
  @override
  bool build() => false;

  void report({required bool unsaved}) => state = unsaved;
}

/// The end of a pause on this process's monotonic clock: what the platform
/// had left when it last said, counted down since. A wall-clock moment would
/// move when someone sets the clock, while the platform's timer does not.
final class PauseEnd {
  PauseEnd(this._left);

  final Duration _left;
  final Stopwatch _since = Stopwatch()..start();

  Duration get left {
    final rest = _left - _since.elapsed;
    return rest.isNegative ? Duration.zero : rest;
  }

  /// Every status carries a fresh end that drifts by milliseconds, so the
  /// countdown reads the latest on its tick.
  static bool moved(PauseEnd? previous, PauseEnd? next) =>
      previous == null || next == null
      ? previous != next
      : (previous.left - next.left).abs() >= const Duration(seconds: 1);
}

/// When a down tunnel comes back by itself, or null. Not a [ConnectionStatus]:
/// a pause is exactly «disconnected» to everything that acts on the tunnel.
@Riverpod(keepAlive: true)
class PausedUntilController extends _$PausedUntilController {
  @override
  PauseEnd? build() => null;

  void report(Duration? left) => state = left == null ? null : PauseEnd(left);

  @override
  bool updateShouldNotify(PauseEnd? previous, PauseEnd? next) =>
      PauseEnd.moved(previous, next);
}

/// Ticks only for the leaf that draws it and only while the screen is shown.
/// A suspended device stops the monotonic clock, so showing the screen asks
/// the platform for what is left.
@Riverpod(keepAlive: true)
class PauseCountdownController extends _$PauseCountdownController {
  @override
  Duration build() {
    final end = ref.watch(pausedUntilControllerProvider);
    if (end == null) return Duration.zero;
    tickWhileShown(ref, onTick: _read);
    return end.left;
  }

  void _read() {
    if (ref.read(pausedUntilControllerProvider) case final end?) {
      state = end.left;
    }
  }
}

/// Calls [onTick] once a second while the screen is shown, asking the platform
/// what is left whenever it is shown again, until the provider rebuilds.
void tickWhileShown(Ref ref, {required VoidCallback onTick}) {
  Timer? timer;
  void hide() {
    timer?.cancel();
    timer = null;
  }

  void count() {
    hide();
    timer = Timer.periodic(const Duration(seconds: 1), (_) => onTick());
  }

  final lifecycle = AppLifecycleListener(
    onHide: hide,
    onShow: () {
      unawaited(
        ref.read(connectionStateControllerProvider.notifier).askStatus(),
      );
      onTick();
      count();
    },
  );
  ref.onDispose(() {
    lifecycle.dispose();
    hide();
  });
  count();
}

/// Null is not known: only a running service can read either.
typedef SystemAlwaysOn = ({bool? alwaysOn, bool? lockdown});

/// Whether the system holds this app as its always-on VPN, which a pause cannot
/// survive, and blocks connections without it. Only a running service can
/// tell, so it rides the tunnel status.
@Riverpod(keepAlive: true)
class SystemAlwaysOnController extends _$SystemAlwaysOnController {
  @override
  SystemAlwaysOn build() => (alwaysOn: null, lockdown: null);

  void report({required bool? alwaysOn, required bool? lockdown}) =>
      state = (alwaysOn: alwaysOn, lockdown: lockdown);
}

/// Whether a rule about the network is what holds the tunnel down.
@Riverpod(keepAlive: true)
class TrustedNetworkHoldController extends _$TrustedNetworkHoldController {
  @override
  bool build() => false;

  void report({required bool down}) => state = down;
}

/// Set while the service holds the tunnel down for the sign-in page of a network.
@Riverpod(keepAlive: true)
class PortalHoldController extends _$PortalHoldController {
  @override
  bool build() => false;

  void report({required bool down}) => state = down;
}

/// Set while the obfuscation autotune owns the tunnel, so its candidates are
/// not taken for failures, sessions to raise or networks to remember.
@Riverpod(keepAlive: true)
class ObfuscationTuningActive extends _$ObfuscationTuningActive {
  @override
  bool build() => false;

  void report({required bool active}) => state = active;
}

/// A decision made on the counters of the tunnel.
enum CountedDecision { wayIn, serverSwitch, rise }

/// The decisions still open: the counters come for them with the window hidden
/// too.
@Riverpod(keepAlive: true)
class CountedDecisions extends _$CountedDecisions {
  @override
  Set<CountedDecision> build() => const {};

  void report(CountedDecision decision, {required bool open}) {
    if (state.contains(decision) == open) return;
    state = open ? {...state, decision} : ({...state}..remove(decision));
  }
}

@Riverpod(keepAlive: true)
class ConnectingStageController extends _$ConnectingStageController {
  @override
  ConnectingStage build() => ConnectingStage.initial;

  void report(ConnectingStage stage) => state = stage;
}

/// The last tunnel failure, kept until the next attempt.
@Riverpod(keepAlive: true)
class TunnelFailureController extends _$TunnelFailureController {
  @override
  AppFailure? build() => null;

  void report(AppFailure failure) => state = failure;

  void clear() => state = null;
}

@Riverpod(keepAlive: true)
class TunnelStatisticsController extends _$TunnelStatisticsController {
  StreamSubscription<TunnelStatistics>? _subscription;
  TunnelStatistics? _previous;

  @override
  TunnelStatistics build() {
    final channel = ref.watch(tunnelChannelProvider);
    _listen(channel);
    var hidden = false;
    void settle() {
      // The autotune runs on these samples with the screen off.
      if (!hidden ||
          ref.read(obfuscationTuningActiveProvider) ||
          ref.read(countedDecisionsProvider).isNotEmpty) {
        _listen(channel);
        return;
      }
      if (_subscription == null) return;
      _stopListening();
      // Bars before the pause would read as the seconds right before the next one.
      ref.read(trafficHistoryControllerProvider.notifier).clear();
    }

    // Not on `inactive`: the notification shade fires it constantly.
    final lifecycle = AppLifecycleListener(
      onHide: () {
        hidden = true;
        settle();
      },
      onShow: () {
        hidden = false;
        settle();
      },
    );
    // Through the container: `ref.listen` sleeps while no screen watches this.
    final tuning = ref.container.listen(
      obfuscationTuningActiveProvider,
      (_, _) => settle(),
    );
    final deciding = ref.container.listen(
      countedDecisionsProvider,
      (_, _) => settle(),
    );
    ref.onDispose(() {
      lifecycle.dispose();
      tuning.close();
      deciding.close();
      _stopListening();
    });
    return TunnelStatistics.idle;
  }

  /// On Android the last listener leaving is what tells the service to stop
  /// sampling.
  void _listen(TunnelChannel channel) =>
      _subscription ??= channel.statistics.listen(_onSample, onError: _onError);

  void _stopListening() {
    unawaited(_subscription?.cancel());
    _subscription = null;
    // Otherwise the backlog arrives as one sample and reads as a rate.
    _previous = null;
  }

  void reset() {
    _previous = null;
    state = TunnelStatistics.idle;
    ref.read(trafficHistoryControllerProvider.notifier).clear();
  }

  /// The platform reports totals, the rate is derived here.
  void _onSample(TunnelStatistics sample) {
    final previous = _previous;
    _previous = sample;
    // Kept here because the router forgets learned names with the session.
    if (sample.autoBypassNames.isNotEmpty) {
      unawaited(
        ref
            .read(dpiAutoNamesControllerProvider.notifier)
            .observe(sample.autoBypassNames),
      );
    }
    final interval = previous == null ? null : _interval(previous, sample);
    // A session with no tunnel fills only the bypass pair.
    final past = ref.read(localSessionActiveProvider);
    final rates = sample.withRates(
      received: previous == null || interval == null
          ? 0
          : _rate(
              past ? sample.bypassReceivedBytes : sample.receivedBytes,
              past ? previous.bypassReceivedBytes : previous.receivedBytes,
              interval,
            ),
      sent: previous == null || interval == null
          ? 0
          : _rate(
              past ? sample.bypassSentBytes : sample.sentBytes,
              past ? previous.bypassSentBytes : previous.sentBytes,
              interval,
            ),
    );
    state = rates;
    final moved = past
        ? rates.bypassReceivedBytes > 0 || rates.bypassSentBytes > 0
        : rates.receivedBytes > 0 || rates.sentBytes > 0;
    ref
        .read(trafficHistoryControllerProvider.notifier)
        .record(rates.receivedBytesPerSecond, moved: moved);
  }

  void _onError(Object error, StackTrace stackTrace) =>
      _logger.warning('Tunnel statistics stream error', error, stackTrace);

  /// Null where the pair does not compare: a clock gone back is another process.
  /// An older service stamps nothing and samples once a second.
  static Duration? _interval(
    TunnelStatistics previous,
    TunnelStatistics next,
  ) => switch ((previous.sampledAt, next.sampledAt)) {
    (null, null) => const Duration(seconds: 1),
    (final Duration from, final Duration to) when to > from => to - from,
    _ => null,
  };

  static int _rate(int current, int previous, Duration interval) {
    final delta = current - previous;
    if (delta <= 0) return 0;
    return (delta * Duration.microsecondsPerSecond / interval.inMicroseconds)
        .round();
  }
}

/// The download rates the chart draws, oldest first, and the rate its full
/// height stands for.
@immutable
final class TrafficHistory {
  const TrafficHistory._(this.rates, this.peak);

  /// For rates that never move, as the played home screen shows.
  TrafficHistory.still(List<int> rates)
    : this._(rates, rates.fold(0, (peak, rate) => rate > peak ? rate : peak));

  static const TrafficHistory empty = TrafficHistory._([], 0);

  /// Each sample lowers the scale by a tenth at most, so a burst leaving the
  /// window does not throw every bar up at once.
  static const int _keptTenths = 9;

  final List<int> rates;
  final int peak;

  TrafficHistory then(int rate, {required int capacity}) {
    final kept = rates.length < capacity ? rates : rates.skip(1);
    final next = List<int>.unmodifiable([...kept, rate]);
    final inWindow = TrafficHistory.still(next).peak;
    final fading = peak * _keptTenths ~/ 10;
    return TrafficHistory._(next, inWindow > fading ? inWindow : fading);
  }
}

/// The session's last [capacity] samples, fed whether the chart is on screen
/// or not.
@Riverpod(keepAlive: true)
class TrafficHistoryController extends _$TrafficHistoryController {
  static const int capacity = 60;

  @override
  TrafficHistory build() => TrafficHistory.empty;

  /// Waits for the first counted byte. An empty sample after it is a bar, not a new start.
  void record(int rate, {required bool moved}) {
    if (state.rates.isEmpty && !moved) return;
    state = state.then(rate, capacity: capacity);
  }

  void clear() => state = TrafficHistory.empty;
}

/// Where the name rules get names from. Its own provider: it changes about
/// once a session while the samples arrive every second.
@riverpod
NameSource nameSource(Ref ref) =>
    ref.watch(tunnelStatisticsControllerProvider).nameSource;

/// Flows a rule could not read for a name, which took the default direction.
@riverpod
int unruledFlows(Ref ref) =>
    ref.watch(tunnelStatisticsControllerProvider).crowdedFlows;

@Riverpod(keepAlive: true)
class ConnectionDurationController extends _$ConnectionDurationController {
  static const Duration _tick = Duration(seconds: 1);

  Timer? _timer;

  /// Session start by the wall clock, so the tick can stop off-screen. A
  /// [Stopwatch] stands still while the device is suspended.
  DateTime? _startedAt;

  @override
  Duration build() {
    final lifecycle = AppLifecycleListener(onHide: _cancel, onShow: _resume);
    ref.onDispose(() {
      lifecycle.dispose();
      _cancel();
    });
    return Duration.zero;
  }

  /// [elapsed] comes from the service, so the figure survives a UI restart.
  void start(Duration elapsed) {
    final startedAt = DateTime.now().subtract(elapsed);
    _startedAt = startedAt;
    state = elapsed;
    _countFrom(startedAt);
  }

  void stop() {
    _startedAt = null;
    _cancel();
    state = Duration.zero;
  }

  void _resume() {
    final startedAt = _startedAt;
    if (startedAt == null) return;
    state = DateTime.now().difference(startedAt);
    _countFrom(startedAt);
  }

  /// A status that lands while the container is being torn down can start the
  /// tick after `onDispose` cancelled the last one, so the tick checks itself.
  void _countFrom(DateTime startedAt) {
    _cancel();
    _timer = Timer.periodic(_tick, (timer) {
      if (!ref.mounted) {
        timer.cancel();
        return;
      }
      state = DateTime.now().difference(startedAt);
    });
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Wired at the composition root only: a widget test that raises a tunnel must
/// not send a query.
@Riverpod(keepAlive: true)
NameProbe? nameProbe(Ref ref) => null;

/// Whether names resolve under the tunnel, or null with no tunnel or no answer
/// yet. Asked once a session has settled, after [namesSettleDelay], and false
/// only once every one of [namesRetryDelays] has failed too.
@Riverpod(keepAlive: true)
Future<bool?> namesResolveUnderTunnel(Ref ref) async {
  final probe = ref.watch(nameProbeProvider);
  if (probe == null) return null;
  if (!ref.watch(sessionSettledProvider)) return null;
  await Future<void>.delayed(namesSettleDelay);
  return askAgainOnSilence(ref, probe);
}

/// [ask] again after each of [retries] while it answers false, and null once
/// the session is no longer settled or [ask] itself has no answer.
Future<bool?> askAgainOnSilence(
  Ref ref,
  Future<bool?> Function() ask, {
  List<Duration> retries = namesRetryDelays,
}) async {
  for (final retry in retries) {
    if (!ref.mounted || !ref.read(sessionSettledProvider)) return null;
    final answered = await ask();
    if (answered != false) return answered;
    await Future<void>.delayed(retry);
  }
  if (!ref.mounted || !ref.read(sessionSettledProvider)) return null;
  return ask();
}

/// How often a start held for the network asks the platform about it again.
const Duration networkPoll = Duration(seconds: 5);

/// Kept past [sessionSettled] for Android, whose service reports no settling.
const Duration namesSettleDelay = Duration(seconds: 2);

/// A reconnect onto a link that has just come up reads connected while the
/// engine is still opening its way to the server, and one silence then is no
/// failure (seen with XRay as Wi-Fi joined under the session).
const List<Duration> namesRetryDelays = [
  Duration(seconds: 5),
  Duration(seconds: 10),
];
