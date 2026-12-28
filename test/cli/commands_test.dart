import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/digest.dart';
import 'package:verqis_client/data/geo/geo_table_format.dart';
import 'package:verqis_client/data/geo/provider_geo_store.dart';
import 'package:verqis_client/cli/commands.dart';
import 'package:verqis_client/cli/privacy.dart';
import 'package:verqis_client/cli/result.dart';
import 'package:verqis_client/cli/workspace.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/geo/geo_store.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/config/server_catalog_codec.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/network/trusted_networks_codec.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/subscription/provider_rules_codec.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/rule_list_store.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

import '../data/config/config_fixtures.dart';
import '../data/desktop/fake_service.dart';
import '../data/geo/geo_service_tables_test.dart' show tables;
import '../data/storage/in_memory_secure_store.dart';
import 'cli_fixture.dart';

void main() {
  late CliFixture fixture;
  late FakeService service;
  late InMemorySecureStore servers;
  late CliWorkspace workspace;
  late CliCommands commands;

  setUp(() {
    fixture = CliFixture();
    service = fixture.service;
    servers = fixture.serverStore;
    workspace = fixture.workspace;
    commands = fixture.commands();
  });

  tearDown(() => fixture.close());

  group('status', () {
    test('the next try of a session that broke is told', () async {
      service.state = <String, Object?>{
        'state': 'disconnected',
        'killSwitch': 'blocking',
        'retryLeftMillis': const Duration(seconds: 45).inMilliseconds,
        'networkHeld': true,
      };

      final result = await commands.status();

      expect(result.lines.first, startsWith('Reconnecting in 00:45'));
      expect(result.data['retryAt'], isNotNull);
      expect(result.data['networkHeld'], isTrue);
    });

    test('the next try of a start that waited for a network is told', () async {
      service.state = <String, Object?>{
        'state': 'waiting',
        'retryLeftMillis': const Duration(seconds: 20).inMilliseconds,
      };

      final result = await commands.status();

      expect(result.lines.first, startsWith('Reconnecting in 00:20'));
      expect(result.data['waitingForNetwork'], isTrue);
    });

    test('a service that is not there is a failure, not a tunnel that is '
        'down', () async {
      service.running = false;

      final result = await commands.status();

      expect(result.code, CliExit.failed);
      expect(result.data.containsKey('state'), isFalse);
    });

    test('the state and the active server are reported together', () async {
      service.state = <String, Object?>{
        'state': 'connected',
        'connectedForMillis': 3661000,
      };

      final result = await commands.status();

      expect(result.data['state'], 'connected');
      expect(result.data['server'], 'Home');
      expect(result.lines.first, contains('Home'));
      expect(result.lines, contains('This session: 1:01:01'));
    });

    test(
      'a session of another server is named instead of the chosen one',
      () async {
        service.state = <String, Object?>{
          'state': 'connected',
          'session': {'description': 'Test XRay', 'protocol': 'xray'},
        };

        final result = await commands.status();

        expect(result.lines.first, contains('Test XRay'));
        expect(result.lines.first, isNot(contains('Home')));
        expect(result.data['server'], 'Home');
        expect(result.data['session'], <String, Object?>{
          'serverId': null,
          'container': null,
          'name': 'Test XRay',
          'protocol': 'xray',
        });
      },
    );

    test('a split the service follows only in part is said so', () async {
      service
        ..state = <String, Object?>{'state': 'connected'}
        ..splitTunnel = <String, Object?>{
          'installed': true,
          'active': true,
          'partial': true,
        };

      final result = await commands.status();

      expect(
        result.lines,
        contains('Applications: New starts may miss the list'),
      );
      expect(result.data['splitPartial'], isTrue);
    });

    test('what the engine of a session reports is named', () async {
      service.state = <String, Object?>{
        'state': 'connected',
        'killSwitchPrograms': 2,
        'session': {
          'serverId': 'home',
          'protocol': 'awg',
          'ipv6': 'tunnel',
          'resolver': {'address': '9.9.9.9', 'transport': 'https'},
        },
      };

      final result = await commands.status();

      final session = result.data['session']! as Map<String, Object?>;
      expect(session['ipv6'], 'tunnel');
      expect(session['resolver'], <String, Object?>{
        'address': '9.9.9.9',
        'transport': 'https',
        'systemDns': false,
      });
      expect(result.data['killSwitchPrograms'], 2);
    });

    test('a local session of another window is called what it is', () async {
      service.state = <String, Object?>{
        'state': 'connected',
        'session': {'serverId': 'local', 'protocol': 'local'},
      };

      final result = await commands.status();

      expect(result.lines.first, contains('Anti-DPI'));
    });

    test('a session of the chosen server keeps its name', () async {
      service.state = <String, Object?>{
        'state': 'connected',
        'session': {
          'serverId': 'home',
          'container': 'amnezia-xray',
          'description': 'Renamed elsewhere',
        },
      };

      final result = await commands.status();

      expect(result.lines.first, contains('Home'));
    });
  });

  group('list', () {
    test('every server is listed and the active one is marked', () async {
      final result = await commands.list();

      final listed = result.data['servers']! as List<Object?>;
      expect(listed, hasLength(2));
      expect((listed.first! as Map<String, Object?>)['active'], isTrue);
      expect((listed.last! as Map<String, Object?>)['active'], isFalse);
      expect(result.lines.first, startsWith('1 * Home'));
      expect(result.lines.last, startsWith('2   Office'));
      expect((listed.last! as Map<String, Object?>)['number'], 2);
    });

    test(
      'a group opens in place and its servers count in that order',
      () async {
        final grouped = CliFixture(
          servers: {
            ...twoServers(),
            StorageKeys.serversCatalog: encodeServerCatalog(
              const ServerCatalog([
                GroupEntry(
                  ServerGroup(id: 'w', name: 'Work', serverIds: ['office']),
                ),
                ServerEntry('home'),
              ]),
            ),
          },
        );
        addTearDown(grouped.close);

        final result = await grouped.commands().list();

        expect(result.lines, [
          '    Work:',
          startsWith('1     Office'),
          startsWith('2 * Home'),
        ]);
        final listed = result.data['servers']! as List<Object?>;
        expect((listed.first! as Map<String, Object?>)['group'], 'Work');
        expect(
          (listed.last! as Map<String, Object?>).containsKey('group'),
          isFalse,
        );
      },
    );

    test('a store that cannot be read is said so', () async {
      servers.loadFailure = const StorageFailure(
        StorageFailureReason.unreadable,
      );

      final result = await commands.list();

      expect(result.code, CliExit.failed);
      expect(result.data['error'], isNotEmpty);
    });

    test('a store whose key is gone is said to be lost, and why', () async {
      servers.loadFailure = const StorageFailure(
        StorageFailureReason.lost,
        detail: '0x80090005',
      );

      final result = await commands.list();

      expect(result.lines.first, commands.strings.serversStorageLostTitle);
      expect(result.data['reason'], 'lost');
      expect(result.data['detail'], '0x80090005');
    });
  });

  group('connect', () {
    test('a name nobody has is not found', () async {
      final result = await commands.connect('Nowhere');

      expect(result.code, CliExit.notFound);
      expect(result.data['error'], contains('Nowhere'));
      expect(
        service.requests.map((request) => request['method']),
        isNot(contains(ServiceProtocol.methodStart)),
      );
    });

    test('a server whose rule set is on is refused while the accepted sets '
        'cannot be read', () async {
      await workspace.servers.change(
        (stored) =>
            stored.withOwnersWithSetOn({const ServerRuleSet('home').key}),
      );
      fixture.acceptedRulesStore.loadFailure = const StorageFailure(
        StorageFailureReason.unreadable,
      );

      final result = await commands.connect(null);

      expect(result.code, CliExit.failed);
      expect(result.data['error'], contains('app window'));
      expect(
        service.requests.map((request) => request['method']),
        isNot(contains(ServiceProtocol.methodStart)),
      );
    });

    test('a named server is raised and becomes the active one', () async {
      final started = commands.connect('Office');
      await service.heard(ServiceProtocol.methodStart);
      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'connected',
      });

      final result = await started;

      expect(result.code, CliExit.ok);
      expect(result.data['server'], 'Office');
      final methods = service.requests
          .map((request) => request['method'])
          .toList();
      expect(methods, contains(ServiceProtocol.methodStart));
      expect(methods, contains(ServiceProtocol.methodReload));
      final snapshot = await workspace.loadServers();
      expect(switch (snapshot) {
        Success(:final value) => value.activeServer?.name,
        Failure() => null,
      }, 'Office');
    });

    test('a provider table the service lost goes over before the start, '
        'with the device tables', () async {
      final table = Uint8List.fromList(<int>[9, 8, 7]);
      final digest = sha256Hex(table);
      await GeoTablesStore(() async => fixture.directory).install(tables());
      await ProviderGeoTablesStore(() async => fixture.directory)
          .write((kind: RuleKind.geoip, digest: digest), table);
      await workspace.providerRules.save({
        const ServerRuleSet('home').key: ProviderRulesState(
          accepted: ProviderRuleSet(
            rules: [
              TrafficRule(
                kind: RuleKind.geoip,
                value: 'ru',
                direction: RuleDirection.bypass,
                table: digest,
              ),
            ],
            tables: [
              ProviderGeoTable(
                kind: RuleKind.geoip,
                url: Uri.parse('https://example.com/geoip.dat'),
                sha256: 'a' * 64,
                digest: digest,
              ),
            ],
          ),
        ),
      });

      final started = commands.connect(null);
      await service.heard(ServiceProtocol.methodStart);
      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'connected',
      });
      await started;

      final methods = service.requests
          .map((request) => request['method'])
          .toList();
      expect(
        methods.indexOf(ServiceProtocol.methodGeoInstall),
        lessThan(methods.indexOf(ServiceProtocol.methodStart)),
      );
      final install = service.requests.singleWhere(
        (request) => request['method'] == ServiceProtocol.methodGeoExtraInstall,
      );
      expect(
        methods.indexOf(ServiceProtocol.methodGeoExtraInstall),
        lessThan(methods.indexOf(ServiceProtocol.methodStart)),
      );
      expect(
        service.uploaded(install['params']! as Map<String, Object?>, 'upload'),
        table,
      );
    });

    for (final (name, held, named) in [
      ('a service from before lists starts without the list', null, isFalse),
      ('a service that keeps lists gets the list', <String>{}, isTrue),
    ]) {
      test(name, () async {
        final written = writeRuleList(names: ['cdn.example'], zones: const []);
        final digest = written.description.digest;
        await RuleListStore(() async => fixture.directory)
            .write(digest, written.file);
        await fixture.trafficStore.save({
          PolicyKeys.policy: encodeTrafficPolicy(
            TrafficPolicy(
              rulesEnabled: true,
              rules: [
                TrafficRule(
                  kind: RuleKind.list,
                  value: digest,
                  direction: RuleDirection.bypass,
                ),
              ],
            ),
          ),
        });
        service.ruleLists = held;

        final started = commands.connect(null);
        await service.heard(ServiceProtocol.methodStart);
        service.notify(ServiceProtocol.notifyState, <String, Object?>{
          'state': 'connected',
        });
        final result = await started;

        expect(result.code, CliExit.ok);
        final start = service.requests.singleWhere(
          (request) => request['method'] == ServiceProtocol.methodStart,
        );
        expect(
          ruleListsInConfig(jsonEncode(start['params'])).contains(digest),
          named,
        );
      });
    }

    test('a session knows which names with a resolver its sets hold', () async {
      final written = writeRuleList(names: const [], zones: ['corp.example']);
      final digest = written.description.digest;
      await RuleListStore(() async => fixture.directory)
          .write(digest, written.file);
      final geosite = encodeGeoSiteTable({
        'WORK': [(GeoSiteMatch.zone, 'corp.example')],
      });
      final table = sha256Hex(geosite);
      await ProviderGeoTablesStore(() async => fixture.directory)
          .write((kind: RuleKind.geosite, digest: table), geosite);
      await fixture.trafficStore.save({
        PolicyKeys.policy: encodeTrafficPolicy(
          TrafficPolicy(
            rulesEnabled: true,
            rules: [
              TrafficRule(
                kind: RuleKind.list,
                value: digest,
                direction: RuleDirection.tunnel,
              ),
              TrafficRule(
                kind: RuleKind.geosite,
                value: 'work',
                direction: RuleDirection.tunnel,
                table: table,
              ),
            ],
            resolverRules: const [
              ResolverRule(
                kind: RuleKind.domain,
                value: 'git.corp.example',
                resolver: '9.9.9.9',
              ),
            ],
          ),
        ),
      });

      final session = switch (await workspace.session()) {
        Success(:final value) => value,
        Failure(:final failure) => fail('expected a session, got $failure'),
      };

      expect(session.settings.resolverSets?.lists(digest)?.zones, {
        'corp.example',
      });
      expect(
        session.settings.resolverSets?.categories(
          'work',
          table,
          'git.corp.example',
        ),
        isTrue,
      );
    });

    test('a number picks the server of that line in list', () async {
      final started = commands.connect('2');
      await service.heard(ServiceProtocol.methodStart);
      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'connected',
      });

      final result = await started;

      expect(result.data['server'], 'Office');
    });

    test('a server called by a number is found by its name first', () async {
      final fixture = CliFixture(
        servers: <String, Object?>{
          StorageKeys.serversList: <Object?>[
            amneziaServerJson(name: 'Home')..[storedServerIdKey] = 'home',
            amneziaServerJson(name: '1')..[storedServerIdKey] = 'one',
          ],
          StorageKeys.defaultServerId: 'home',
        },
      );
      addTearDown(fixture.close);

      final result = await fixture.commands().config('1');

      expect(result.data['serverId'], 'one');
    });

    test('the tunnel already up to that server is left as it is', () async {
      service.state = <String, Object?>{
        'state': 'connected',
        'session': {'serverId': 'home', 'protocol': 'awg'},
      };

      final result = await commands.connect('Home');

      expect(result.code, CliExit.ok);
      expect(result.data['state'], 'connected');
      expect(
        service.requests.map((request) => request['method']),
        isNot(contains(ServiceProtocol.methodStart)),
      );
    });

    test('a second connect waits for the routes of the first', () async {
      service.state = <String, Object?>{
        'state': 'connected',
        'settling': true,
        'session': {'serverId': 'home', 'protocol': 'awg'},
      };

      final started = commands.connect('Home');
      var answered = false;
      unawaited(started.then((_) => answered = true));
      while (service.requests
              .where(
                (request) => request['method'] == ServiceProtocol.methodStatus,
              )
              .length <
          2) {
        await pumpEventQueue();
      }
      await pumpEventQueue();
      expect(answered, isFalse);

      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'connected',
      });
      final result = await started;

      expect(result.code, CliExit.ok);
      expect(result.lines.single, startsWith('Connected'));
      expect(
        service.requests.map((request) => request['method']),
        isNot(contains(ServiceProtocol.methodStart)),
      );
    });

    test(
      'a session still laying its routes at the deadline is no success',
      () async {
        service.state = <String, Object?>{
          'state': 'connected',
          'settling': true,
          'session': {'serverId': 'home', 'protocol': 'awg'},
        };

        final result = await fixture
            .commands('en', const Duration(milliseconds: 20))
            .connect('Home');

        expect(result.code, CliExit.failed);
      },
    );

    test('a provider table of another server that nobody holds leaves the '
        'tunnel up and the server chosen', () async {
      final digest = sha256Hex(Uint8List.fromList(<int>[9, 8, 7]));
      await GeoTablesStore(() async => fixture.directory).install(tables());
      await workspace.providerRules.save({
        const ServerRuleSet('office').key: ProviderRulesState(
          accepted: ProviderRuleSet(
            rules: [
              TrafficRule(
                kind: RuleKind.geoip,
                value: 'ru',
                direction: RuleDirection.bypass,
                table: digest,
              ),
            ],
            tables: [
              ProviderGeoTable(
                kind: RuleKind.geoip,
                url: Uri.parse('https://example.com/geoip.dat'),
                sha256: 'a' * 64,
                digest: digest,
              ),
            ],
          ),
        ),
      });
      service.state = <String, Object?>{
        'state': 'connected',
        'session': {'serverId': 'home', 'protocol': 'awg'},
      };

      final result = await commands.connect('Office');

      expect(result.code, CliExit.failed);
      expect(
        result.lines,
        contains(commands.strings.failureConfigProviderTableMissing),
      );
      expect(
        service.requests.map((request) => request['method']),
        isNot(contains(ServiceProtocol.methodStop)),
      );
      final snapshot = await workspace.loadServers();
      expect(switch (snapshot) {
        Success(:final value) => value.activeServerId,
        Failure() => null,
      }, 'home');
    });

    test('a tunnel up to another server is taken down first', () async {
      service.state = <String, Object?>{
        'state': 'connected',
        'session': {'serverId': 'home', 'protocol': 'awg'},
      };

      final started = commands.connect('Office');
      await service.heard(ServiceProtocol.methodStop);
      service.state = <String, Object?>{'state': 'disconnected'};
      service.notify(ServiceProtocol.notifyState, service.state);
      await service.heard(ServiceProtocol.methodStart);
      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'connected',
      });

      final result = await started;

      expect(result.code, CliExit.ok);
      expect(result.data['server'], 'Office');
      final methods = service.requests
          .map((request) => request['method'])
          .where(
            (method) =>
                method == ServiceProtocol.methodStop ||
                method == ServiceProtocol.methodReload ||
                method == ServiceProtocol.methodStart,
          )
          .toList();
      expect(methods, [
        ServiceProtocol.methodStop,
        ServiceProtocol.methodReload,
        ServiceProtocol.methodStart,
      ]);
    });

    test(
      'a disconnected state before the start is under way is not the answer',
      () async {
        final started = commands.connect('Office');
        await service.heard(ServiceProtocol.methodStart);
        service
          ..notify(ServiceProtocol.notifyState, <String, Object?>{
            'state': 'disconnected',
          })
          ..notify(ServiceProtocol.notifyState, <String, Object?>{
            'state': 'connecting',
          })
          ..notify(ServiceProtocol.notifyState, <String, Object?>{
            'state': 'connected',
          });

        final result = await started;

        expect(result.code, CliExit.ok);
        expect(result.data['state'], 'connected');
      },
    );

    test('a start the service could not make says why', () async {
      final started = commands.connect('Office');
      await service.heard(ServiceProtocol.methodStart);
      service
        ..notify(ServiceProtocol.notifyState, <String, Object?>{
          'state': 'connecting',
        })
        ..notify(ServiceProtocol.notifyError, <String, Object?>{
          'reason': 'adapter_service_off',
        })
        ..notify(ServiceProtocol.notifyState, <String, Object?>{
          'state': 'disconnected',
        });

      final result = await started;

      expect(result.code, CliExit.failed);
      expect(result.lines.single, contains('NetSetupSvc'));
    });

    test(
      'a session whose routes are still going in is not the answer',
      () async {
        final started = commands.connect('Office');
        await service.heard(ServiceProtocol.methodStart);
        var answered = false;
        unawaited(started.then((_) => answered = true));
        service.notify(ServiceProtocol.notifyState, <String, Object?>{
          'state': 'connected',
          'settling': true,
        });
        await pumpEventQueue();
        expect(answered, isFalse);

        service.notify(ServiceProtocol.notifyState, <String, Object?>{
          'state': 'connected',
        });

        expect((await started).data['state'], 'connected');
      },
    );

    test(
      'the config carries the settings the window would have sent',
      () async {
        workspace.preferences.update((entries) {
          entries[reconnectKey] = false;
          entries[quietNotificationKey] = true;
          entries[mtuKey] = 1280;
        });

        final started = commands.connect(null);
        await service.heard(ServiceProtocol.methodStart);
        service.notify(ServiceProtocol.notifyState, <String, Object?>{
          'state': 'connected',
        });
        await started;

        final start = service.requests.firstWhere(
          (request) => request['method'] == ServiceProtocol.methodStart,
        );
        final config =
            (start['params']! as Map<String, Object?>)['config']!
                as Map<String, Object?>;
        expect(config[ConfigKeys.reconnectOnNetworkChange], isFalse);
        expect(config[ConfigKeys.quietNotification], isTrue);
        final data = config['awg_config_data']! as Map<String, Object?>;
        expect(data['mtu'], '1280');
      },
    );

    test('the servers the networks were given ride with the config', () async {
      await workspace.networks.change(
        (rules) => (
          trusted: rules.trusted,
          servers: const [
            NetworkServerRule(
              transport: NetworkTransport.cellular,
              serverId: 'office',
            ),
          ],
        ),
      );

      final started = commands.connect(null);
      await service.heard(ServiceProtocol.methodStart);
      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'connected',
      });
      await started;

      final start = service.requests.firstWhere(
        (request) => request['method'] == ServiceProtocol.methodStart,
      );
      final config =
          (start['params']! as Map<String, Object?>)['config']!
              as Map<String, Object?>;
      final placed = config[ConfigKeys.networkServers]! as List<Object?>;
      final entry = placed.single! as Map<String, Object?>;
      expect(entry[NetworkKeys.transport], NetworkTransport.cellular.name);
      expect(entry['config'], isA<Map<String, Object?>>());
    });

    for (final (document, store) in <(String, InMemorySecureStore Function())>[
      ('the traffic policy', () => fixture.trafficStore),
      ('the proxy profile', () => fixture.proxyStore),
      ('the networks', () => fixture.networkStore),
    ]) {
      test(
        '$document that would not open stops nothing and starts nothing',
        () async {
          service.state = <String, Object?>{
            'state': 'connected',
            'session': {'serverId': 'home', 'protocol': 'awg'},
          };
          store().loadFailure = const StorageFailure(
            StorageFailureReason.unreadable,
          );

          final result = await commands.connect('Office');

          expect(result.code, CliExit.failed);
          final methods = service.requests.map((request) => request['method']);
          expect(methods, isNot(contains(ServiceProtocol.methodStop)));
          expect(methods, isNot(contains(ServiceProtocol.methodStart)));
        },
      );
    }

    test('a choice that was not stored raises nothing', () async {
      servers.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );

      final result = await commands.connect('Office');

      expect(result.code, CliExit.failed);
      expect(
        service.requests.map((request) => request['method']),
        isNot(contains(ServiceProtocol.methodStart)),
      );
      final snapshot = await workspace.loadServers();
      expect(switch (snapshot) {
        Success(:final value) => value.activeServer?.name,
        Failure() => null,
      }, 'Home');
    });

    test('a session another server took over is named for that one', () async {
      final started = commands.connect('Office');
      await service.heard(ServiceProtocol.methodStart);
      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'connected',
        'session': {'serverId': 'home', 'protocol': 'awg'},
      });

      final result = await started;

      expect(result.data['server'], 'Home');
      expect(result.data['serverId'], 'home');
    });
  });

  group('config', () {
    test('the active server is shown with its keys hidden', () async {
      final result = await commands.config(null);

      expect(result.code, CliExit.ok);
      expect(result.data['server'], 'Home');
      expect(result.join(), contains('"client_priv_key": "<redacted>"'));
      expect(result.join(), isNot(contains(clientPrivateKey)));
      final config = result.data['config']! as Map<String, Object?>;
      expect(config[ConfigKeys.hostName], '203.0.113.10');
    });

    test('a named server is shown and nothing else changes', () async {
      final result = await commands.config('Office');

      expect(result.data['server'], 'Office');
      final methods = service.requests.map((request) => request['method']);
      expect(methods, isNot(contains(ServiceProtocol.methodStart)));
      expect(methods, isNot(contains(ServiceProtocol.methodReload)));
      final snapshot = await workspace.loadServers();
      expect(switch (snapshot) {
        Success(:final value) => value.activeServer?.name,
        Failure() => null,
      }, 'Home');
    });

    test('a name nobody has is not found', () async {
      final result = await commands.config('Nowhere');

      expect(result.code, CliExit.notFound);
    });

    test('the accepted rule set of the server rides with it while the '
        'waiting versions cannot be read', () async {
      final bare = (await commands.config(null)).data['config'];
      final set = parseProviderRuleSet(
        '{"version":1,"rules":[{"kind":"zone","value":"example.com",'
        '"direction":"block"}]}',
      ).set;
      await workspace.providerRules.save({
        const ServerRuleSet('home').key: ProviderRulesState(accepted: set),
      });
      final ruled = (await commands.config(null)).data['config'];

      fixture.receivedRulesStore.loadFailure = const StorageFailure(
        StorageFailureReason.unreadable,
      );
      final result = await commands.config(null);

      expect(result.code, CliExit.ok);
      expect(ruled, isNot(bare));
      expect(result.data['config'], ruled);
    });

    test('a server whose rule set is not on goes without sets while the '
        'accepted ones cannot be read', () async {
      final bare = (await commands.config('Office')).data['config'];
      await workspace.servers.change(
        (stored) =>
            stored.withOwnersWithSetOn({const ServerRuleSet('home').key}),
      );

      fixture.acceptedRulesStore.loadFailure = const StorageFailure(
        StorageFailureReason.unreadable,
      );
      final result = await commands.config('Office');

      expect(result.code, CliExit.ok);
      expect(result.data['config'], bare);
    });

    test('a server with nothing to raise says why', () async {
      final fixture = CliFixture(
        servers: <String, Object?>{
          StorageKeys.serversList: <Object?>[
            amneziaAdminServerJson(name: 'Bare')..[storedServerIdKey] = 'bare',
          ],
          StorageKeys.defaultServerId: 'bare',
        },
      );
      addTearDown(fixture.close);

      final result = await fixture.commands().config(null);

      expect(result.code, CliExit.failed);
      expect(
        result.data['error'],
        'There is no configuration to connect with.',
      );
    });
  });

  group('watch', () {
    test('says the state at once and then each change of it', () async {
      final changes = <CliResult>[];
      final stop = Completer<void>();

      final watching = commands.watch(emit: changes.add, until: stop.future);
      await service.heard(ServiceProtocol.methodStatus);
      await pumpEventQueue();
      service
        ..notify(ServiceProtocol.notifyState, <String, Object?>{
          'state': 'disconnected',
        })
        ..notify(ServiceProtocol.notifyState, <String, Object?>{
          'state': 'connecting',
        })
        ..notify(ServiceProtocol.notifyState, <String, Object?>{
          'state': 'connected',
          'connectedForMillis': 1000,
        })
        ..notify(ServiceProtocol.notifyState, <String, Object?>{
          'state': 'connected',
          'connectedForMillis': 2000,
        });
      await pumpEventQueue();
      stop.complete();

      final result = await watching;

      expect(result.code, CliExit.ok);
      expect(changes.map((change) => change.data['state']), [
        'disconnected',
        'connecting',
        'connected',
      ]);
      expect(changes.last.lines.single, 'Connected · Home');
    });

    test('a state answered after a newer one was pushed is not '
        'said', () async {
      final changes = <CliResult>[];
      final stop = Completer<void>();
      service.unanswered.add(ServiceProtocol.methodStatus);

      final watching = commands.watch(emit: changes.add, until: stop.future);
      await service.heard(ServiceProtocol.methodStatus);
      await pumpEventQueue();
      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'connected',
        'connectedForMillis': 1000,
      });
      await pumpEventQueue();
      service.release();
      await pumpEventQueue();
      stop.complete();
      await watching;

      expect(changes.last.data['state'], 'connected');
    });

    test('a service that goes away ends it with a failure', () async {
      final watching = commands.watch(
        emit: (_) {},
        until: Completer<void>().future,
      );
      await service.heard(ServiceProtocol.methodStatus);
      await pumpEventQueue();

      service.die();
      final result = await watching;

      expect(result.code, CliExit.failed);
    });
  });

  group('streamer mode', () {
    setUp(() {
      workspace.preferences.update((entries) {
        entries[privacyEnabledKey] = true;
      });
    });

    test('addresses are hidden and names stay, as in the window', () async {
      final result = await commands.list();

      expect(result.join(), isNot(contains('203.0.113.10')));
      expect(result.lines.first, contains('Home'));
      final listed = result.data['servers']! as List<Object?>;
      expect((listed.first! as Map<String, Object?>)['host'], hiddenValue);
      expect((listed.first! as Map<String, Object?>)['id'], 'home');
    });

    test('is read once for a list of any length', () async {
      final preferences = CountedPreferences();
      final counted = CliFixture(preferences: preferences);
      addTearDown(counted.close);
      final commands = counted.commands();

      await commands.list();
      expect(preferences.reads, 1);

      await commands.list();
      expect(preferences.reads, 2);
    });

    test('names go too when the mode hides them', () async {
      workspace.preferences.update((entries) {
        entries[privacyCategoriesKey] = <String>['names', 'addresses'];
        entries[privacyKnownCategoriesKey] = <String>['names', 'addresses'];
      });
      service.state = <String, Object?>{'state': 'connected'};

      final status = await commands.status();

      expect(status.join(), isNot(contains('Home')));
      expect(status.data['server'], hiddenValue);
      expect(status.data['serverId'], 'home');
    });

    test('the config is not printed at all', () async {
      final result = await commands.config(null);

      expect(result.code, CliExit.failed);
      expect(result.join(), isNot(contains('203.0.113.10')));
    });

    test('the log comes redacted', () async {
      service.log = <String>['handshake with 203.0.113.10:51820'];

      final result = await commands.logs(10);

      expect(result.join(), isNot(contains('203.0.113.10')));
    });
  });

  group('disconnect', () {
    test(
      'a tunnel that is down still hears the stop, for a window that lowered '
      'it for its own errand',
      () async {
        final result = await commands.disconnect();

        expect(result.code, CliExit.ok);
        expect(result.lines, ['The tunnel is already down']);
        expect(
          service.requests.map((request) => request['method']),
          contains(ServiceProtocol.methodStop),
        );
      },
    );

    test('a tunnel that is up is answered for once it is down', () async {
      service.state = <String, Object?>{'state': 'connected'};
      var answered = false;

      final stopping = commands.disconnect().whenComplete(
        () => answered = true,
      );
      await service.heard(ServiceProtocol.methodStop);
      await pumpEventQueue();
      expect(answered, isFalse);

      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'disconnected',
      });
      final result = await stopping;

      expect(result.code, CliExit.ok);
      expect(result.data['state'], 'disconnected');
    });

    test(
      'a service that does not answer is not a tunnel that is down',
      () async {
        service
          ..state = <String, Object?>{'state': 'connected'}
          ..running = false;

        final result = await commands.disconnect();

        expect(result.code, CliExit.failed);
        expect(result.data.containsKey('state'), isFalse);
      },
    );

    test('a network held after a session that broke is opened', () async {
      service.state = <String, Object?>{
        'state': 'disconnected',
        'killSwitch': 'blocking',
        'networkHeld': true,
      };

      final result = await commands.disconnect();

      expect(result.lines, ['Disconnected']);
      expect(
        service.requests.map((request) => request['method']),
        contains(ServiceProtocol.methodStop),
      );
    });

    test('a pause is ended without waiting for a stop', () async {
      service.state = <String, Object?>{
        'state': 'disconnected',
        'pauseLeftMillis': const Duration(minutes: 30).inMilliseconds,
      };

      final result = await commands.disconnect();

      expect(result.code, CliExit.ok);
      expect(
        service.requests.map((request) => request['method']),
        contains(ServiceProtocol.methodStop),
      );
    });
  });

  test('connect waits out a tunnel still going down', () async {
    service.state = <String, Object?>{'state': 'disconnecting'};

    final connecting = commands.connect('Office');
    await service.heard(ServiceProtocol.methodStatus);
    await pumpEventQueue();
    final started = service.requests.any(
      (request) => request['method'] == ServiceProtocol.methodStart,
    );
    expect(started, isFalse);

    service.state = <String, Object?>{'state': 'disconnected'};
    service.notify(ServiceProtocol.notifyState, <String, Object?>{
      'state': 'disconnected',
    });
    await service.heard(ServiceProtocol.methodStart);
    service.notify(ServiceProtocol.notifyState, <String, Object?>{
      'state': 'connected',
    });

    expect((await connecting).code, CliExit.ok);
  });

  test('pause refuses a policy it could not read', () async {
    fixture.trafficStore.loadFailure = const StorageFailure(
      StorageFailureReason.unreadable,
    );

    final result = await commands.pause(const Duration(minutes: 30));

    expect(result.code, CliExit.failed);
    expect(
      service.requests.map((request) => request['method']),
      isNot(contains(ServiceProtocol.methodPause)),
    );
  });

  test('pause names the moment it runs to', () async {
    final result = await commands.pause(const Duration(minutes: 30));

    final request = service.requests.firstWhere(
      (request) => request['method'] == ServiceProtocol.methodPause,
    );
    final params = request['params']! as Map<String, Object?>;
    final until = DateTime.fromMillisecondsSinceEpoch(
      params['untilMillis']! as int,
    );
    expect(until.difference(DateTime.now()).inMinutes, 29);
    expect(result.data['pausedUntil'], isNotNull);
  });

  group('resume', () {
    test('comes back on the paused session and waits for it', () async {
      service.state = <String, Object?>{
        'state': 'disconnected',
        'pauseLeftMillis': const Duration(minutes: 30).inMilliseconds,
      };

      final resumed = commands.resume();
      await service.heard(ServiceProtocol.methodPauseResume);
      service.notify(ServiceProtocol.notifyState, <String, Object?>{
        'state': 'connected',
      });
      final result = await resumed;

      expect(result.code, CliExit.ok);
      expect(result.lines.single, 'Connected · Home');
    });

    test(
      'without a pause it says so and asks nothing of the service',
      () async {
        final result = await commands.resume();

        expect(result.code, CliExit.ok);
        expect(result.lines.single, 'No pause is running');
        expect(
          service.requests.map((request) => request['method']),
          isNot(contains(ServiceProtocol.methodPauseResume)),
        );
      },
    );
  });

  group('renderer', () {
    test('without a name it says which one the window starts with', () {
      final result = commands.renderer(null);

      expect(result.code, CliExit.ok);
      expect(result.data['renderer'], 'default');
      expect(fixture.renderer.legacy, isFalse);
    });

    test('legacy is stored for every start that follows', () {
      final result = commands.renderer('legacy');

      expect(result.code, CliExit.ok);
      expect(fixture.renderer.legacy, isTrue);
      expect(commands.renderer(null).data['renderer'], 'legacy');
    });

    test('default takes the stored choice back', () {
      fixture.renderer.legacy = true;

      commands.renderer('default');

      expect(fixture.renderer.legacy, isFalse);
    });

    test('an unknown name is refused and changes nothing', () {
      fixture.renderer.legacy = true;

      final result = commands.renderer('vulkan');

      expect(result.code, CliExit.usage);
      expect(fixture.renderer.legacy, isTrue);
    });

    test('a choice that could not be stored is a failure', () {
      fixture.renderer.refuses = true;

      final result = commands.renderer('legacy');

      expect(result.code, CliExit.failed);
      expect(fixture.renderer.legacy, isFalse);
    });
  }, skip: Platform.isWindows ? null : 'the renderer is chosen on Windows');

  test(
    'a window that does not start is a failure, not a silent exit',
    () async {
      workspace.window.writeAsBytesSync(const <int>[]);

      final result = await commands.gui(const <String>[]);

      expect(result.code, CliExit.failed);
      expect(result.lines.single, startsWith(commands.strings.cliGuiFailed));
    },
  );

  test('help names every command it takes', () {
    final lines = commands.help().join();

    for (final command in [
      'status',
      'watch',
      'list',
      'connect',
      'config',
      'disconnect',
      'toggle',
      'pause',
      'resume',
      'logs',
      'tui',
      'gui',
      if (Platform.isWindows) 'renderer',
      'version',
    ]) {
      expect(lines, contains(command));
    }
  });
}

extension on CliResult {
  String join() => lines.join('\n');
}
