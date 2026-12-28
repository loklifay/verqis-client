import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/commands.dart';
import 'package:verqis_client/cli/l10n/cli_strings.g.dart';
import 'package:verqis_client/cli/workspace.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/file_paths.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/network/trusted_networks_repository.dart';
import 'package:verqis_client/data/settings/mcp_access_repository.dart';
import 'package:verqis_client/data/settings/preferences_document.dart';
import 'package:verqis_client/data/settings/proxy_repository.dart';
import 'package:verqis_client/data/subscription/provider_rules_repository.dart';
import 'package:verqis_client/data/share/issued_configs.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/storage/servers_repository.dart';
import 'package:verqis_client/data/settings/settings_profiles_repository.dart';
import 'package:verqis_client/data/traffic/traffic_repository.dart';
import 'package:verqis_client/domain/server/server.dart';

import '../data/config/config_fixtures.dart';
import '../data/desktop/fake_renderer_choice.dart';
import '../data/desktop/fake_service.dart';
import '../data/ssh/fake_ssh_session.dart';
import '../data/storage/in_memory_secure_store.dart';

/// Two servers, `Home` active and `Office` beside it.
Map<String, Object?> twoServers() => <String, Object?>{
  StorageKeys.serversList: <Object?>[
    amneziaServerJson(name: 'Home')..[storedServerIdKey] = 'home',
    amneziaServerJson(name: 'Office')..[storedServerIdKey] = 'office',
  ],
  StorageKeys.defaultServerId: 'home',
};

/// The settings document of the window, counting how often it is read.
final class CountedPreferences extends Fake implements File {
  int reads = 0;

  @override
  bool existsSync() => true;

  @override
  String readAsStringSync({Encoding encoding = utf8}) {
    reads += 1;
    return '{}';
  }
}

final class FakeSshServer {
  final FakeSshSession session = FakeSshSession();

  AppFailure? refusal;

  int opened = 0;

  Future<SshSession> connect({
    required String hostName,
    required ServerCredentials credentials,
    HostKeyCheck? checkHostKey,
  }) async {
    if (refusal case final AppFailure failure) throw failure;
    opened += 1;
    return session;
  }
}

final class CliFixture {
  CliFixture._({
    required this.service,
    required this.serverStore,
    required this.directory,
    required this.ssh,
    required this.renderer,
    required this.mcpStore,
    required this.trafficStore,
    required this.profilesStore,
    required this.networkStore,
    required this.proxyStore,
    required this.issuedStore,
    required this.acceptedRulesStore,
    required this.receivedRulesStore,
    required this.workspace,
  });

  /// [handover] is where an issued access is written, the temporary directory
  /// unless named.
  factory CliFixture({
    Map<String, Object?>? servers,
    Directory? handover,
    File? preferences,
  }) {
    final service = FakeService();
    final serverStore = InMemorySecureStore(entries: servers ?? twoServers());
    final directory = Directory.systemTemp.createTempSync('verqis-cli');
    final ssh = FakeSshServer();
    final renderer = InMemoryRendererChoice();
    final mcpStore = InMemorySecureStore();
    final trafficStore = InMemorySecureStore();
    final profilesStore = InMemorySecureStore();
    final networkStore = InMemorySecureStore();
    final proxyStore = InMemorySecureStore();
    final issuedStore = InMemorySecureStore();
    final acceptedRulesStore = InMemorySecureStore();
    final receivedRulesStore = InMemorySecureStore();
    return CliFixture._(
      service: service,
      serverStore: serverStore,
      directory: directory,
      ssh: ssh,
      renderer: renderer,
      mcpStore: mcpStore,
      trafficStore: trafficStore,
      profilesStore: profilesStore,
      networkStore: networkStore,
      proxyStore: proxyStore,
      issuedStore: issuedStore,
      acceptedRulesStore: acceptedRulesStore,
      receivedRulesStore: receivedRulesStore,
      workspace: CliWorkspace(
        directory: directory,
        servers: ServersRepository(serverStore),
        traffic: TrafficRepository(trafficStore),
        profiles: SettingsProfilesRepository(profilesStore),
        networks: TrustedNetworksRepository(networkStore),
        preferences: preferences == null
            ? PreferencesDocument.inside(directory)
            : PreferencesDocument(preferences),
        openService: () => ServiceClient(service.connect),
        knownHosts: KnownHostsRepository(InMemorySecureStore()),
        issued: IssuedConfigsRepository(issuedStore),
        proxy: ProxyRepository(proxyStore),
        mcp: McpAccessRepository(mcpStore),
        providerRules: ProviderRulesRepository(
          accepted: acceptedRulesStore,
          received: receivedRulesStore,
        ),
        connectSsh: ssh.connect,
        handoverDirectory: handover ?? directory,
        window: File(pathIn(directory.path, 'verqis_client.exe')),
        renderer: renderer,
      ),
    );
  }

  final FakeService service;
  final InMemorySecureStore serverStore;
  final Directory directory;
  final FakeSshServer ssh;
  final InMemoryRendererChoice renderer;
  final InMemorySecureStore mcpStore;
  final InMemorySecureStore trafficStore;
  final InMemorySecureStore profilesStore;
  final InMemorySecureStore networkStore;
  final InMemorySecureStore proxyStore;
  final InMemorySecureStore issuedStore;
  final InMemorySecureStore acceptedRulesStore;
  final InMemorySecureStore receivedRulesStore;
  final CliWorkspace workspace;

  CliCommands commands([String language = 'en', Duration? settles]) =>
      settles == null
      ? CliCommands(workspace, CliStrings.of(language))
      : CliCommands(workspace, CliStrings.of(language), settles: settles);

  Future<void> close() async {
    await workspace.close();
    directory.deleteSync(recursive: true);
  }
}
