import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/profile_policy.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';

void main() {
  group('the policy a server runs under', () {
    final standard = TrafficPolicy(
      killSwitch: KillSwitchMode.strict,
      blockedAppPackages: const ['com.example.game'],
      blockedAppPaths: const [r'C:\Games\game.exe'],
      primaryDns: '1.1.1.1',
      appPackages: const ['org.mozilla.firefox'],
    );

    test('the standard settings stand where no profile is given', () {
      expect(policyUnder(standard, null), same(standard));
    });

    test('a profile replaces its own sections and keeps the device', () {
      const profile = SettingsProfile(
        id: 'p1',
        name: 'Work',
        dns: SessionDns(primaryDns: '10.0.0.53'),
      );

      final policy = policyUnder(standard, profile);

      expect(policy.primaryDns, '10.0.0.53');
      expect(policy.appPackages, ['org.mozilla.firefox']);
      expect(policy.killSwitch, KillSwitchMode.strict);
      expect(policy.blockedAppPackages, ['com.example.game']);
    });

    test('an app the device blocks leaves the profile\'s list', () {
      const profile = SettingsProfile(
        id: 'p1',
        name: 'Work',
        apps: SessionApps(
          appsEnabled: true,
          appPackages: ['com.example.game', 'com.example.bank'],
          appPaths: [r'c:\games\GAME.exe', r'C:\Bank\bank.exe'],
        ),
      );

      final policy = policyUnder(standard, profile);

      expect(policy.appPackages, ['com.example.bank']);
      expect(policy.appPaths, [r'C:\Bank\bank.exe']);
    });
  });

  group('the profile of a session', () {
    const profiles = SettingsProfiles(
      profiles: [
        SettingsProfile(id: 'entry', name: 'Entry'),
        SettingsProfile(id: 'exit', name: 'Exit'),
        SettingsProfile(id: 'folder', name: 'Folder'),
      ],
      servers: {'a': 'entry', 'b': 'exit'},
      groups: {'g1': 'folder'},
    );
    const catalog = ServerCatalog([
      ServerEntry('a'),
      ServerEntry('b'),
      GroupEntry(ServerGroup(id: 'g1', name: 'Work', serverIds: ['c'])),
    ]);

    Server chained(String? exitId) => Server(
      id: 'a',
      name: 'Entry',
      hostName: '203.0.113.1',
      containers: [
        ContainerConfig(
          containerName: 'amnezia-awg',
          protocolConfig: const OpaqueProtocolConfig(
            server: {},
            client: {},
            protocolName: 'awg',
          ),
          multihopExit: exitId == null
              ? null
              : MultihopExit(serverId: exitId, container: 'amnezia-awg'),
        ),
      ],
      defaultContainerName: 'amnezia-awg',
    );

    test('a chain on the entry runs under the exit\'s profile', () {
      expect(sessionProfile(profiles, catalog, chained('b'))?.id, 'exit');
    });

    test('an exit no longer listed leaves the entry\'s', () {
      expect(sessionProfile(profiles, catalog, chained('gone'))?.id, 'entry');
    });

    test('a server in a folder takes the folder\'s', () {
      final inFolder = Server(
        id: 'c',
        name: 'Office',
        hostName: '203.0.113.3',
        containers: const [],
      );

      expect(sessionProfile(profiles, catalog, inFolder)?.id, 'folder');
    });
  });
}
