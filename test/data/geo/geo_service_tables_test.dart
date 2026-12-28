import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/digest.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/geo/geo_service_tables.dart';
import 'package:verqis_client/data/geo/geo_sets.dart';
import 'package:verqis_client/data/geo/geo_store.dart';
import 'package:verqis_client/data/geo/geo_tables.dart';
import 'package:verqis_client/data/geo/provider_geo_store.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/rule_list_store.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

import '../desktop/fake_service.dart';

PreparedGeoTables tables() {
  final geoip = Uint8List.fromList(<int>[1, 2, 3]);
  final geosite = Uint8List.fromList(<int>[4, 5, 6, 7]);
  return PreparedGeoTables(
    geoip: geoip,
    geosite: geosite,
    archive: Uint8List(0),
    manifest: GeoTablesManifest(
      downloadedAt: DateTime.utc(2026, 9, 17),
      geoipRelease: '202609050329',
      geositeRelease: '20260914091725',
      geoipDigest: 'a' * 64,
      geositeDigest: 'b' * 64,
      archiveDigest: 'c' * 64,
      geoipBytes: geoip.length,
      geositeBytes: geosite.length,
      archiveBytes: 0,
      sets: const GeoSets(countries: <String>['ru'], categories: <String>[]),
    ),
  );
}

List<String> methodsOf(FakeService service) => <String>[
  for (final request in service.requests)
    if (request['method'] case final String method)
      if (method != ServiceProtocol.methodVersion &&
          method != ServiceProtocol.methodSubscribe)
        method,
];

