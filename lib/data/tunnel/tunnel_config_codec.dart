import 'dart:convert';
import 'dart:math' as math;

import 'package:meta/meta.dart';

import '../../core/digest.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../domain/traffic/telegram_endpoints.dart';
import '../../domain/connection/dual_path_mode.dart';
import '../../domain/connection/ipv6_mode.dart';
import '../../domain/connection/mtu.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/settings/notification_parts.dart';
import '../../domain/settings/proxy_profile.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/network/trusted_network.dart';
import '../../domain/server/chain_order.dart';
import '../../domain/server/multihop.dart';
import '../../domain/server/port_range.dart';
import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/traffic/key_bound_rules.dart';
import '../../domain/traffic/dpi_auto_name.dart';
import '../../domain/traffic/dpi_network_rungs.dart';
import '../../domain/traffic/dpi_service.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../domain/traffic/traffic_selector.dart';
import '../config/config_keys.dart';
import '../install/chain_stay.dart';
import '../install/dns_configurator.dart';
import '../install/patches/pq_psk_patch.dart';
import '../install/patches/warp_exit_patch.dart';
import '../config/ipv6_family.dart';
import '../config/json_read.dart';
import '../config/multihop_codec.dart';
import '../config/port_range_codec.dart';
import '../config/protocol_codec.dart';
import '../config/traffic_cover_codec.dart';
import '../config/tunnel_subnets.dart';
import '../config/xray_balancer.dart';
import '../config/xray_dpi.dart';
import '../config/xray_fingerprint.dart';
import '../config/xray_outbound_migration.dart';
import '../config/xray_selectors.dart';
import '../traffic/dpi_engine_plan.dart';
import '../config/xray_flavour.dart';
import '../config/xray_routing.dart';
import '../traffic/dns_transport_effect.dart';
import '../traffic/dpi_strategy_codec.dart';
import '../network/trusted_networks_codec.dart';
import '../settings/proxy_codec.dart';
import 'notification_parts_codec.dart';
import '../traffic/rule_translation.dart';
import '../traffic/traffic_policy_codec.dart';
import 'chain_bridge.dart';
import 'location_override.dart';
import 'selector_outbound.dart';
import 'server_resolvers.dart';

