import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/digest.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/desktop/service_providers.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/geo/geo_service_tables.dart';
import 'package:verqis_client/data/geo/provider_geo_store.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/rule_list_store.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/networks/network_servers_push.dart';
import 'package:verqis_client/features/servers/provider_geo_tables_providers.dart';
import 'package:verqis_client/features/traffic/rule_list_providers.dart';

import '../../data/desktop/fake_service.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

final class _Live extends Notifier<String?> {
  @override
  String? build() => null;

  void wants(String? listed) => state = listed;
}

final _live = NotifierProvider<_Live, String?>(_Live.new);

final class _Tables extends ProviderGeoTablesController {
  void arrive() => state++;
}

void main() {
  final table = Uint8List.fromList(<int>[9, 8, 7]);
  final digest = sha256Hex(table);
  final listed = jsonEncode([
    <String, Object?>{
      'transport': 'cellular',
      'config': <String, Object?>{
        'domainRules': [
          <String, Object?>{
            'kind': 'geoip',
            'value': 'ru',
            'direction': 'bypass',
            'table': digest,
          },
        ],
      },
    },
  ]);
  late Directory root;
  late FakeService service;
  late ServiceClient client;
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late StreamController<ServiceStatus> statuses;
  late _Tables tables;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('network-servers-push');
    service = FakeService();
    client = ServiceClient(service.connect);
    channel = FakeTunnelChannel();
    statuses = StreamController<ServiceStatus>();
    container = ProviderContainer(
      overrides: [
        tunnelChannelProvider.overrideWithValue(channel),
        serviceGeoTablesProvider.overrideWithValue(ServiceGeoTables(client)),
        serviceRuleListsProvider.overrideWithValue(ServiceRuleLists(client)),
        providerGeoTablesStoreProvider.overrideWithValue(
          ProviderGeoTablesStore(() async => root),
        ),
        ruleListStoreProvider.overrideWithValue(
          RuleListStore(() async => root),
        ),
        liveNetworkServersProvider.overrideWith((ref) => ref.watch(_live)),
        providerGeoTablesControllerProvider.overrideWith(
          () => tables = _Tables(),
        ),
        desktopServiceStatusProvider.overrideWith((ref) => statuses.stream),
      ],
    );
    container
      ..listen(networkServersPushProvider, (_, _) {})
      ..listen(desktopServiceStatusProvider, (_, _) {});
    await ProviderGeoTablesStore(() async => root)
        .write((kind: RuleKind.geoip, digest: digest), table);
  });

  tearDown(() async {
    container.dispose();
    await client.dispose();
    await channel.dispose();
    await statuses.close();
    root.deleteSync(recursive: true);
  });

  Future<void> settle() async {
    for (var round = 0; round < 50; round++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('a table the servers name reaches the service before they do', () async {
    service.unanswered.add(ServiceProtocol.methodGeoUploadCommit);

    container.read(_live.notifier).wants(listed);
    await settle();
    expect(channel.networkServersSent, isEmpty);
    service.release();
    await settle();

    final install = service.requests.singleWhere(
      (request) => request['method'] == ServiceProtocol.methodGeoExtraInstall,
    );
    expect(
      service.uploaded(install['params']! as Map<String, Object?>, 'upload'),
      table,
    );
    expect(channel.networkServersSent, [jsonDecode(listed)]);
  });

  test('a rule list the servers name reaches the service before they do, '
      'however late it is taken', () async {
    final list = writeRuleList(names: ['cdn.example'], zones: const []);
    final named = list.description.digest;
    await RuleListStore(() async => root).write(named, list.file);
    final servers = jsonEncode([
      <String, Object?>{
        'transport': 'cellular',
        'config': <String, Object?>{
          'domainRules': [
            <String, Object?>{
              'kind': 'list',
              'value': named,
              'direction': 'bypass',
            },
          ],
        },
      },
    ]);
    service.unanswered.add(ServiceProtocol.methodRuleListsInstall);

    container.read(_live.notifier).wants(servers);
    await service.heard(ServiceProtocol.methodRuleListsInstall);
    await settle();
    expect(channel.networkServersSent, isEmpty);
    service.release();
    await settle();
    expect(channel.networkServersSent, isEmpty);

    statuses.add(ServiceStatus.ready);
    await settle();

    expect(service.ruleLists, {named});
    expect(channel.networkServersSent, [jsonDecode(servers)]);
  });

  test('servers of the session before, still waiting for their table, do not '
      'go to the one raised meanwhile', () async {
    service.unanswered.add(ServiceProtocol.methodGeoUploadCommit);
    container.read(_live.notifier).wants(listed);
    await service.heard(ServiceProtocol.methodGeoUploadCommit);

    container.read(runningTunnelConfigProvider.notifier).started(
      const <String, Object?>{ConfigKeys.networkServers: <Object?>[]},
    );
    container.read(_live.notifier).wants('[]');
    service.release();
    await settle();

    expect(channel.networkServersSent, isEmpty);
  });

  test('a table the service holds may be damaged here', () async {
    service.extraTables = <String, Object?>{
      'tables': [
        <String, Object?>{'kind': RuleKind.geoip.name, 'digest': digest},
      ],
    };
    File(
      '${root.path}/${ProviderGeoTablesStore.directoryName}/'
      '${ProviderGeoTablesStore.fileName(RuleKind.geoip, digest)}',
    ).writeAsStringSync('');

    container.read(_live.notifier).wants(listed);
    await settle();

    expect(channel.networkServersSent, [jsonDecode(listed)]);
  });

  test('servers whose table the service refused are not handed over, and '
      'go with the next change', () async {
    await client.call(ServiceProtocol.methodGeoExtraStatus);
    service.nextError = const ServiceError(
      ServiceErrorCode.geoTables,
      'geo_tables',
    );

    container.read(_live.notifier).wants(listed);
    await settle();
    expect(channel.networkServersSent, isEmpty);

    container.read(_live.notifier).wants('[]');
    await settle();
    container.read(_live.notifier).wants(listed);
    await settle();

    expect(channel.networkServersSent.last, jsonDecode(listed));
  });

  Future<void> refusedOnce() async {
    await client.call(ServiceProtocol.methodGeoExtraStatus);
    service.nextError = const ServiceError(
      ServiceErrorCode.geoTables,
      'geo_tables',
    );
    container.read(_live.notifier).wants(listed);
    await settle();
    expect(channel.networkServersSent, isEmpty);
  }

  test('servers whose table the service refused go once it returns', () async {
    await refusedOnce();

    statuses.add(ServiceStatus.ready);
    await settle();

    expect(channel.networkServersSent, [jsonDecode(listed)]);
  });

  group('servers no session took', () {
    final plain = jsonEncode([
      <String, Object?>{'transport': 'cellular', 'config': <String, Object?>{}},
    ]);

    test('go again once a session reports up, and only until one takes '
        'them', () async {
      channel.networkServersTaken = false;
      container.read(_live.notifier).wants(plain);
      await settle();
      expect(channel.networkServersSent, [jsonDecode(plain)]);

      channel
        ..networkServersTaken = true
        ..emitStatus(ConnectionStatus.connected);
      await settle();
      channel.emitStatus(ConnectionStatus.connected);
      await settle();

      expect(channel.networkServersSent, hasLength(2));
    });

    test('go again when the owner comes up while the refused hand-over is '
        'unanswered', () async {
      final held = channel.networkServersHeld = Completer<void>();
      channel.networkServersTaken = false;
      container.read(_live.notifier).wants(plain);
      await settle();
      channel.emitStatus(ConnectionStatus.connected);
      await settle();
      channel
        ..networkServersHeld = null
        ..networkServersTaken = true;
      held.complete();
      await settle();

      expect(channel.networkServersSent, hasLength(2));
    });

    test('go again to the session raised while the one before was '
        'taking them', () async {
      final held = channel.networkServersHeld = Completer<void>();
      container.read(_live.notifier).wants(plain);
      await settle();
      container
          .read(runningTunnelConfigProvider.notifier)
          .started(const <String, Object?>{});
      channel.networkServersHeld = null;
      held.complete();
      await settle();

      expect(channel.networkServersSent, hasLength(2));
    });

    test('are replaced by those of the session raised while they were on '
        'their way', () async {
      final held = channel.networkServersHeld = Completer<void>();
      container.read(_live.notifier).wants(plain);
      await settle();
      container.read(runningTunnelConfigProvider.notifier).started(
        const <String, Object?>{ConfigKeys.networkServers: <Object?>[]},
      );
      container.read(_live.notifier).wants('[]');
      channel.networkServersHeld = null;
      held.complete();
      await settle();
      channel.emitStatus(ConnectionStatus.connected);
      await settle();

      expect(channel.networkServersSent, [jsonDecode(plain), <Object?>[]]);
    });

    test('are taken back once no longer wanted, as the session may have '
        'them', () async {
      container
          .read(runningTunnelConfigProvider.notifier)
          .started(const <String, Object?>{});
      channel.networkServersTaken = false;
      container.read(_live.notifier).wants(plain);
      await settle();
      channel.networkServersTaken = true;

      container.read(_live.notifier).wants('[]');
      await settle();

      expect(channel.networkServersSent, [jsonDecode(plain), <Object?>[]]);
    });

    test('go again to the session raised after the one that took '
        'them', () async {
      container.read(_live.notifier).wants(plain);
      await settle();
      channel.emitStatus(ConnectionStatus.connected);
      await settle();
      expect(channel.networkServersSent, hasLength(1));

      container
          .read(runningTunnelConfigProvider.notifier)
          .started(const <String, Object?>{});
      channel.emitStatus(ConnectionStatus.connected);
      await settle();

      expect(channel.networkServersSent, hasLength(2));
    });
  });

  test('servers whose table the service refused go once a table '
      'arrives', () async {
    await refusedOnce();

    container.read(providerGeoTablesControllerProvider);
    tables.arrive();
    await settle();

    expect(channel.networkServersSent, [jsonDecode(listed)]);
  });
}
