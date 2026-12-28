import 'dart:io';

import '../core/errors.dart';
import '../core/result.dart';
import '../data/desktop/service_client.dart';
import '../data/desktop/service_protocol.dart';
import '../data/desktop/renderer_choice.dart';
import '../data/network/trusted_networks_repository.dart';
import '../data/platform/host_capabilities.dart' as capabilities;
import '../data/settings/preference_reader.dart';
import '../data/settings/mcp_access_repository.dart';
import '../data/settings/proxy_repository.dart';
import '../data/subscription/provider_rules_repository.dart';
import '../data/settings/preferences_document.dart';
import '../data/settings/session_preferences.dart';
import '../data/share/issued_configs.dart';
import '../data/ssh/dart_ssh_session.dart';
import '../data/ssh/known_hosts.dart';
import '../data/ssh/ssh_session.dart';
import '../data/storage/dpapi_secret_key_store.dart';
import '../data/storage/encrypted_file_store.dart';
import '../data/storage/libsecret_key_store.dart';
import '../data/storage/linux_support_directory.dart';
import '../data/storage/secure_store.dart';
import '../data/storage/servers_repository.dart';
import '../data/storage/storage_documents.dart';
import '../data/geo/geo_service_tables.dart';
import '../data/geo/geo_store.dart';
import '../data/geo/geo_tables.dart';
import '../data/geo/provider_geo_store.dart';
import '../data/install/second_entrance.dart';
import '../data/storage/windows_support_directory.dart';
import '../data/settings/preference_keys.dart';
import '../data/traffic/kill_switch_pair.dart';
import '../data/traffic/dpi_engine_status.dart';
import '../data/traffic/profile_policy.dart';
import '../data/traffic/resolver_sets.dart';
import '../data/traffic/rule_list_store.dart';
import '../data/traffic/split_driver_status.dart';
import '../data/settings/settings_profiles_repository.dart';
import '../domain/settings/settings_profile.dart';
import '../data/traffic/traffic_repository.dart';
import '../data/tunnel/tunnel_session.dart';
import '../domain/network/trusted_network.dart';
import '../domain/server/server.dart';
import '../domain/settings/proxy_profile.dart';
import '../domain/traffic/traffic_policy.dart';
import '../domain/traffic/traffic_rule.dart';
import '../core/file_paths.dart';

/// What a session raised from the console carries besides its server.
typedef CliSession = ({
  TunnelSessionSettings settings,
  SettingsProfiles profiles,
  List<NetworkServerRule> networkServers,
});

typedef SshConnect = Future<SshSession> Function({
  required String hostName,
  required ServerCredentials credentials,
  HostKeyCheck? checkHostKey,
});

/// The window's documents and service, opened once without Riverpod.
final class CliWorkspace {
  CliWorkspace({
    required this.directory,
    required this.servers,
    required this.traffic,
    required this.profiles,
    required this.networks,
    required this.preferences,
    required this._openService,
    required this.knownHosts,
    required this.issued,
    required this.proxy,
    required this.mcp,
    required this.providerRules,
    required this.connectSsh,
    required this.handoverDirectory,
    required this.window,
    this.renderer = const RegistryRendererChoice(),
  });