/// Shaped as `ConnectionController::createConnectionConfiguration` shapes it:
/// the client half under `<proto>_config_data`, the rest flat beside it. A null
/// [containerName] or [endpointPort] keeps the server's own choice.
Result<Map<String, Object?>> buildTunnelConfig(
  Server server, {
  Iterable<Server> servers = const [],
  String? containerName,
  int? endpointPort,
  bool cutHandshake = false,
  XrayEntrance? entrance,
  TrafficPolicy policy = TrafficPolicy.empty,
  bool onDesktop = false,
  bool routesNames = false,
  bool appEngineReady = false,
  bool keepsRuleLists = true,
  bool matchesCategories = true,
  bool ikev2Available = true,
  int? mtu,
  bool reconnectOnNetworkChange = true,
  bool waitForNetwork = false,
  List<TrustedNetwork> trustedNetworks = const [],
  bool bypassLocalNetwork = false,
  Ipv6Mode ipv6 = Ipv6Mode.block,
  bool quietNotification = false,
  bool anonymousNotification = false,
  bool hiddenOnLockScreen = false,
  NotificationParts notificationParts = const NotificationParts(),
  bool overrideLocation = false,
  ProxyProfile proxy = ProxyProfile.disabled,
  DualPathMode dualPath = DualPathMode.off,
  DpiStrategy dpiStrategy = DpiStrategy.none,
  bool bypassEverything = false,
  List<DpiAutoName>? autoBypassNames,
  DpiNetworkRungs networkRungs = const DpiNetworkRungs(),
  List<String> manualBypassNames = const [],
  List<DpiStrategy> dpiClimb = const [],
  List<String> dpiClimbMarks = const [],
  Map<DpiService, DpiStrategy> services = const {},
  bool telegramRelay = false,
  TelegramEndpoints telegramEndpoints = TelegramEndpoints.none,
  bool dpiEngineReady = false,
  List<String> dpiEngineArguments = const [],
  DpiEnginePorts dpiEnginePorts = standardDpiEnginePorts,
  bool seekAmneziaDns = false,
  List<String> subscriptionResolvers = const [],
  DateTime? now,
  Map<String, SelectorPick> selectorPicks = const {},
  RuleSets? resolverSets,
}) {
  final container = containerName == null
      ? server.defaultContainer
      : server.tunnelContainerNamed(containerName);
  if (container == null) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
  }

  final protocol = container.container?.protocol;
  if (protocol == null ||
      !protocol.isSupportedByTunnel ||
      (onDesktop && !protocol.isSupportedOnDesktop)) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.unsupportedProtocol),
    );
  }

  if (protocol.runsInSystem && !ikev2Available) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.ikev2Unavailable),
    );
  }
  if (!proxy.complete) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.proxyIncomplete),
    );
  }
  if (protocol.runsInSystem && proxyConfigBlock(proxy) != null) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.systemTunnelAsProxy),
    );
  }

  final chosen =
      entrance ??
      switch (container.protocolConfig) {
        XrayProtocolConfig(:final clientConfig?) => clientConfig.chosen,
        _ => XrayEntrance.main,
      };
  final config = chosen == XrayEntrance.main
      ? container.protocolConfig
      : _xrayEntranceOf(container.protocolConfig, chosen);
  if (config == null || !config.isConnectable) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
  }

  // A missing or foreign server before this one refuses the session.
  final hops = [
    for (final hop in container.hopsBefore) ?_hopOf(hop, servers, config),
  ];
  if (hops.length != container.hopsBefore.length) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.chainEntryMissing),
    );
  }
  final exitFamily = _familyOf(config);
  final families = [for (final hop in hops) _familyOf(hop.config)];
  if (chainSplitsXray([...families, exitFamily])) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.chainSplitsXray),
    );
  }
  if (hops.indexed.any(
    (each) =>
        !each.$2.stay.isEmpty &&
        !chainLetsOut(each.$1, families, exit: exitFamily),
  )) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.chainStayUnreachable),
    );
  }
  // XRay right before an XRay exit joins its document.
  final joined = config is XrayProtocolConfig
      ? _xrayRunEnding(hops)
      : const <_ChainHop>[];
  final before = hops.sublist(0, hops.length - joined.length);
  final xrayEntry = switch (joined.firstOrNull?.config) {
    final XrayProtocolConfig entry => entry,
    _ => null,
  };
  // Across families the two engines meet at a loopback door in one process.
  final door = config is XrayProtocolConfig
      ? _doorBetween(before.lastOrNull?.config, xrayEntry ?? config)
      : null;
  final leaving = config is XrayProtocolConfig
      ? _leavingBefore(config, before: before, joined: joined)
      : const <_Leaving>[];

  // Resolved first: a missing exit refuses the session rather than the hop.
  final chain = config is XrayProtocolConfig ? container.multihopExit : null;
  if (chain != null && xrayEntry != null) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.chainBalanced),
    );
  }
  final exitDocument = chain == null
      ? null
      : _chainExitDocument(chain, servers);
  if (chain != null && exitDocument == null) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.chainExitMissing),
    );
  }
  if (exitDocument != null &&
      config is XrayProtocolConfig &&
      (xrayBalancerTagOf(exitDocument) != null ||
          _balances(config.clientConfig?.nativeConfig))) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.chainBalanced),
    );
  }
  // The entry's document carries the session, this server goes first in it.
  final clientExits = xrayEntry == null || config is! XrayProtocolConfig
      ? const <Map<String, Object?>>[]
      : [
          for (final each in [
            for (final hop in joined.skip(1)) hop.config,
            config,
          ])
            if (each is XrayProtocolConfig) ?xrayDocumentOf(each),
        ];
  if (clientExits.length != joined.length ||
      clientExits.any((exit) => xrayBalancerTagOf(exit) != null) ||
      hops.any(
        (hop) => switch (hop.config) {
          XrayProtocolConfig(:final clientConfig) => _balances(
            clientConfig?.nativeConfig,
          ),
          _ => false,
        },
      )) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.chainBalanced),
    );
  }

  // Here, not by the caller: a fallback onto another container takes its rules.
  final bound =
      withKeyBoundRules(
        policy,
        container.keyBoundRules,
        onDesktop: onDesktop,
      ).withActingFlows(
        protocol: protocol,
        onDesktop: onDesktop,
        routesNames: routesNames,
      );

  // On Windows winws2 writes the handshakes, the engines only route names.
  final engine = onDesktop && dpiEngineReady;
  final enginePlan = engine
      ? dpiEnginePlan(
          bound,
          strategy: dpiStrategy,
          services: services,
          arguments: dpiEngineArguments,
          ports: dpiEnginePorts,
        )
      : null;
  final effective = engine ? withDpiServiceRules(bound, services.keys) : bound;
  if ((protocol == VpnProtocol.xray || protocol == VpnProtocol.ssXray) &&
      _listWithoutItsTable(effective)) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.ruleListMissing),
    );
  }

  if (!protocol.carriesTraffic && rulesNeedingATunnel(effective).isNotEmpty) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.rulesNeedTunnel),
    );
  }

  final resolvers = resolversOf(server, effective);
  // The server's rule set is fetched by the app, whatever the rules send.
  final heldInTunnel = [
    ?container.managedRules?.address,
    if (container.obfuscationSource?.address case final String address
        when address != container.managedRules?.address)
      address,
    if (resolvers.contains(AmneziaDns.address)) AmneziaDns.address,
  ];
  final probed = seekAmneziaDns && _asksResolvers.contains(protocol)
      ? const <String>[AmneziaDns.address]
      : const <String>[];
  // A proxy session resolves inside its own stack, from the config's servers.
  final systemDns =
      systemDnsActs(
        effective.systemDns,
        onDesktop: onDesktop,
        protocol: protocol,
      ) &&
      proxyConfigBlock(proxy) == null;
  final transport = systemDns
      ? DnsTransport.plain
      : effectiveDnsTransport(
          server,
          effective,
          protocol: protocol,
          onDesktop: onDesktop,
        );

  final dnsRecords =
      dnsRecordsIdle(
            protocol: protocol,
            viaProxy: proxyConfigBlock(proxy) != null,
            systemDns: systemDns,
          ) ==
          null
      ? effective.activeDnsRecords
      : const <DnsRecord>[];

  // A chosen program is wholly inside, so its bypass rules still act.
  final corePolicy =
      programsDecide(
        effective,
        onDesktop: onDesktop,
        appEngineReady: appEngineReady,
      )
      ? effective.copyWith(defaultDirection: RuleDirection.tunnel)
      : effective;
  final locationPoint =
      overrideLocation &&
          !onDesktop &&
          protocol.carriesTraffic &&
          proxyConfigBlock(proxy) == null
      ? exitPointOf(server, container, servers)
      : null;

  final data = _clientConfigData(
    xrayEntry ?? config,
    corePolicy,
    mtu,
    endpointPort,
    bypassLocalNetwork: bypassLocalNetwork,
    ipv6: ipv6,
    resolvers: resolvers,
    heldInTunnel: heldInTunnel,
    transport: transport,
    exitDocuments: exitDocument == null ? clientExits : [exitDocument],
    door: door,
    leaving: leaving,
    // A chained session dials its exit through the entry, a selector would not.
    selectorExits: exitDocument == null && clientExits.isEmpty
        ? _selectorExitsOf(selectorPicks, servers, now)
        : const {},
    dpiStrategy: engine ? DpiStrategy.none : dpiStrategy,
    cutHandshake: cutHandshake,
    namesOnDevice: now != null && server.namesOnDeviceAt(now),
    onDesktop: onDesktop,
    // Through a chain the name would leave at the exit, whose Tor is unknown.
    onionThroughTor:
        exitDocument == null &&
        clientExits.isEmpty &&
        container.hasPatch(ServerPatchId.torOnion),
    resolverSets: resolverSets,
  );
  if (data == null) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.missing));
  }

  // Empty `allowed_ips` is everything on the desktop, Android refuses it.
  if ((protocol == VpnProtocol.awg || protocol == VpnProtocol.wireGuard) &&
      readStringList(data, ConfigKeys.allowedIps).isEmpty) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.noAllowedAddresses),
    );
  }

  final built = applyPolicyToTunnelConfig(
    <String, Object?>{
      protocol.configDataKey: data,
      ConfigKeys.protocol: protocol.wireName,
      ConfigKeys.hostName: _dialledHost(server, container, config),
      ConfigKeys.description: server.name,
      ConfigKeys.sessionServerId: server.id,
      // The desktop service raises a session again for a key it does not know.
      if (!onDesktop) ConfigKeys.sessionCountry: ?server.country,
      ConfigKeys.sessionContainer: container.containerName,
      ConfigKeys.dns1: resolvers.first,
      ConfigKeys.dns2: resolvers.elementAtOrNull(1) ?? '',
      if (probed.isNotEmpty) ConfigKeys.probedResolvers: probed,
      ConfigKeys.dnsTransport: transport.name,
      if (serverResolverUrls(
            provided: subscriptionResolvers,
            resolvers: resolvers,
            transport: transport,
          )
          case final urls when urls.isNotEmpty)
        ConfigKeys.serverResolvers: urls,
      if (WarpExitPatch.plainDnsNamesOf(container) case final names
          when names.isNotEmpty)
        ConfigKeys.plainDnsNames: names,
      if (systemDns) ConfigKeys.systemDns: true,
      if (dnsRecords.isNotEmpty)
        ConfigKeys.dnsRecords: dnsRecords.map(encodeDnsRecord).toList(),
      ConfigKeys.configVersion: 0,
      ConfigKeys.reconnectOnNetworkChange: reconnectOnNetworkChange,
      if (waitForNetwork) ConfigKeys.waitForNetwork: true,
      if (trustedNetworks.isNotEmpty)
        ConfigKeys.trustedNetworks: [
          for (final network in trustedNetworks)
            encodeFingerprint(network.fingerprint),
        ],
      ConfigKeys.quietNotification: quietNotification,
      ConfigKeys.anonymousNotification: anonymousNotification,
      ConfigKeys.hiddenOnLockScreen: hiddenOnLockScreen,
      if (!onDesktop)
        ConfigKeys.notificationParts: encodeNotificationParts(
          notificationParts,
        ),
      if (locationPoint != null)
        ConfigKeys.locationOverride: locationOverrideBlock(locationPoint),
      if (proxyConfigBlock(proxy) case final Map<String, Object?> block)
        ConfigKeys.proxy: block,
      ConfigKeys.dualPath: dualPath.wire,
      if (config is XrayProtocolConfig)
        ConfigKeys.ipv6Mode: xrayIpv6Mode(ipv6).name,
      // From the container, not [endpointPort], which every connect redraws.
      if (portHoppingPlan(container) case final PortHoppingPlan hopping)
        ConfigKeys.portHopping: encodePortHoppingPlan(hopping),
      if (trafficCoverBlock(container, resolvers: resolvers)
          case final Map<String, Object?> cover)
        ConfigKeys.trafficCover: cover,
      if (pqPskBlock(container) case final Map<String, Object?> peer)
        ConfigKeys.pqPsk: peer,
      ConfigKeys.clientEntry: ?_clientEntryBlock(
        before,
        resolvers,
        next: xrayEntry ?? config,
        underXray: config is XrayProtocolConfig,
      ),
      DpiEngineKeys.plan: ?enginePlan,
    },
    effective,
    protocol: protocol,
    onDesktop: onDesktop,
    routesNames: routesNames,
    appEngineReady: appEngineReady,
    bypassLocalNetwork: bypassLocalNetwork,
    tunnelSubnets: tunnelSubnetsOf(
      container.protocolConfig,
      declared: container.tunnelSubnets,
    ),
    resolvers: resolvers,
    probedResolvers: probed,
    heldInTunnel: heldInTunnel,
    dpiStrategy: dpiStrategy,
    bypassEverything: bypassEverything,
    ipv6RoutedIntoTunnel: carriesIpv6InsideTheTunnel(config.client, ipv6),
    autoBypassNames: autoBypassNames,
    networkRungs: networkRungs,
    manualBypassNames: manualBypassNames,
    dpiClimb: dpiClimb,
    dpiClimbMarks: dpiClimbMarks,
    services: services,
    telegramRelay: telegramRelay,
    telegramEndpoints: telegramEndpoints,
    systemDns: systemDns,
    keepsRuleLists: keepsRuleLists,
    matchesCategories: matchesCategories,
  );
  return Result.success(<String, Object?>{
    ...built,
    ConfigKeys.sessionConfigDigest: tunnelConfigDigest(
      endpointPort == null
          ? built
          : _atOwnEntrance(built, protocol.configDataKey, config.client),
    ),
  });
}

