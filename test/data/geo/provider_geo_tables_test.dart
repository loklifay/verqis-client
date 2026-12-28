import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/digest.dart';
import 'package:verqis_client/data/geo/provider_geo_store.dart';
import 'package:verqis_client/data/geo/provider_geo_tables.dart';
import 'package:verqis_client/data/net/https_fetch.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

import 'geo_table_format_test.dart' show country, table;

TrafficRule _country(String code) => TrafficRule(
  kind: RuleKind.geoip,
  value: code,
  direction: RuleDirection.bypass,
);

void main() {
  late Directory root;
  late ProviderGeoTablesStore store;
  final whole = table(<Uint8List>[
    country('RU', ranges: 3),
    country('US', ranges: 2),
  ]);
  final url = Uri.parse('https://example.com/geoip.dat');
  final fetched = <Uri>[];
  late Uint8List? answer;

  Future<HttpsBytes> fetch(Uri address, RuleKind kind) async {
    fetched.add(address);
    return (
      bytes: answer,
      headers: const <String, String>{},
      failure: answer == null ? HttpsFetchFailure.unreachable : null,
    );
  }

  ProviderRuleSet declared({String? sha256, List<TrafficRule>? rules}) =>
      ProviderRuleSet(
        rules: rules ?? [_country('ru'), _country('by')],
        tables: [
          ProviderGeoTable(
            kind: RuleKind.geoip,
            url: url,
            sha256: sha256 ?? sha256Hex(whole),
          ),
        ],
      );

  setUp(() {
    root = Directory.systemTemp.createTempSync('provider-geo');
    store = ProviderGeoTablesStore(() async => root);
    fetched.clear();
    answer = whole;
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('a version arrives cut to its codes, named by the cut', () async {
    final read = await prepareProviderRuleSet(
      declared(),
      fetch: fetch,
      store: store,
    );

    final set = read.set;
    final digest = set?.tables.single.digest;
    final kept = table(<Uint8List>[country('RU', ranges: 3)]);
    expect(read.refusal, isNull);
    expect(digest, sha256Hex(kept));
    expect(set?.absent, {_country('by')});
    expect(set?.rules.map((rule) => rule.table), [digest, digest]);
    expect(await store.held(), {(kind: RuleKind.geoip, digest: digest)});
    expect(
      await store.read((kind: RuleKind.geoip, digest: digest ?? '')),
      kept,
    );
  });

  test(
    'a table that is not the one its digest names refuses the set',
    () async {
      final read = await prepareProviderRuleSet(
        declared(sha256: 'a' * 64),
        fetch: fetch,
        store: store,
      );

      expect(
        read.refusal,
        const ProviderRulesRefusal(
          ProviderRulesRefusalReason.tableMismatch,
          value: 'geoip',
        ),
      );
      expect(await store.held(), isEmpty);
    },
  );

  test(
    'a table that does not arrive refuses the set until asked again',
    () async {
      answer = null;

      final read = await prepareProviderRuleSet(
        declared(),
        fetch: fetch,
        store: store,
      );

      expect(read.refusal?.reason, ProviderRulesRefusalReason.tableUnreachable);
      expect(read.set, isNull);
    },
  );

  test('a set with no tables of its own is taken as it is', () async {
    final set = ProviderRuleSet(rules: [_country('ru')]);

    final read = await prepareProviderRuleSet(set, fetch: fetch, store: store);

    expect(identical(read.set, set), isTrue);
    expect(fetched, isEmpty);
  });

  test('a held table gone missing comes back only as the same cut', () async {
    final set =
        (await prepareProviderRuleSet(
          declared(),
          fetch: fetch,
          store: store,
        )).set ??
        fail('the table did not arrive');
    await store.retain(const {});

    expect(
      await restoreProviderTable(
        set,
        set.tables.single,
        fetch: fetch,
        store: store,
      ),
      isTrue,
    );
    expect(await store.held(), hasLength(1));

    final moved = ProviderRuleSet(rules: [_country('us')], tables: set.tables);
    await store.retain(const {});
    expect(
      await restoreProviderTable(
        moved,
        set.tables.single,
        fetch: fetch,
        store: store,
      ),
      isFalse,
    );
    expect(await store.held(), isEmpty);
  });

  test('the tidying keeps only what is named', () async {
    final kept = (kind: RuleKind.geoip, digest: 'a' * 64);
    final dropped = (kind: RuleKind.geosite, digest: 'b' * 64);
    await store.write(kept, Uint8List.fromList([1]));
    await store.write(dropped, Uint8List.fromList([2]));
    File('${root.path}/${ProviderGeoTablesStore.directoryName}/x.partial')
        .writeAsBytesSync([3]);

    await store.retain({kept});

    expect(await store.held(), {kept});
    expect(
      Directory('${root.path}/${ProviderGeoTablesStore.directoryName}')
          .listSync(),
      hasLength(1),
    );
  });

  test('a running config names its tables by file and by rule', () {
    final config =
        '{"routing":"ext:../geo-provider/geosite-${'c' * 64}.dat:google",'
        '"domainRules":[{"kind":"geoip","value":"ru","table":"${'d' * 64}"},'
        '{"kind":"geosite","value":"ads","direction":"block",'
        '"table":"${'e' * 64}"}],'
        '"networkServers":[{"config":{"domainRules":['
        '{"kind":"geosite","value":"cn","table":"${'f' * 64}"}]}}]}';

    expect(providerTablesInConfig(config), {
      (kind: RuleKind.geosite, digest: 'c' * 64),
      (kind: RuleKind.geoip, digest: 'd' * 64),
      (kind: RuleKind.geosite, digest: 'e' * 64),
      (kind: RuleKind.geosite, digest: 'f' * 64),
    });
  });
}