void main() {
  late Directory root;
  late GeoTablesStore store;
  late FakeService service;
  late ServiceClient client;

  setUp(() {
    root = Directory.systemTemp.createTempSync('geo-mirror');
    store = GeoTablesStore(() async => root);
    service = FakeService();
    client = ServiceClient(service.connect);
  });

  tearDown(() async {
    await client.dispose();
    root.deleteSync(recursive: true);
  });

  test('a service holding nothing is given what this device has', () async {
    final prepared = tables();
    await store.install(prepared);

    final mirrored = await mirrorGeoTablesToService(
      ServiceGeoTables(client),
      store,
    );

    expect(mirrored, isA<Success<void>>());
    expect(methodsOf(service), <String>[
      ServiceProtocol.methodGeoStatus,
      for (var table = 0; table < 2; table++) ...<String>[
        ServiceProtocol.methodGeoUploadBegin,
        ServiceProtocol.methodGeoUploadChunk,
        ServiceProtocol.methodGeoUploadCommit,
      ],
      ServiceProtocol.methodGeoInstall,
    ]);
    final sent = service.requests.last['params']! as Map<String, Object?>;
    expect(service.uploaded(sent, 'geoip'), prepared.geoip);
    expect(service.uploaded(sent, 'geosite'), prepared.geosite);
  });

  test(
    'a table past one request goes over in pieces closed by its digest',
    () async {
      final table = Uint8List(ServiceGeoTables.uploadPieceBytes + 3)
        ..[0] = 1
        ..[ServiceGeoTables.uploadPieceBytes + 2] = 2;

      await ServiceGeoTables(
        client,
      ).installExtra((kind: RuleKind.geoip, digest: sha256Hex(table)), table);

      List<Map<String, Object?>> paramsOf(String method) => [
        for (final request in service.requests)
          if (request['method'] == method)
            request['params']! as Map<String, Object?>,
      ];
      final pieces = paramsOf(ServiceProtocol.methodGeoUploadChunk);
      expect(pieces.map((piece) => piece['offset']), <int>[
        0,
        ServiceGeoTables.uploadPieceBytes,
      ]);
      expect(paramsOf(ServiceProtocol.methodGeoUploadBegin).single, {
        'size': table.length,
      });
      expect(
        paramsOf(ServiceProtocol.methodGeoUploadCommit).single['sha256'],
        sha256Hex(table),
      );
      final installed = paramsOf(ServiceProtocol.methodGeoExtraInstall).single;
      expect(installed['kind'], 'geoip');
      expect(service.uploaded(installed, 'upload'), table);
    },
  );

  test('a service holding the same tables is told nothing', () async {
    final prepared = tables();
    await store.install(prepared);
    service.geoTables = <String, Object?>{
      'geoip': prepared.manifest.geoipDigest,
      'geosite': prepared.manifest.geositeDigest,
    };

    await mirrorGeoTablesToService(ServiceGeoTables(client), store);

    expect(methodsOf(service), <String>[ServiceProtocol.methodGeoStatus]);
  });

  test('a service holding other tables is given these', () async {
    await store.install(tables());
    service.geoTables = <String, Object?>{
      'geoip': 'c' * 64,
      'geosite': 'd' * 64,
    };

    await mirrorGeoTablesToService(ServiceGeoTables(client), store);

    expect(methodsOf(service).last, ServiceProtocol.methodGeoInstall);
  });

  test('tables taken off the device are taken off the service', () async {
    service.geoTables = <String, Object?>{
      'geoip': 'c' * 64,
      'geosite': 'd' * 64,
    };

    await mirrorGeoTablesToService(ServiceGeoTables(client), store);

    expect(methodsOf(service), <String>[
      ServiceProtocol.methodGeoStatus,
      ServiceProtocol.methodGeoRemove,
    ]);
  });

  group('a local copy that cannot be read leaves the service its own', () {
    for (final (name, spoil) in <(String, void Function())>[
      (
        'an unreadable manifest',
        () =>
            File('${root.path}/${GeoTablesStore.directoryName}/manifest.json')
                .writeAsStringSync('{'),
      ),
      (
        'a table gone from beside its manifest',
        () => File(
          '${root.path}/${GeoTablesStore.directoryName}/'
          '${GeoTableSource.geosite.stored}',
        ).deleteSync(),
      ),
    ]) {
      test(name, () async {
        await store.install(tables());
        service.geoTables = <String, Object?>{
          'geoip': 'a' * 64,
          'geosite': 'b' * 64,
        };
        spoil();

        final mirrored = await mirrorGeoTablesToService(
          ServiceGeoTables(client),
          store,
        );

        expect(
          (mirrored as Failure<void>).failure,
          const GeoTablesFailure(GeoTablesFailureReason.storageFailed),
        );
        expect(
          methodsOf(service),
          isNot(contains(ServiceProtocol.methodGeoRemove)),
        );
      });
    }
  });

  test(
    'a device with no tables and a service with none says nothing',
    () async {
      await mirrorGeoTablesToService(ServiceGeoTables(client), store);

      expect(methodsOf(service), <String>[ServiceProtocol.methodGeoStatus]);
    },
  );

  test(
    'a service that refuses the tables is one failure, not an exception',
    () async {
      await store.install(tables());
      service.nextError = const ServiceError(
        ServiceErrorCode.geoTables,
        'geo_tables',
      );

      final mirrored = await mirrorGeoTablesToService(
        ServiceGeoTables(client),
        store,
      );

      expect(
        (mirrored as Failure<void>).failure,
        const GeoTablesFailure(GeoTablesFailureReason.serviceRefused),
      );
    },
  );

  test('a refused upload sends no piece', () async {
    await client.call(ServiceProtocol.methodGeoStatus);
    service.requests.clear();
    service.nextError = const ServiceError(
      ServiceErrorCode.geoTables,
      'geo_tables',
    );

    await expectLater(
      ServiceGeoTables(client).install(tables().geoip, tables().geosite),
      throwsA(isA<AppFailure>()),
    );

    expect(methodsOf(service), <String>[ServiceProtocol.methodGeoUploadBegin]);
  });

  test('a half cut to no set goes over as an empty upload', () async {
    final geoip = tables().geoip;

    await ServiceGeoTables(client).install(geoip, Uint8List(0));

    final sent = service.requests.last['params']! as Map<String, Object?>;
    expect(service.uploaded(sent, 'geoip'), geoip);
    expect(service.uploaded(sent, 'geosite'), isEmpty);
    final commits = [
      for (final request in service.requests)
        if (request['method'] == ServiceProtocol.methodGeoUploadCommit)
          (request['params']! as Map<String, Object?>)['sha256'],
    ];
    expect(commits.last, sha256Hex(const <int>[]));
    expect(
      methodsOf(service)
          .where((method) => method == ServiceProtocol.methodGeoUploadChunk),
      hasLength(1),
    );
  });

  group('a provider table a session names', () {
    final table = Uint8List.fromList(<int>[9, 8, 7]);
    final ProviderGeoTableKey key = (
      kind: RuleKind.geoip,
      digest: sha256Hex(table),
    );
    late ProviderGeoTablesStore providerStore;

    setUp(() {
      providerStore = ProviderGeoTablesStore(() async => root);
    });

    test('goes over when the service lacks it', () async {
      await providerStore.write(key, table);

      await handProviderTablesToService(
        ServiceGeoTables(client),
        providerStore,
        {key},
      );

      final install = service.requests.singleWhere(
        (request) => request['method'] == ServiceProtocol.methodGeoExtraInstall,
      );
      expect(
        service.uploaded(install['params']! as Map<String, Object?>, 'upload'),
        table,
      );
    });

    test('is a failure of its own when this device lost it', () async {
      await expectLater(
        handProviderTablesToService(ServiceGeoTables(client), providerStore, {
          key,
        }),
        throwsA(const ConfigFailure(ConfigFailureReason.providerTableMissing)),
      );
    });

    for (final (name, stored) in <(String, List<int>)>[
      ('emptied', const <int>[]),
      ('replaced by other bytes', const <int>[1, 2, 3]),
    ]) {
      test('is a failure of its own when the copy here was $name', () async {
        await providerStore.write(key, table);
        File(
          '${root.path}/${ProviderGeoTablesStore.directoryName}/'
          '${ProviderGeoTablesStore.fileName(key.kind, key.digest)}',
        ).writeAsBytesSync(stored);

        await expectLater(
          handProviderTablesToService(ServiceGeoTables(client), providerStore, {
            key,
          }),
          throwsA(
            const ConfigFailure(ConfigFailureReason.providerTableMissing),
          ),
        );
        expect(
          methodsOf(service),
          isNot(contains(ServiceProtocol.methodGeoExtraInstall)),
        );
      });
    }

    test(
      'is a failure of its own when the service stores another table',
      () async {
        await providerStore.write(key, table);
        service.extraDigest = 'e' * 64;

        await expectLater(
          handProviderTablesToService(ServiceGeoTables(client), providerStore, {
            key,
          }),
          throwsA(
            const ConfigFailure(ConfigFailureReason.providerTableNotHanded),
          ),
        );
      },
    );

    test('is a failure of its own when the service refuses it', () async {
      await providerStore.write(key, table);
      service.nextError = const ServiceError(
        ServiceErrorCode.geoTables,
        'geo_tables',
      );

      await expectLater(
        handProviderTablesToService(ServiceGeoTables(client), providerStore, {
          key,
        }),
        throwsA(
          const ConfigFailure(ConfigFailureReason.providerTableNotHanded),
        ),
      );
    });
  });

  group('a rule list a session names', () {
    final written = writeRuleList(names: ['cdn.example'], zones: ['example']);
    final digest = written.description.digest;
    late RuleListStore listStore;

    setUp(() {
      listStore = RuleListStore(() async => root);
    });

    test('goes over when the service lacks it', () async {
      await listStore.write(digest, written.file);

      await handRuleListsToService(ServiceRuleLists(client), listStore, {
        digest,
      });

      final install = service.requests.singleWhere(
        (request) =>
            request['method'] == ServiceProtocol.methodRuleListsInstall,
      );
      expect(
        service.uploaded(install['params']! as Map<String, Object?>, 'upload'),
        written.file,
      );
      expect(service.ruleLists, {digest});
    });

    test('is not sent again to a service that holds it', () async {
      await listStore.write(digest, written.file);
      service.ruleLists = {digest};

      await handRuleListsToService(ServiceRuleLists(client), listStore, {
        digest,
      });

      expect(methodsOf(service), [ServiceProtocol.methodRuleListsStatus]);
    });

    test('is a failure of its own when this device lost it', () async {
      await expectLater(
        handRuleListsToService(ServiceRuleLists(client), listStore, {digest}),
        throwsA(const ConfigFailure(ConfigFailureReason.ruleListMissing)),
      );
    });

    test('is a failure of its own when the service refuses it', () async {
      await listStore.write(digest, written.file);
      service.nextError = const ServiceError(
        ServiceErrorCode.geoTables,
        'geo_tables',
      );

      await expectLater(
        handRuleListsToService(ServiceRuleLists(client), listStore, {digest}),
        throwsA(const ConfigFailure(ConfigFailureReason.ruleListNotHanded)),
      );
    });

    test('a service from before the lists says it keeps none', () async {
      service.ruleLists = null;

      expect(await ServiceRuleLists(client).held(), isNull);
      await handRuleListsToService(ServiceRuleLists(client), listStore, {
        digest,
      });
      expect(methodsOf(service), [
        ServiceProtocol.methodRuleListsStatus,
        ServiceProtocol.methodRuleListsStatus,
      ]);
    });

    test('the service drops what nothing here names', () async {
      service.ruleLists = {digest, 'f' * 64};

      await retainRuleListsInService(ServiceRuleLists(client), {digest});

      expect(service.ruleLists, {digest});
    });
  });
}