/// The address an XRay session cannot start without resolving. The machine may
/// be managed at another one, and an entrance through storage names none.
String _dialledHost(
  Server server,
  ContainerConfig container,
  ProtocolConfig config,
) {
  for (final each in [config, container.protocolConfig]) {
    if (each case XrayProtocolConfig(:final clientConfig?)) {
      if (xrayEndpointOf(clientConfig.nativeConfig) case (
        :final host,
        port: _,
      )) {
        return host;
      }
    }
  }
  return server.hostName;
}

/// The core matches a list by its table alone, so one the policy names
/// without a table or a file would be left out and its traffic sent the
/// default way.
bool _listWithoutItsTable(TrafficPolicy policy) => policy.rulesInForce.any(
  (rule) =>
      rule.kind == RuleKind.list &&
      (rule.table == null || policy.ruleListFile(rule.value) == null),
);

/// What a live tunnel has to be raised again for, so a window that did not
/// raise it can tell. Left out is what reaches a live tunnel as it is: hopping,
/// when the second link is used, and which names were learned.
String tunnelConfigDigest(Map<String, Object?> config) {
  final settled = <String, Object?>{...config}
    ..remove(ConfigKeys.sessionConfigDigest)
    ..remove(ConfigKeys.portHopping);
  if (settled[ConfigKeys.dualPath] case final String mode) {
    settled[ConfigKeys.dualPath] = mode != DualPathMode.off.wire;
  }
  if (settled.containsKey(DpiKeys.autoList)) {
    settled[DpiKeys.autoList] = true;
  }
  settled.remove(DpiKeys.networkRungs);
  return sha256Hex(utf8.encode(jsonEncode(settled)));
}

