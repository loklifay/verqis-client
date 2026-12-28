import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/geo/geo_table_format.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/domain/traffic/rule_list.dart';

Uint8List _file(String text) => Uint8List.fromList(ascii.encode(text));

void main() {
  /// The file `server/netkit/rulelist` writes, which every engine reads.
  group('the shared sample', () {
    const root = 'server/netkit/rulelist/testdata';

    test('is what the same values write, and has its digest', () {
      final written = writeRuleList(
        names: [
          'example.com',
          'ADS.example.net.',
          '_dmarc.example.org',
          'example.com',
        ],
        zones: ['xn--e1afmkfd.xn--p1ai', 'example.com'],
      );

      expect(written.file, File('$root/sample.list').readAsBytesSync());
      expect(
        written.description.digest,
        File('$root/sample.sha256').readAsStringSync().trim(),
      );
    });
  });

  group('writing a list', () {
    test('its description counts names and zones by depth', () {
      final written = writeRuleList(
        names: ['a.example.com', 'b.example.com'],
        zones: ['example.com', 'example.net', 'deep.example.org', 'ru'],
      );

      expect(
        written.description,
        RuleListFile(
          digest: written.description.digest,
          names: 2,
          zones: {1: 1, 2: 2, 3: 1},
        ),
      );
    });

    test('its table holds a category per tier', () {
      final written = writeRuleList(
        names: ['a.example.com'],
        zones: ['example.com', 'example.net', 'deep.example.org'],
      );

      expect(geoSiteCodes(written.table), <String, int>{
        ruleListNamesCode.toUpperCase(): 1,
        ruleListZonesCode(2).toUpperCase(): 2,
        ruleListZonesCode(3).toUpperCase(): 1,
      });
    });

    test('a list without names has no category of names', () {
      final written = writeRuleList(names: const [], zones: ['example.com']);

      expect(geoSiteCodes(written.table).keys, ['ZONES-2']);
    });

    test('reads back as the names and zones it was written from', () {
      final written = writeRuleList(
        names: ['a.example.com'],
        zones: ['example.com'],
      );

      final index = parseRuleList(written.file);
      expect(index?.names, {'a.example.com'});
      expect(index?.zones, {'example.com'});
    });
  });

  group('reading a list', () {
    test('an empty list is the header alone', () {
      expect(parseRuleList(_file('$ruleListHeader\n'))?.names, isEmpty);
    });

    test('what the engines refuse is not read either', () {
      for (final text in [
        '=example.com\n',
        '$ruleListHeader\n=example.com',
        '$ruleListHeader\n=b.example\n=a.example\n',
        '$ruleListHeader\n=a.example\n=a.example\n',
        '$ruleListHeader\nexample.com\n',
        '$ruleListHeader\n=\n',
      ]) {
        expect(parseRuleList(_file(text)), isNull, reason: text);
      }
      expect(
        parseRuleList(
          Uint8List.fromList([...utf8.encode('$ruleListHeader\n=рф\n')]),
        ),
        isNull,
      );
    });
  });
}