  /// Resolves the directory itself, since `path_provider` is a plugin.
  factory CliWorkspace.open() {
    final directory = Platform.isWindows
        ? windowsSupportDirectory()
        : linuxSupportDirectory();
    final SecretKeyStore key = Platform.isWindows
        ? DpapiSecretKeyStore(directory)
        : LibsecretKeyStore(directory);
    EncryptedFileStore store(String name) =>
        EncryptedFileStore(key, File(pathIn(directory.path, name)));
    final preferences = PreferencesDocument.inside(directory)..migrate();
    return CliWorkspace(
      directory: directory,
      servers: ServersRepository(store(EncryptedDocument.servers.fileName)),
      traffic: TrafficRepository(
        store(EncryptedDocument.trafficPolicy.fileName),
      ),
      profiles: SettingsProfilesRepository(
        store(EncryptedDocument.settingsProfiles.fileName),
      ),
      networks: TrustedNetworksRepository(
        store(EncryptedDocument.trustedNetworks.fileName),
      ),
      preferences: preferences,
      openService: ServiceClient.new,
      knownHosts: KnownHostsRepository(
        store(EncryptedDocument.knownHosts.fileName),
      ),
      issued: IssuedConfigsRepository(
        store(EncryptedDocument.issuedConfigs.fileName),
      ),
      proxy: ProxyRepository(store(EncryptedDocument.proxyProfile.fileName)),
      mcp: McpAccessRepository(store(EncryptedDocument.mcpAccess.fileName)),
      providerRules: ProviderRulesRepository(
        accepted: store(EncryptedDocument.providerRules.fileName),
        received: store(EncryptedDocument.receivedProviderRules.fileName),
      ),
      connectSsh: ({required hostName, required credentials, checkHostKey}) =>
          DartSshSession.connect(
            hostName: hostName,
            credentials: credentials,
            checkHostKey: checkHostKey,
            asOpenSsh: storedSshAsOpenSsh(MapPreferences(preferences.read())),
          ),
      handoverDirectory: Directory.current,
      window: inApplicationFolder(
        Platform.isWindows ? 'verqis_client.exe' : 'verqis_client',
      ),
    );
  }

  final Directory directory;
  final ServersRepository servers;
  final TrafficRepository traffic;
  final SettingsProfilesRepository profiles;
  final TrustedNetworksRepository networks;
  final PreferencesDocument preferences;
  final KnownHostsRepository knownHosts;
  final IssuedConfigsRepository issued;
  final ProxyRepository proxy;
  final McpAccessRepository mcp;

  /// What the window accepted acts on a session raised here too.
  final ProviderRulesRepository providerRules;
  final SshConnect connectSsh;
  final RendererChoice renderer;

  /// Where an access issued from the console is written.
  final Directory handoverDirectory;

  /// The executable `gui` starts.
  final File window;

  final ServiceClient Function() _openService;
  ServiceClient? _service;

  /// Lazy: a client connects on construction, which `help` must not do.
  ServiceClient get service => _service ??= _openService();

  /// The driver state is asked of the service, as the window does. A document
  /// that would not open fails the session: an empty policy or a proxy read
  /// as off raises a different tunnel from the one the window would.
  Future<Result<CliSession>> session() async {
    final TrafficPolicy policy;
    switch (await traffic.load()) {
      case Success(:final value):
        policy = value;
      case Failure(:final failure):
        return Result.failure(failure);
    }
    final NetworkRules networkRules;
    switch (await networks.loadAll()) {
      case Success(:final value):
        networkRules = value;
      case Failure(:final failure):
        return Result.failure(failure);
    }
    var settingsProfiles = SettingsProfiles.empty;
    if (storedProfilesEnabled(MapPreferences(preferences.read()))) {
      switch (await profiles.load()) {
        case Success(:final value):
          settingsProfiles = value;
        case Failure(:final failure):
          return Result.failure(failure);
      }
    }
    final ProxyProfile profile;
    switch (await proxy.load()) {
      case Success(:final value):
        profile = value;
      case Failure(:final failure):
        return Result.failure(failure);
    }
    final geoStore = GeoTablesStore(() async => directory);
    final geoTables = await geoStore.read();
    final settings = TunnelSessionSettings.fromPreferences(
      MapPreferences(preferences.read()),
      now: DateTime.now(),
      policy: capabilities.onDesktopHost
          ? policy
          : policy.copyWith(killSwitch: KillSwitchMode.off),
      trustedNetworks: networkRules.trusted,
      proxy: profile,
      onDesktop: capabilities.onDesktopHost,
      routesNames: capabilities.nameRoutingSupported,
      networkRulesInService: capabilities.networkRulesInService,
      appEngineReady: (await askSplitDriver(service)).ready,
      dpiEngineReady: await _dpiEngineReady(),
      keepsRuleLists: await _keepsRuleLists(),
      // Asked after the calls above, which opened the connection that tells.
      matchesCategories: !service.answered || service.matchesCategories,
      resolverSets: await resolverSetsOf(
        [
          policy,
          for (final each in settingsProfiles.profiles)
            policyUnder(policy, each),
        ],
        lists: RuleListStore(() async => directory).read,
        categories: geoSiteReaderOf(
          geoStore,
          ProviderGeoTablesStore(() async => directory),
        ),
      ),
      // The console never cuts a table, that is the window's job.
      geoSetsReady: _geoSetsReady(geoTables, [
        ...policy.rules,
        for (final profile in settingsProfiles.profiles)
          ...?profile.rules?.rules,
      ]),
    );
    return Result.success((
      settings: settings,
      profiles: settingsProfiles,
      networkServers: networkRules.servers,
    ));
  }