/// The entrance a connect draws is not a setting, and a window that did not
/// draw it cannot know it.
Map<String, Object?> _atOwnEntrance(
  Map<String, Object?> config,
  String dataKey,
  Map<String, Object?> client,
) {
  final data = config[dataKey];
  if (data is! Map<String, Object?>) return config;
  // In place: the digest reads the keys in order.
  final own = Map<String, Object?>.of(data);
  if (client.containsKey(ConfigKeys.port)) {
    own[ConfigKeys.port] = client[ConfigKeys.port];
  } else {
    own.remove(ConfigKeys.port);
  }
  return <String, Object?>{...config, dataKey: own};
}

/// Dropped to plain where no certificate could name the resolver: AmneziaDNS
/// inside the server, or one on the local network.
DnsTransport effectiveDnsTransport(
  Server? server,
  TrafficPolicy policy, {
  VpnProtocol? protocol,
  bool onDesktop = false,
}) {
  if (!resolverCanBeEncrypted(effectiveResolver(server, policy).address)) {
    return DnsTransport.plain;
  }
  // The phone's router answers WireGuard and serverless sessions, without QUIC.
  final phoneRouter =
      !onDesktop &&
      (protocol == VpnProtocol.awg ||
          protocol == VpnProtocol.wireGuard ||
          protocol == VpnProtocol.local);
  if (phoneRouter && policy.dnsTransport == DnsTransport.quic) {
    return DnsTransport.plain;
  }
  return policy.dnsTransport;
}

