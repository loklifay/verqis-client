import 'dart:convert';

import 'package:verqis_client/data/backup/backup_repository.dart';
import 'package:verqis_client/data/backup/compatible_backup.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/config/saved_xray_sets.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/xray_outbound_migration.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../config/config_fixtures.dart';

Map<String, Object?> _server(
  String id,
  Map<String, Object?> json, {
  Map<String, Object?> extra = const {},
}) => {...json, storedServerIdKey: id, ...extra};

/// What the original restores: the file parsed, the servers list unpacked.
Map<String, Object?> _read(CompatibleBackup backup) =>
    jsonDecode(backup.json ?? '{}') as Map<String, Object?>;

List<Map<String, Object?>> _serversOf(CompatibleBackup backup) {
  final text = _read(backup)[StorageKeys.serversList]! as String;
  return [
    for (final server in jsonDecode(text) as List<Object?>)
      server! as Map<String, Object?>,
  ];
}

void main() {
  group('a backup for the original', () {
    test('names each server by the id the original looks it up by', () {
      final backup = compatibleBackup({
        StorageKeys.serversList: [_server('server-1', amneziaServerJson())],
        StorageKeys.defaultServerId: 'server-1',
      });

      final server = _serversOf(backup).single;
      expect(server['storageServerId'], 'server-1');
      expect(server.containsKey(storedServerIdKey), isFalse);
      expect(_read(backup)[StorageKeys.defaultServerId], 'server-1');
    });

    test('counts the AWG sets it leaves out', () {
      final backup = compatibleBackup({
        StorageKeys.serversList: [_server('server-1', amneziaServerJson())],
        'Awg/savedSets': [
          {
            'name': 'home',
            'settings': {'Jc': '4'},
          },
        ],
      });

      expect(backup.awgSetsLeftOut, 1);
      expect(_read(backup).containsKey('Awg/savedSets'), isFalse);
    });

    test('keeps only the fields the original reads', () {
      final backup = compatibleBackup({
        StorageKeys.serversList: [
          _server(
            'server-1',
            amneziaAdminServerJson(),
            extra: {
              serverIconKey: 'Icons/abc',
              storedServerHiddenKey: true,
              storedPublicHostKey: 'vpn.example.org',
              'config_version': 2,
            },
          ),
        ],
      });

      final server = _serversOf(backup).single;
      expect(server.keys.toSet(), {
        'description',
        'hostName',
        'dns1',
        'dns2',
        'userName',
        'password',
        'format_version',
        'storageServerId',
        'containers',
        'defaultContainer',
      });
    });

    test('drops what a container carries of ours', () {
      final json = amneziaServerJson();
      final container =
          (json['containers']! as List<Object?>).single!
              as Map<String, Object?>;
      container
        ..[keyLimitKey] = {'bytes': 1}
        ..[tunnelSubnetsKey] = ['10.8.1.0/24']
        ..[storedPatchesKey] = {'bbr': true};

      final backup = compatibleBackup({
        StorageKeys.serversList: [_server('server-1', json)],
      });

      final written = readObjectList(
        _serversOf(backup).single,
        'containers',
      ).single;
      expect(written.keys.toSet(), {'container', 'awg'});
    });

    test('a container the original does not know is left out, and a server '
        'with nothing else is counted', () {
      final both = amneziaServerJson();
      (both['containers']! as List<Object?>).add({
        'container': 'verqis-awg-alt',
        'awg': <String, Object?>{},
      });
      both['defaultContainer'] = 'verqis-awg-alt';

      final backup = compatibleBackup({
        StorageKeys.serversList: [
          _server('server-1', both),
          _server('server-2', {
            'hostName': '203.0.113.20',
            'containers': [
              {'container': 'amnezia-olcrtc', 'olcrtc': <String, Object?>{}},
            ],
            'defaultContainer': 'amnezia-olcrtc',
          }),
        ],
        StorageKeys.defaultServerId: 'server-2',
      });

      final server = _serversOf(backup).single;
      expect(
        [
          for (final container in readObjectList(server, 'containers'))
            container['container'],
        ],
        ['amnezia-awg'],
      );
      expect(server['defaultContainer'], 'amnezia-awg');
      expect(backup.serversLeftOut, 1);
      expect(
        _read(backup).containsKey(StorageKeys.defaultServerId),
        isFalse,
        reason: 'the server it named was left out',
      );
    });

    test('a jump host is counted, since the original cannot follow it', () {
      final backup = compatibleBackup({
        StorageKeys.serversList: [
          _server(
            'server-1',
            amneziaAdminServerJson(),
            extra: {
              jumpHostKey: {'hostName': '198.51.100.1'},
            },
          ),
        ],
      });

      expect(backup.jumpHostsLeftOut, 1);
      expect(_serversOf(backup).single.containsKey(jumpHostKey), isFalse);
    });

    test('the XRay knobs move under the nesting the original reads', () {
      final backup = compatibleBackup({
        StorageKeys.serversList: [_server('server-1', xrayServerJson())],
      });

      final xray = readObject(
        readObjectList(_serversOf(backup).single, 'containers').single,
        'xray',
      );
      expect(xray.containsKey('xhttp_sc_max_buffered_posts'), isFalse);
      expect(readObject(xray, 'xhttp')['xhttp_sc_max_buffered_posts'], '30');
      expect(xray['xray_security'], 'reality');
      expect(xray['port'], '443');
    });

    test('an XRay server goes back into the list the original reads', () {
      final backup = compatibleBackup({
        StorageKeys.serversList: [_server('server-1', xrayIssuedServerJson())],
      });

      final xray = readObject(
        readObjectList(_serversOf(backup).single, 'containers').single,
        'xray',
      );
      final client =
          jsonDecode(xray['last_config']! as String) as Map<String, Object?>;
      expect(
        jsonDecode(client['config']! as String),
        withLegacyProxies(xrayDocument()),
      );
    });

    test(
      'the XRay sets travel, our catalogue and our policy object do not',
      () {
        final backup = compatibleBackup({
          StorageKeys.serversList: [_server('server-1', amneziaServerJson())],
          StorageKeys.serversCatalog: <String, Object?>{},
          savedXraySetsKey: _sets,
        });

        expect(_read(backup).keys.toSet(), {
          StorageKeys.serversList,
          savedXraySetsKey,
        });
      },
    );

    for (final (what, stored) in <(String, Map<String, Object?>)>[
      ('without servers', {}),
      ('with an empty list of servers', {StorageKeys.serversList: <Object?>[]}),
      (
        'whose every server was left out',
        {
          StorageKeys.serversList: [_server('server-1', _unknownToOriginal)],
        },
      ),
    ]) {
      test('a file $what leaves the list of the original alone', () {
        final backup = compatibleBackup({...stored, savedXraySetsKey: _sets});

        expect(
          _read(backup).keys,
          [savedXraySetsKey],
          reason: 'its restore writes every key it is given, an empty list too',
        );
      });
    }

    test('no sets leave the sets of the original alone', () {
      final backup = compatibleBackup({
        StorageKeys.serversList: [_server('server-1', amneziaServerJson())],
        savedXraySetsKey: <Object?>[],
      });

      expect(_read(backup).keys, [StorageKeys.serversList]);
    });

    test('nothing the original knows makes no file', () {
      final backup = compatibleBackup({
        StorageKeys.serversList: [_server('server-1', _unknownToOriginal)],
        savedXraySetsKey: <Object?>[],
      });

      expect(backup.json, isNull);
      expect(backup.serversLeftOut, 1);
    });
  });

  group('the policy for the original', () {
    const bank = 'org.example.bank';

    Map<String, Object?> withPolicy(
      TrafficPolicy policy, [
      Set<BackupSection>? sections,
    ]) => {
      PolicyKeys.policy: encodeTrafficPolicy(policy),
      if (sections != null)
        backupSectionsKey: [for (final section in sections) section.name],
    };

    final policy = TrafficPolicy(
      rulesEnabled: true,
      rules: [
        TrafficRule(
          kind: RuleKind.domain,
          value: 'example.ru',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.ip,
          value: '203.0.113.7/32',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.domain,
          value: 'off.example',
          direction: RuleDirection.bypass,
          enabled: false,
        ),
        TrafficRule(
          kind: RuleKind.domain,
          value: 'tunnel.example',
          direction: RuleDirection.tunnel,
        ),
      ],
      appsEnabled: true,
      appsMode: AppsMode.onlyListed,
      appPackages: [bank],
      killSwitch: KillSwitchMode.strict,
      allowedDnsServers: ['9.9.9.9'],
      primaryDns: '1.1.1.1',
      useAmneziaDns: false,
    );

    test('reads back as the same rules, apps, DNS and kill switch', () {
      final backup = compatibleBackup(
        withPolicy(policy),
        resolved: {
          'example.ru': ['198.51.100.7'],
        },
      );

      final settings = _read(backup);
      final back = decodeLegacyPolicy(settings);
      expect(back.rulesEnabled, isTrue);
      expect(back.defaultDirection, RuleDirection.tunnel);
      expect(
        [for (final rule in back.rules) rule.value],
        ['example.ru', '203.0.113.7/32'],
      );
      expect(back.appsEnabled, isTrue);
      expect(back.appsMode, AppsMode.onlyListed);
      expect(back.appPackages, [bank]);
      expect(back.killSwitch, KillSwitchMode.strict);
      expect(back.allowedDnsServers, ['9.9.9.9']);
      expect(back.primaryDns, '1.1.1.1');
      expect(back.useAmneziaDns, isFalse);
      expect((settings[LegacyPolicyKeys.exceptSites]! as Map)['example.ru'], [
        '198.51.100.7',
      ], reason: 'the original routes a name by its addresses');
    });

    test('an app whose group is off is not handed to the original', () {
      final backup = compatibleBackup(
        withPolicy(
          policy.copyWith(
            appPackages: [bank, 'org.example.shop'],
            appGroups: const [AppGroup(id: 'a1', name: 'Off', enabled: false)],
            appGroupOf: const {'org.example.shop': 'a1'},
          ),
        ),
      );

      expect(decodeLegacyPolicy(_read(backup)).appPackages, [bank]);
    });

    test('a rule the one list cannot say is left out and counted', () {
      final backup = compatibleBackup(withPolicy(policy));

      expect(
        backup.rulesLeftOut,
        2,
        reason: 'the switched-off one and the one going the default way',
      );
    });

    group('writes no list that would erase the one of the original', () {
      test('when no rule fits it, and counts them', () {
        final backup = compatibleBackup(
          withPolicy(policy.copyWith(rules: policy.rules.skip(2).toList()), {
            BackupSection.rules,
            BackupSection.killSwitch,
          }),
        );

        expect(_read(backup).keys.toSet(), {
          LegacyPolicyKeys.killSwitchEnabled,
          LegacyPolicyKeys.strictKillSwitch,
        });
        expect(backup.rulesLeftOut, 2);
      });

      test('when there are no rules, apps or allowed resolvers', () {
        final backup = compatibleBackup(withPolicy(TrafficPolicy.empty));

        expect(_read(backup).keys.toSet(), {
          LegacyPolicyKeys.useAmneziaDns,
          LegacyPolicyKeys.killSwitchEnabled,
          LegacyPolicyKeys.strictKillSwitch,
        });
      });

      test('and makes no file of rules that all stay behind', () {
        final backup = compatibleBackup(
          withPolicy(policy.copyWith(rules: policy.rules.skip(2).toList()), {
            BackupSection.rules,
          }),
        );

        expect(backup.json, isNull);
        expect(backup.rulesLeftOut, 2);
      });
    });

    test('only the parts the file holds are written', () {
      final backup = compatibleBackup(
        withPolicy(policy, {BackupSection.killSwitch}),
      );

      expect(_read(backup).keys.toSet(), {
        LegacyPolicyKeys.killSwitchEnabled,
        LegacyPolicyKeys.strictKillSwitch,
      });
    });
  });
}

/// A server whose one container the original has no name for.
final Map<String, Object?> _unknownToOriginal = {
  'hostName': '203.0.113.20',
  'containers': [
    {'container': 'amnezia-olcrtc', 'olcrtc': <String, Object?>{}},
  ],
  'defaultContainer': 'amnezia-olcrtc',
};

const List<Object?> _sets = [
  {'id': 'set-1', 'displayName': 'home'},
];
