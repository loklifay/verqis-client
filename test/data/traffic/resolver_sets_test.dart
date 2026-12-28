import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/geo/geo_table_format.dart';
import 'package:verqis_client/data/traffic/resolver_sets.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/rule_list_index.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

void main() {
  final written = writeRuleList(
    names: ['a.example.com'],
    zones: ['example.net'],
  );
  final digest = written.description.digest;

  group('the lists asked about names with a resolver of their own', () {
    TrafficPolicy asking(List<String> names) => TrafficPolicy(
      rulesEnabled: true,
      rules: [
        TrafficRule(
          kind: RuleKind.list,
          value: digest,
          direction: RuleDirection.tunnel,
        ),
      ],
      resolverRules: [
        for (final name in names)
          ResolverRule(kind: RuleKind.zone, value: name, resolver: '9.9.9.9'),
      ],
    );

    test('come back with the entries that hold them alone', () async {
      final held = await resolverSetsOf(
        [
          asking(['a.example.com']),
          asking(['git.example.net', 'elsewhere.org']),
        ],
        lists: (_) async => written.file,
        categories: (_) async => null,
      );

      expect(held.lists(digest)?.names, {'a.example.com'});
      expect(held.lists(digest)?.zones, {'example.net'});
      expect(held.lists(digest)?.specificityOf('elsewhere.org'), isNull);
    });

    for (final (name, read) in <(String, RuleListReader)>[
      ('missing', (_) async => null),
      ('damaged', (_) async => Uint8List.fromList([1, 2, 3])),
      ('unreadable', (_) async => throw StateError('no disk')),
    ]) {
      test('answer nothing for a file that is $name', () async {
        final held = await resolverSetsOf(
          [
            asking(['a.example.com']),
          ],
          lists: read,
          categories: (_) async => null,
        );

        expect(held.lists(digest), isNull);
      });
    }

    test('are not read where nobody has a resolver', () {
      expect(asksResolverSets([asking(const [])]), isFalse);
      expect(
        asksResolverSets([
          asking(const ['a.example.com']),
        ]),
        isTrue,
      );
    });
  });

  group('the categories asked about names with a resolver of their own', () {
    final provider = 'a' * 64;
    final policy = TrafficPolicy(
      rulesEnabled: true,
      rules: [
        const TrafficRule(
          kind: RuleKind.geosite,
          value: 'work',
          direction: RuleDirection.tunnel,
        ),
        TrafficRule(
          kind: RuleKind.geosite,
          value: 'theirs',
          direction: RuleDirection.bypass,
          table: provider,
        ),
      ],
      resolverRules: const [
        ResolverRule(
          kind: RuleKind.zone,
          value: 'git.example.net',
          resolver: '9.9.9.9',
        ),
      ],
    );
    final device = encodeGeoSiteTable({
      'WORK': [(GeoSiteMatch.zone, 'example.net')],
    });
    final theirs = encodeGeoSiteTable({
      'THEIRS': [(GeoSiteMatch.name, 'git.example.net')],
    });

    test('each answer from the table its rule names', () async {
      final held = await resolverSetsOf(
        [policy],
        lists: (_) async => null,
        categories: (digest) async => digest == provider ? theirs : device,
      );

      expect(held.categories('work', null, 'git.example.net'), isTrue);
      expect(held.categories('theirs', provider, 'git.example.net'), isTrue);
      expect(held.categories('theirs', null, 'git.example.net'), isFalse);
    });

    for (final (name, read) in <(String, GeoSiteReader)>[
      ('missing', (_) async => null),
      ('damaged', (_) async => Uint8List.fromList([1, 2, 3])),
      ('unreadable', (_) async => throw StateError('no disk')),
    ]) {
      test('leave the other table alone when one is $name', () async {
        final held = await resolverSetsOf(
          [policy],
          lists: (_) async => null,
          categories: (digest) async =>
              digest == provider ? theirs : await read(digest),
        );

        expect(held.categories('work', null, 'git.example.net'), isFalse);
        expect(held.categories('theirs', provider, 'git.example.net'), isTrue);
      });
    }
  });
}