/// The engines that can ask a resolver through their own session.
const Set<VpnProtocol> _asksResolvers = {
  VpnProtocol.awg,
  VpnProtocol.wireGuard,
  VpnProtocol.xray,
  VpnProtocol.ssXray,
};

/// The server's own comes first.
String primaryResolverOf(Server server, TrafficPolicy policy) =>
    effectiveResolver(server, policy).address;

/// A server naming one resolver of its own gets no second from the settings,
/// which would not know the names only that one answers. AmneziaDNS is taken by
/// its switch alone, never as the second a key names.
List<String> resolversOf(Server? server, TrafficPolicy policy) {
  final primary = effectiveResolver(server, policy);
  final own = server?.dns2;
  final secondary =
      (own == AmneziaDns.address ? null : own) ??
      (primary.source == ResolverSource.server
          ? null
          : policy.secondaryDns ?? ProtocolDefaults.secondaryDns);
  return [primary.address, ?secondary];
}

enum ResolverSource {
  /// Installed inside the server, and the screen's switch is on.
  amneziaDns,

  /// Nearly always from the key the server was imported from.
  server,

  settings,

  fallback,
}

/// With its source, since the server's `dns1` beats the settings field and
/// nearly every key carries one: the original writes the exporting device's
/// pair into each key it makes.
@immutable
final class EffectiveResolver {
  const EffectiveResolver({required this.address, required this.source});

  final String address;
  final ResolverSource source;

  /// The one case the screen offers to undo.
  bool get overrulesSettings => source == ResolverSource.server;
}

EffectiveResolver effectiveResolver(Server? server, TrafficPolicy policy) {
  if (server != null && usesAmneziaDns(server, policy)) {
    return const EffectiveResolver(
      address: AmneziaDns.address,
      source: ResolverSource.amneziaDns,
    );
  }
  // Switched off, the resolver stays off even where a key names it.
  if (server?.dns1 case final String own when own != AmneziaDns.address) {
    return EffectiveResolver(address: own, source: ResolverSource.server);
  }
  if (policy.primaryDns case final String chosen) {
    return EffectiveResolver(address: chosen, source: ResolverSource.settings);
  }
  return const EffectiveResolver(
    address: ProtocolDefaults.primaryDns,
    source: ResolverSource.fallback,
  );
}

/// The WireGuard family passes its raw client map through, unmodelled keys
/// included, XRay passes its document under `config`. XRay gets no `mtu`, as in
/// the original.
Map<String, Object?>? _clientConfigData(
  ProtocolConfig config,
  TrafficPolicy policy,
  int? mtu,
  int? endpointPort, {
  required bool bypassLocalNetwork,
  required Ipv6Mode ipv6,
  required List<String> resolvers,
  required List<String> heldInTunnel,
  required DnsTransport transport,
  required List<Map<String, Object?>> exitDocuments,
  required ChainDoor? door,
  required List<_Leaving> leaving,
  required Map<String, SelectorExit> selectorExits,
  required DpiStrategy dpiStrategy,
  required bool cutHandshake,
  required bool namesOnDevice,
  required bool onionThroughTor,
  required bool onDesktop,
  required RuleSets? resolverSets,
}) => switch (config) {
  XrayProtocolConfig(:final clientConfig) =>
    clientConfig == null
        ? null
        : _xraySessionData(
            clientConfig,
            policy,
            bypassLocalNetwork: bypassLocalNetwork,
            resolvers: resolvers,
            heldInTunnel: heldInTunnel,
            transport: transport,
            exitDocuments: exitDocuments,
            door: door,
            leaving: leaving,
            selectorExits: selectorExits,
            dpiStrategy: dpiStrategy,
            cutHandshake: cutHandshake,
            namesOnDevice: namesOnDevice,
            onionThroughTor: onionThroughTor,
            onDesktop: onDesktop,
            resolverSets: resolverSets,
          ),
  LocalProtocolConfig() => <String, Object?>{
    if (mtu != null) ConfigKeys.mtu: '$mtu',
  },
  AwgProtocolConfig() => _wireGuardClientData(
    withIpv6Mode(config.client, ipv6),
    mtu,
    endpointPort,
    obfuscated: true,
  ),
  WireGuardProtocolConfig() => _wireGuardClientData(
    withIpv6Mode(config.client, ipv6),
    mtu,
    endpointPort,
    obfuscated: _carriesObfuscation(config.client),
  ),
  Ikev2ProtocolConfig(:final clientConfig) =>
    clientConfig == null
        ? null
        : _ikev2SessionData(
            clientConfig,
            mtu,
            excludeLocalRoutes: bypassLocalNetwork,
          ),
  OpaqueProtocolConfig() => null,
};