  Future<Result<ServersSnapshot>> loadServers() => servers.load();

  /// The window's pair of changes, and the window told whatever came of it.
  Future<Result<void>> setKillSwitchAndLocalNetwork(
    KillSwitchMode mode, {
    required bool localNetwork,
  }) async {
    final KillSwitchMode modeBefore;
    switch (await traffic.load()) {
      case Success(:final value):
        modeBefore = value.killSwitch;
      case Failure(:final failure):
        return Result.failure(failure);
    }
    final result = await changeKillSwitchBesideLocalNetwork(
      localNetwork: localNetwork,
      localNetworkBefore: storedLocalNetworkBypass(
        MapPreferences(preferences.read()),
      ),
      changeMode: () => _setKillSwitch(mode),
      restoreMode: () => _setKillSwitch(modeBefore),
      setLocalNetwork: _setLocalNetwork,
    );
    await tellTheWindow();
    return result;
  }

  Future<Result<void>> _setKillSwitch(KillSwitchMode mode) async =>
      switch (await traffic.update(
        (policy) => policy.copyWith(killSwitch: mode),
      )) {
        Success() => const Result.success(null),
        Failure(:final failure) => Result.failure(failure),
      };

  Future<Result<void>> _setLocalNetwork({required bool enabled}) async =>
      preferences.update((entries) => entries[localNetworkKey] = enabled)
      ? const Result.success(null)
      : const Result.failure(StorageFailure(StorageFailureReason.writeFailed));

  Future<T> withServerSession<T>(
    Server server,
    Future<T> Function(SshSession session) work,
  ) async {
    final credentials = server.credentials;
    if (credentials == null) {
      throw const SshFailure(SshFailureReason.authentication);
    }
    SshSession? session;
    try {
      session = await connectSsh(
        hostName: server.hostName,
        credentials: credentials,
        checkHostKey: knownHosts,
      );
      await adoptSecondEntranceName(session, server);
      return await work(session);
    } finally {
      await session?.close();
    }
  }

  /// The window keeps documents in memory, and the service relays the reload.
  Future<void> tellTheWindow() async {
    try {
      await service.call(ServiceProtocol.methodReload);
    } on AppFailure {
      // No service means no window listening either.
    }
  }

  Future<void> close() async {
    await _service?.dispose();
  }

  /// Policy rules only. Key and document rules are the window's to cut for.
  static bool _geoSetsReady(
    GeoTablesManifest? tables,
    List<TrafficRule> rules,
  ) {
    if (tables == null) return false;
    for (final rule in rules) {
      if (rule.kind != RuleKind.geosite) continue;
      if (tables.sets.knowsCategory(rule.value) &&
          !tables.sets.carriesCategory(rule.value)) {
        return false;
      }
    }
    return true;
  }

  /// As the window asks: an older service has the lists left out of the config
  /// and the rules say why, unknown reads as yes.
  Future<bool> _keepsRuleLists() async {
    try {
      return await ServiceRuleLists(service).held() != null;
    } on AppFailure {
      return true;
    }
  }

  Future<bool> _dpiEngineReady() async {
    try {
      final answer = await service.call(ServiceProtocol.methodDpiStatus);
      return DpiEngineStatus.fromJson(answer).ready;
    } on Object {
      return false;
    }
  }
}
