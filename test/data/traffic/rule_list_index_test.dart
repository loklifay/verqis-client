import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/rule_list_index.dart';
import 'package:verqis_client/data/traffic/site_list_codec.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

void main() {
  final written = writeRuleList(
    names: ['a.example.com'],
    zones: ['example.net'],
  );
  final digest = written.description.digest;

  test('a file is read into what it holds', () async {
    final index = await loadRuleListIndex(
      (asked) async => asked == digest ? written.file : null,
      digest,
    );

    expect(index?.names, {'a.example.com'});
    expect(index?.zones, {'example.net'});
  });

  test('a missing file or one that is not the one named is unknown', () async {
    expect(await loadRuleListIndex((_) async => null, digest), isNull);
    expect(
      await loadRuleListIndex(
        (_) async => Uint8List.fromList([...written.file, ...written.file]),
        digest,
      ),
      isNull,
    );
  });

  group('searching a list', () {
    final index = parseRuleList(
      writeRuleList(
        names: ['mail.example.com', 'xn--e1afmkfd.xn--p1ai'],
        zones: ['example.com', 'example.org'],
      ).file,
    )!;

    test('zones come first, as the file holds them', () {
      final found = matchRuleList(index, 'example');

      expect(found.entries, [
        (value: 'example.com', zone: true),
        (value: 'example.org', zone: true),
        (value: 'mail.example.com', zone: false),
      ]);
      expect(found.total, 3);
    });

    test('a capped answer still counts every match', () {
      final found = matchRuleList(index, 'example', limit: 1);

      expect(found.entries, [(value: 'example.com', zone: true)]);
      expect(found.total, 3);
    });

    test('a name typed in Cyrillic or as a zone finds its entry', () {
      expect(matchRuleList(index, 'Пример.рф').entries, [
        (value: 'xn--e1afmkfd.xn--p1ai', zone: false),
      ]);
      expect(matchRuleList(index, '*.example.org').total, 1);
    });

    test('a query nothing holds finds nothing', () {
      expect(matchRuleList(index, 'absent').total, 0);
    });
  });

  group('a list written out for a format with no lists', () {
    final listRule = TrafficRule(
      kind: RuleKind.list,
      value: digest,
      direction: RuleDirection.bypass,
      enabled: false,
      groupId: 'ads',
    );
    const inline = TrafficRule(
      kind: RuleKind.ip,
      value: '203.0.113.0/24',
      direction: RuleDirection.bypass,
    );

    test(
      'becomes its zones and names, with its way, switch and group',
      () async {
        final rules = await expandRuleLists([
          listRule,
          inline,
        ], (asked) async => asked == digest ? written.file : null);

        expect(rules, [
          const TrafficRule(
            kind: RuleKind.zone,
            value: 'example.net',
            direction: RuleDirection.bypass,
            enabled: false,
            groupId: 'ads',
          ),
          const TrafficRule(
            kind: RuleKind.domain,
            value: 'a.example.com',
            direction: RuleDirection.bypass,
            enabled: false,
            groupId: 'ads',
          ),
          inline,
        ]);
        expect(rules.first.groupId, 'ads');
        expect(rules.first.enabled, isFalse);
      },
    );

    test('reaches a site list as the same entries one by one would', () async {
      const name = TrafficRule(
        kind: RuleKind.domain,
        value: 'example.ru',
        direction: RuleDirection.bypass,
      );
      const resolved = {
        'example.ru': ['198.51.100.1'],
      };
      final absent = TrafficRule(
        kind: RuleKind.list,
        value: 'f' * 64,
        direction: RuleDirection.bypass,
      );
      final rules = [name, listRule, absent, inline, listRule];
      Future<Uint8List?> read(String asked) async =>
          asked == digest ? written.file : null;

      final files = await readRuleListFiles(rules, read);
      final export = await encodeExpandedSiteList(
        rules,
        files: files,
        resolved: resolved,
      );

      expect(files.keys, [digest]);
      expect(
        export,
        encodeSiteList(await expandRuleLists(rules, read), resolved: resolved),
      );
      expect(export.written, 6);
      expect(export.disabled, 4);
      expect(export.skipped, 1, reason: 'the list with no file');
    });

    test('is skipped where its file is not the one named', () async {
      final export = await encodeExpandedSiteList(
        [listRule, inline],
        files: {
          digest: Uint8List.fromList([...written.file, ...written.file]),
        },
      );

      expect(export.written, 1);
      expect(export.skipped, 1);
    });

    test('stays a list where its file does not read', () async {
      expect(await expandRuleLists([listRule, inline], (_) async => null), [
        listRule,
        inline,
      ]);
    });
  });
}
