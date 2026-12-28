import 'dart:ffi';
import 'dart:io';

import '../app/version.dart';
import '../core/errors.dart';
import '../core/logging/app_logger.dart';
import '../core/logging/redaction.dart';
import '../core/result.dart';
import '../data/config/multihop_codec.dart';
import '../data/desktop/leak_probe.dart';
import '../data/desktop/service_protocol.dart';
import '../data/desktop/system_proxy.dart';
import '../data/diagnostics/diagnostics_collector.dart';
import '../data/diagnostics/install_logs.dart';
import '../data/diagnostics/network_check.dart';
import '../data/diagnostics/network_check_runner.dart';
import '../data/diagnostics/platform_half.dart';
import '../data/geo/geo_store.dart';
import '../data/install/dns_configurator.dart';
import '../data/settings/preference_reader.dart';
import '../data/settings/session_preferences.dart';
import '../data/platform/host_capabilities.dart' as capabilities;
import '../data/storage/servers_repository.dart';
import '../data/traffic/dpi_engine_status.dart';
import '../data/traffic/name_probe.dart';
import '../data/traffic/profile_policy.dart';
import '../data/traffic/route_explainer.dart';
import '../data/traffic/tunnel_exit.dart';
import '../data/tunnel/desktop_tunnel_channel.dart';
import '../data/tunnel/tunnel_channel.dart';
import '../data/tunnel/tunnel_config_codec.dart';
import '../domain/connection/connection_state.dart';
import '../domain/connection/ipv6_mode.dart';
import '../domain/protocol/vpn_protocol.dart';
import '../domain/server/server.dart';
import '../domain/settings/settings_profile.dart';
import '../domain/traffic/provider_rules.dart';
import '../domain/traffic/traffic_policy.dart';
import '../domain/traffic/traffic_rule.dart';
import 'commands.dart';

const AppLogger _logger = AppLogger('diagnostics');

/// The window's checks, read from the documents and the service, not from
/// providers. What both sides compute is shared, only the reading differs.
final class ConsoleDiagnostics {
  ConsoleDiagnostics(this.commands);

  final CliCommands commands;

  Future<NetworkCheck> networkCheck(RouteTarget? target) =>
      _withChannel((channel) async {
        final state = await _state();
        final proxy = state.proxyPort;
        final session = state.status.session;
        return runNetworkCheck(
          NetworkCheckSources(
            connected: state.connected,
            policy: state.effective,
            proxyMode: proxy != null,
            server: state.active,
            ipv6Past: switch (session?.ipv6) {
              final Ipv6Mode mode => mode == Ipv6Mode.bypass,
              null => null,
            },
            routerKeepsStun: false,
            sample: () async => state.connected
                ? await commands.sample() ?? const TunnelStatistics()
                : const TunnelStatistics(),
            chained: switch (state.active?.defaultContainer) {
              final ContainerConfig container => chainExitOf(container) != null,
              null => false,
            },
            window: storedHandshakeThreshold(state.preferences).value,
            exitProbe: (server) => probeTunnelExit(
              server,
              withSession: commands.workspace.withServerSession,
              channel: channel,
            ),
            nameProbe: namesResolve,
            systemProxy: Platform.isWindows ? checkSystemProxy : null,
            proxyPort: proxy,
            explain: (target) =>
                RouteExplainer(channel).explain(target, state.effective),
            amneziaDns: switch (session?.resolver) {
              (address: AmneziaDns.address, transport: _, systemDns: false) =>
                AmneziaDnsAsker.through(channel),
              null when state.expectsAmneziaDns => AmneziaDnsAsker.unasked(),
              _ => null,
            },
            udp: state.runsOnXray
                ? UdpAsker(
                    resolvers: [?session?.resolver?.address],
                    ask: channel.probeResolver,
                  )
                : null,
            killSwitch: switch (platformLeakProbe()) {
              final LeakProbe probe => KillSwitchAsker(
                server: state.status.entry,
                subnet: state.status.currentNetwork?.fingerprint.subnet,
                probe: probe,
              ),
              null => null,
            },
          ),
          now: DateTime.now(),
          target: target,
        );
      });

  /// Null without a tunnel: no engine is there to ask.
  Future<RouteReport?> explain(RouteTarget target) =>
      _withChannel((channel) async {
        final state = await _state();
        if (!state.connected) return null;
        return RouteExplainer(channel).explain(target, state.effective);
      });

  /// Every line through the redaction seam: the reader is a model's provider,
  /// not the person at the screen.
  Future<String> snapshot() => _withChannel((channel) async {
    final state = await _state();
    final preferences = state.preferences;
    final now = DateTime.now();
    final logging = storedLoggingInForce(preferences, now: now);
    final native = await readPlatformHalf(channel, logging: logging);
    final snapshot = buildDiagnostics(
      DiagnosticsInput(
        collectedAt: now,
        appVersion: appVersion,
        appAbi: '${Abi.current()}',
        system:
            '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
        locale: storedLanguage(preferences).languageCode ?? Platform.localeName,
        platform: native.platform,
        platformAbsence: 'the service did not answer',
        policy: state.policy,
        servers: state.servers,
        activeServer: state.active,
        onDesktop: true,
        loggingEnabled: logging,
        loggingSince: storedLoggingSince(preferences),
        appLog: AppLogger.recent.join('\n'),
        platformLogs: native.logs,
        unexpectedFailures: AppLogger.unexpected,
        unexpectedFailureCount: AppLogger.unexpectedCount,
        requestedMtu: state.network.mtu,
        bypassLocalNetwork: storedLocalNetworkBypass(preferences),
        ipv6: state.network.ipv6,
        dualPath: storedDualPath(preferences),
        reconnectOnNetworkChange: storedReconnect(preferences),
        threshold: storedHandshakeThreshold(preferences),
        chainExit: switch (state.active?.defaultContainer) {
          final ContainerConfig container => chainExitOf(container),
          null => null,
        },
        geoTables: await GeoTablesStore(
          () async => commands.workspace.directory,
        ).read(),
        dpi: DpiDiagnostics(
          enabled: storedDpiBypassEnabled(preferences),
          strategy: storedDpiStrategy(preferences),
          bypassEverything: storedBypassEverything(preferences),
          services: storedDpiServices(preferences),
          telegramRelay: storedDpiTelegramRelay(preferences),
          autoLearn: storedDpiAutoLearn(preferences),
          learnedNames: storedDpiAutoNames(preferences).length,
          climb: storedDpiAutoStrategy(preferences),
          manualNames: storedDpiManualNames(preferences).length,
          engine: await _dpiEngine(),
          engineArguments: storedDpiEngineArguments(preferences).length,
        ),
        manualInstalls: Platform.isWindows ? await readManualInstalls() : null,
        sample: state.sample,
      ),
    );
    return [for (final line in snapshot.text.split('\n')) redactSensitive(line)]
        .join('\n');
  });