/// One spelling per method, whatever the stored half called it.
Map<String, Object?> _ikev2SessionData(
  Ikev2ClientConfig config,
  int? mtu, {
  required bool excludeLocalRoutes,
}) {
  final json = <String, Object?>{
    ConfigKeys.hostName: config.hostName,
    Ikev2Keys.excludeLocalRoutes: excludeLocalRoutes,
    if (mtu != null) ConfigKeys.mtu: '$mtu',
  };
  switch (config.auth) {
    case Ikev2CertificateAuth(:final bundle, :final password):
      json[Ikev2Keys.auth] = Ikev2AuthNames.certificate;
      json[Ikev2Keys.bundle] = bundle;
      json[Ikev2Keys.bundlePassword] = password;
    case Ikev2EapAuth(:final userName, :final password):
      json[Ikev2Keys.auth] = Ikev2AuthNames.eap;
      json[Ikev2Keys.eapUser] = userName;
      json[Ikev2Keys.eapPassword] = password;
    case Ikev2PskAuth(:final secret):
      json[Ikev2Keys.auth] = Ikev2AuthNames.psk;
      json[Ikev2Keys.psk] = secret;
  }
  writeIfPresent(json, Ikev2Keys.localId, config.localId);
  writeIfPresent(json, Ikev2Keys.remoteId, config.remoteId);
  writeIfPresent(json, Ikev2Keys.serverCa, config.serverCa);
  return json;
}

/// `processNativeWireGuardConfig` of the original keeps such a config
/// WireGuard, adding only the junk parameters. A non-empty value decides.
bool _carriesObfuscation(Map<String, Object?> client) =>
    ConfigKeys.awgProtocolKeys.any((key) => readString(client, key) != null);

/// Decoded and encoded again rather than rebuilt, so unmodelled keys survive.
/// An undecodable document gets neither policy nor counters. The outbounds of
/// the tunnel go beside it, as a selector's server says nothing of the session.
Map<String, Object?> _xraySessionData(
  XrayClientConfig config,
  TrafficPolicy policy, {
  required bool bypassLocalNetwork,
  required List<String> resolvers,
  required List<String> heldInTunnel,
  required DnsTransport transport,
  required DpiStrategy dpiStrategy,
  required bool cutHandshake,
  required bool namesOnDevice,
  required bool onionThroughTor,
  required bool onDesktop,
  required RuleSets? resolverSets,
  List<Map<String, Object?>> exitDocuments = const [],
  ChainDoor? door,
  List<_Leaving> leaving = const [],
  Map<String, SelectorExit> selectorExits = const {},
}) {
  final decoded = decodeJsonObject(config.nativeConfig);
  if (decoded == null) return encodeXrayClient(config);

  // Chained first, so the policy and counters see the exit as outbound zero.
  final linked = withChainedEntry(withBalancerInTunnel(decoded), exitDocuments);
  final chained = door == null ? linked : withChainDoor(linked, door);
  final dialled = withNamedTunnel(
    withCurrentOutbounds(
      withBrowserFingerprint(
        cutHandshake
            ? withHandshakeCut(chained, onDesktop: onDesktop)
            : chained,
      ),
    ),
  );

  final session = encodeXrayClient(
    XrayClientConfig(
      nativeConfig: jsonEncode(
        withTrafficCounters(
          _withLeaving(
            applyPolicyToXrayDocument(
              dialled,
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
            leaving,
          ),
        ),
      ),
      localPort: config.localPort,
      clientId: config.clientId,
    ),
  );
  session[ConfigKeys.tunnelOutbounds] = xrayTunnelOf(dialled).outbounds;
  return session;
}

bool _balances(String? nativeConfig) {
  final document = decodeJsonObject(nativeConfig ?? '');
  return document != null && xrayBalancerTagOf(document) != null;
}

/// A pick whose server is gone or has no [selectorOutboundOf] is left out.
Map<String, SelectorExit> _selectorExitsOf(
  Map<String, SelectorPick> picks,
  Iterable<Server> servers,
  DateTime? now,
) {
  SelectorThrough? through(String id) {
    final server = servers.withId(id);
    final outbound = selectorOutboundOf(server);
    return server == null || outbound == null
        ? null
        : SelectorThrough(
            outbound,
            namesOnDevice: now != null && server.namesOnDeviceAt(now),
          );
  }

  SelectorExit? exitOf(SelectorPick pick) => switch (pick) {
    SelectorPickDirect() => const SelectorDirect(),
    SelectorPickBlock() => const SelectorBlock(),
    SelectorPickServer(:final serverId) => through(serverId),
    SelectorPickBalance(:final serverIds, :final probeUrl) => switch ([
      for (final serverId in serverIds) ?through(serverId),
    ]) {
      final members when members.isNotEmpty => SelectorBalanced(
        members,
        probeUrl: probeUrl,
      ),
      _ => null,
    },
  };

  return {
    for (final MapEntry(key: id, value: pick) in picks.entries)
      id: ?exitOf(pick),
  };
}

/// Null for every way the pair goes stale, as the session must not be raised
/// through the entry alone.
Map<String, Object?>? _chainExitDocument(
  MultihopExit exit,
  Iterable<Server> servers,
) {
  final config = servers
      .withId(exit.serverId)
      ?.tunnelContainerNamed(exit.container)
      ?.protocolConfig;
  if (config is! XrayProtocolConfig) return null;
  return xrayDocumentOf(config);
}

typedef _ChainHop = ({
  ChainStay stay,
  Server server,
  ContainerConfig container,
  ProtocolConfig config,
});

/// XRay and the WireGuard family chain in any pairing, nothing else does.
_ChainHop? _hopOf(
  ClientEntry hop,
  Iterable<Server> servers,
  ProtocolConfig exit,
) {
  final server = servers.withId(hop.serverId);
  final container = server?.tunnelContainerNamed(hop.container);
  if (server == null || container == null) return null;
  final config = container.protocolConfig;
  return config.isConnectable && _chains(config) && _chains(exit)
      ? (stay: hop.stay, server: server, container: container, config: config)
      : null;
}

/// Ranges an XRay session sends out from a server before its own: by the tag of
/// an outbound of the document, or through the [door] of a server outside it.
typedef _Leaving = ({String tag, ChainDoor? door, List<String> ranges});

List<_Leaving> _leavingBefore(
  ProtocolConfig exit, {
  required List<_ChainHop> before,
  required List<_ChainHop> joined,
}) {
  final chain = [...before, ...joined];
  return [
    for (final (index, hop) in chain.indexed)
      if (!hop.stay.isEmpty)
        (
          tag: index < before.length
              ? 'chain-stay~${index + 1}'
              : chainedXrayTag(index - before.length),
          door: index < before.length
              ? ChainDoor.between(
                  _secretOf(hop.config),
                  _secretOf(chain.elementAtOrNull(index + 1)?.config ?? exit),
                )
              : null,
          ranges: unpackRanges(hop.stay.packedRanges),
        ),
  ];
}

Map<String, Object?> _withLeaving(
  Map<String, Object?> document,
  List<_Leaving> leaving,
) => withRangesLeavingBy(
  withServerDoors(document, {
    for (final each in leaving)
      if (each.door case final ChainDoor door) each.tag: door,
  }),
  {for (final each in leaving) each.tag: each.ranges},
);

/// The XRay servers [hops] end with.
List<_ChainHop> _xrayRunEnding(List<_ChainHop> hops) => hops.sublist(
  hops.lastIndexWhere((hop) => hop.config is! XrayProtocolConfig) + 1,
);

/// The door between [entry] and the server after it, null within one family.
ChainDoor? _doorBetween(ProtocolConfig? entry, ProtocolConfig next) =>
    entry == null ||
        (entry is XrayProtocolConfig) == (next is XrayProtocolConfig)
    ? null
    : ChainDoor.between(_secretOf(entry), _secretOf(next));

bool _chains(ProtocolConfig config) => _familyOf(config) != null;

ChainFamily? _familyOf(ProtocolConfig config) => switch (config) {
  XrayProtocolConfig() => ChainFamily.xray,
  AwgProtocolConfig() || WireGuardProtocolConfig() => ChainFamily.wireGuard,
  _ => null,
};

/// What only this device and the server know of a config: the door is named
/// after it.
String _secretOf(ProtocolConfig config) => switch (config) {
  XrayProtocolConfig(:final clientConfig) =>
    clientConfig?.clientId ?? clientConfig?.nativeConfig ?? '',
  AwgProtocolConfig(:final client) || WireGuardProtocolConfig(:final client) =>
    readString(client, ConfigKeys.clientPrivKey) ?? '',
  _ => '',
};

/// The last of [hops] as the engine reads it under `clientEntry`, the ones
/// before it nested under the same key. XRay ones in a row are one document,
/// whose only inbound is the door [next] goes through.
Map<String, Object?>? _clientEntryBlock(
  List<_ChainHop> hops,
  List<String> resolvers, {
  required ProtocolConfig next,
  bool underXray = false,
}) {
  final nearest = hops.lastOrNull;
  final protocol = nearest?.container.container?.protocol;
  if (nearest == null || protocol == null) return null;
  final door = _doorBetween(nearest.config, next);

  if (nearest.config is XrayProtocolConfig) {
    final run = _xrayRunEnding(hops);
    final before = hops.sublist(0, hops.length - run.length);
    final documents = [
      for (final hop in run)
        if (hop.config case final XrayProtocolConfig config)
          ?xrayDocumentOf(config),
    ];
    if (door == null || documents.length != run.length) return null;
    final lower = _doorBetween(before.lastOrNull?.config, run.first.config);
    final linked = withChainedEntry(documents.first, documents.sublist(1));
    final document = lower == null ? linked : withChainDoor(linked, lower);
    return <String, Object?>{
      ConfigKeys.protocol: protocol.wireName,
      protocol.configDataKey: <String, Object?>{
        'config': jsonEncode(xrayEntryDocument(document, door)),
      },
      ConfigKeys.hostName: _dialledHost(
        run.first.server,
        run.first.container,
        run.first.config,
      ),
      'door': door.toJson(),
      ConfigKeys.clientEntry: ?_clientEntryBlock(
        before,
        resolvers,
        next: run.first.config,
      ),
    };
  }

  final data = switch (nearest.config) {
    final AwgProtocolConfig entry => _wireGuardClientData(
      entry.client,
      null,
      null,
      obfuscated: true,
    ),
    final WireGuardProtocolConfig entry => _wireGuardClientData(
      entry.client,
      null,
      null,
      obfuscated: _carriesObfuscation(entry.client),
    ),
    _ => null,
  };
  if (data == null) return null;
  return <String, Object?>{
    ConfigKeys.protocol: protocol.wireName,
    protocol.configDataKey: data,
    ConfigKeys.hostName: nearest.server.hostName,
    ConfigKeys.dns1: resolvers.first,
    ConfigKeys.dns2: resolvers.last,
    'door':
        ?(door ??
                (underXray && !nearest.stay.isEmpty
                    ? ChainDoor.between(
                        _secretOf(nearest.config),
                        _secretOf(next),
                      )
                    : null))
            ?.toJson(),
    if (!underXray && !nearest.stay.isEmpty)
      MultihopKeys.stayRanges: nearest.stay.packedRanges,
    ConfigKeys.clientEntry: ?_clientEntryBlock(
      hops.sublist(0, hops.length - 1),
      resolvers,
      next: nearest.config,
      underXray: underXray,
    ),
  };
}

/// A null [mtu] drops the key, so each tunnel measures its own path. The
/// obfuscation flag is written for every config, as both tunnels read it. A
/// size below [minimumMtuIpv6] is raised to it while the address carries IPv6.
Map<String, Object?> _wireGuardClientData(
  Map<String, Object?> client,
  int? mtu,
  int? endpointPort, {
  required bool obfuscated,
}) {
  final data = Map<String, Object?>.of(client);
  if (endpointPort != null) data[ConfigKeys.port] = endpointPort;
  if (mtu == null) {
    data.remove(ConfigKeys.mtu);
  } else {
    final floor = minimumMtuFor(
      carriesIpv6: carriesIpv6Address(readString(client, ConfigKeys.clientIp)),
    );
    data[ConfigKeys.mtu] = '${math.max(mtu, floor)}';
  }
  data[ConfigKeys.isObfuscationEnabled] = obfuscated;
  // Without a keepalive a session routing only listed sites never handshakes.
  if (_keepsNoAlive(readString(client, ConfigKeys.persistentKeepAlive))) {
    data[ConfigKeys.persistentKeepAlive] = ProtocolDefaults.persistentKeepAlive;
  }
  return data;
}

bool _keepsNoAlive(String? keepAlive) => switch (keepAlive?.trim()) {
  null || '' || '0' || 'off' => true,
  _ => false,
};

/// An entrance of the XRay container as a config of its own, null where it
/// has none.
XrayProtocolConfig? _xrayEntranceOf(
  ProtocolConfig config,
  XrayEntrance entrance,
) {
  if (config is! XrayProtocolConfig) return null;
  final through = config.clientConfig?.through(entrance);
  if (through == null) return null;
  return XrayProtocolConfig(
    server: config.server,
    client: config.client,
    protocolName: config.protocolName,
    clientConfig: through,
  );
}

/// [config] connecting through [first] before the rest, saved at once as the
/// server never reads it.
XrayProtocolConfig? xrayConfigWithFirstEntrance(
  XrayProtocolConfig config,
  XrayEntrance first,
) {
  final client = config.clientConfig;
  if (client == null) return null;
  return XrayProtocolConfig(
    server: config.server,
    client: <String, Object?>{
      for (final entry in config.client.entries)
        if (entry.key != ConfigKeys.firstEntrance) entry.key: entry.value,
      if (first != XrayEntrance.main) ConfigKeys.firstEntrance: first.name,
    },
    protocolName: config.protocolName,
    clientConfig: client.copyWith(first: first),
  );
}