  Future<T> _withChannel<T>(
    Future<T> Function(DesktopTunnelChannel channel) work,
  ) async {
    final channel = DesktopTunnelChannel(commands.workspace.service);
    try {
      return await work(channel);
    } finally {
      await channel.dispose();
    }
  }

  Future<_ConsoleState> _state() async {
    final workspace = commands.workspace;
    final status = await commands.tunnelStatus();
    final connected = status.status == ConnectionStatus.connected;
    final servers = switch (await workspace.loadServers()) {
      Success(:final value) => value,
      Failure() => null,
    };
    final active = _sessionServer(servers, status.session);
    final preferences = MapPreferences(workspace.preferences.read());
    final profile = active == null || servers == null
        ? null
        : sessionProfile(await _profiles(preferences), servers.catalog, active);
    final policy = policyUnder(switch (await workspace.traffic.load()) {
      Success(:final value) => value,
      Failure() => TrafficPolicy.empty,
    }, profile);
    final network = SessionNetwork(
      ipv6: storedIpv6Mode(preferences),
      mtu: storedMtu(preferences),
    );
    final group = active == null ? null : servers?.catalog.groupOf(active.id);
    final provider = switch (await workspace.providerRules.load()) {
      Success(:final value) when active != null => ruleSetsInForce(
        value,
        serverId: active.id,
        groupId: group?.id,
      ),
      _ => const <TrafficRule>[],
    };
    return _ConsoleState(
      connected: connected,
      servers: servers?.servers ?? const [],
      active: active,
      policy: policy,
      network: profile?.overNetwork(network) ?? network,
      effective: rulesInEffect(
        policy,
        server: active,
        flowConditions: storedRuleFlowConditions(preferences),
        providerRules: provider,
        onDesktop: true,
        routesNames: capabilities.nameRoutingSupported,
      ),
      proxyPort: connected ? status.proxy.port : null,
      preferences: preferences,
      sample: connected
          ? await commands.sample() ?? const TunnelStatistics()
          : const TunnelStatistics(),
      status: status,
    );
  }

  /// The server of the [session] that is up, with the container it raised: the
  /// service moves a session without the window that saved the choice. The saved
  /// choice only where the service names no server.
  static Server? _sessionServer(
    ServersSnapshot? servers,
    RunningSession? session,
  ) {
    final id = session?.serverId ?? servers?.activeServerId;
    final server = servers?.servers
        .where((server) => server.id == id)
        .firstOrNull;
    return switch (session?.container) {
      final String container => server?.withDefaultContainer(container),
      null => server,
    };
  }

  Future<SettingsProfiles> _profiles(PreferenceReader preferences) async {
    if (!storedProfilesEnabled(preferences)) return SettingsProfiles.empty;
    switch (await commands.workspace.profiles.load()) {
      case Success(:final value):
        return value;
      case Failure(:final failure):
        _logger.failure('The settings profiles were not read', failure);
        return SettingsProfiles.empty;
    }
  }

  Future<DpiEngineStatus> _dpiEngine() async {
    try {
      return DpiEngineStatus.fromJson(
        await commands.workspace.service.call(ServiceProtocol.methodDpiStatus),
      );
    } on AppFailure catch (failure) {
      _logger.failure('The service did not say what it holds', failure);
      return DpiEngineStatus.unknown;
    }
  }
}

final class _ConsoleState {
  const _ConsoleState({
    required this.connected,
    required this.servers,
    required this.active,
    required this.policy,
    required this.network,
    required this.effective,
    required this.proxyPort,
    required this.preferences,
    required this.sample,
    required this.status,
  });

  final bool connected;
  final List<Server> servers;

  /// The server of the session that is up, the saved choice without one.
  final Server? active;

  /// The device's own rules under the server's profile, as the snapshot names
  /// them.
  final TrafficPolicy policy;
  final SessionNetwork network;

  /// With the key's rules laid over, as the session routes.
  final TrafficPolicy effective;

  /// The port of the session that is up, not the one saved for the next.
  final int? proxyPort;
  final PreferenceReader preferences;
  final TunnelStatistics sample;
  final TunnelStatus status;

  bool get runsOnXray => switch (status.session?.protocol) {
    final VpnProtocol protocol => protocol.runsOnXray,
    null => active?.defaultContainer?.container?.protocol.runsOnXray ?? false,
  };

  /// By the documents, for a session that names no resolver.
  bool get expectsAmneziaDns =>
      effectiveResolver(active, effective).source == ResolverSource.amneziaDns;
}
