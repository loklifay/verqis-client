import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/geo/geo_table_format.dart';

/// One length-delimited field: the key, the length and the bytes.
Uint8List field(int number, List<int> value) =>
    Uint8List.fromList(<int>[number << 3 | 2, value.length, ...value]);

Uint8List text(int number, String value) => field(number, value.codeUnits);

/// One `GeoIP` record, with nothing inside a range.
Uint8List country(String code, {int ranges = 0}) => field(1, <int>[
  ...text(1, code),
  for (var range = 0; range < ranges; range++) ...field(2, <int>[1, 2, 3, 4]),
]);

/// One `GeoSite` record: the code, then a name per domain, each with the
/// attributes it is tagged with.
Uint8List category(String code, {List<List<String>> names = const []}) =>
    field(1, <int>[
      ...text(1, code),
      for (final attributes in names)
        ...field(2, <int>[
          ...text(2, 'example.com'),
          for (final attribute in attributes)
            ...field(3, <int>[...text(1, attribute)]),
        ]),
    ]);

Uint8List table(List<Uint8List> records) =>
    Uint8List.fromList(records.expand((record) => record).toList());

void main() {
  group('cutting a table down', () {
    test('only the asked sets survive, byte for byte', () {
      final ru = country('RU', ranges: 3);
      final us = country('US', ranges: 2);
      final private = country('PRIVATE', ranges: 1);

      final trimmed = trimGeoTable(
        table(<Uint8List>[ru, us, private]),
        <String>['ru', 'private'],
      );

      expect(trimmed, table(<Uint8List>[ru, private]));
    });

    test('a table of categories is cut the same way', () {
      final ads = category('CATEGORY-ADS-ALL');
      final google = category('GOOGLE');

      final trimmed = trimGeoTable(table(<Uint8List>[ads, google]), <String>[
        'google',
      ]);

      expect(trimmed, google);
    });

    test('a category named with an attribute keeps its record', () {
      final google = category(
        'GOOGLE',
        names: <List<String>>[
          <String>['ads'],
        ],
      );

      expect(
        trimGeoTable(table(<Uint8List>[google]), <String>['google@ads']),
        google,
      );
    });

    test('the codes are matched whatever case either side is written in', () {
      final ru = country('RU');

      expect(trimGeoTable(table(<Uint8List>[ru]), <String>['RU']), ru);
      expect(trimGeoTable(table(<Uint8List>[ru]), <String>['ru']), ru);
    });

    test('a set nobody asked for leaves nothing behind', () {
      final us = country('US', ranges: 2);

      expect(trimGeoTable(table(<Uint8List>[us]), <String>['ru']), isEmpty);
    });

    test('the list a device starts with is the one the decision named', () {
      expect(defaultGeoipCountries, <String>[
        'private',
        'ru',
        'by',
        'ua',
        'kz',
        'cn',
        'ir',
        'tr',
      ]);
    });
  });

  group('reading what the tables hold', () {
    test('a country is its code and how many ranges it carries', () {
      final codes = geoIpCodes(
        table(<Uint8List>[country('RU', ranges: 3), country('BY', ranges: 1)]),
      );

      expect(codes, <String, int>{'RU': 3, 'BY': 1});
    });

    test('a category carries its names and every attribute among them', () {
      final codes = geoSiteCodes(
        table(<Uint8List>[
          category(
            'GOOGLE',
            names: <List<String>>[
              <String>['ads'],
              <String>['ads', 'cn'],
              <String>[],
            ],
          ),
        ]),
      );

      expect(codes, <String, int>{
        'GOOGLE': 3,
        'GOOGLE@ads': 2,
        'GOOGLE@cn': 1,
      });
    });

    test('a category lists its names with how each is matched', () {
      final written = encodeGeoSiteTable({
        'GOOGLE': [
          (GeoSiteMatch.zone, 'google.com'),
          (GeoSiteMatch.plain, 'goog'),
        ],
        'OTHER': [(GeoSiteMatch.name, 'other.example')],
      });

      expect(geoSiteEntriesOf(written, 'google'), [
        (match: GeoSiteMatch.zone, value: 'google.com'),
        (match: GeoSiteMatch.plain, value: 'goog'),
      ]);
      expect(geoSiteEntriesOf(written, 'absent'), isEmpty);
    });

    test('a category holds a name as the core matches it', () {
      Set<String> held(GeoSiteMatch match, String value, Set<String> names) =>
          geoSiteNamesHeld(
            encodeGeoSiteTable({
              'WORK': [(match, value)],
            }),
            'work',
            names,
          );

      expect(
        held(GeoSiteMatch.zone, 'corp.example', {
          'corp.example',
          'git.corp.example',
          'notcorp.example',
        }),
        {'corp.example', 'git.corp.example'},
      );
      expect(
        held(GeoSiteMatch.name, 'corp.example', {
          'corp.example',
          'git.corp.example',
        }),
        {'corp.example'},
      );
      expect(held(GeoSiteMatch.plain, 'orp.', {'git.corp.example', 'a.test'}), {
        'git.corp.example',
      });
      expect(
        held(GeoSiteMatch.regex, r'^git\.', {'git.corp.example', 'a.test'}),
        {'git.corp.example'},
      );
      expect(held(GeoSiteMatch.regex, '(?P<a>git)', {'git.test'}), isEmpty);
    });

    test('an attribute leaves only the names that carry it', () {
      final google = table(<Uint8List>[
        category(
          'GOOGLE',
          names: <List<String>>[
            <String>['ads'],
            <String>['ads', 'cn'],
            <String>[],
          ],
        ),
      ]);

      expect(geoSiteEntriesOf(google, 'google@ads'), hasLength(2));
      expect(geoSiteEntriesOf(google, 'google@ads@cn'), hasLength(1));
    });

    test('a category whose code comes last is counted under it', () {
      final google = field(1, <int>[
        ...field(2, <int>[
          ...text(2, 'example.com'),
          ...field(3, <int>[...text(1, 'ads')]),
        ]),
        ...text(1, 'GOOGLE'),
      ]);

      expect(geoSiteCodes(table(<Uint8List>[google])), <String, int>{
        'GOOGLE': 1,
        'GOOGLE@ads': 1,
      });
    });

    test('a file that is not a table is refused rather than half read', () {
      final broken = Uint8List.fromList(<int>[0x0A, 0x7f, 0x01]);

      expect(() => geoIpCodes(broken), throwsA(isA<GeoTableFormatException>()));
      expect(
        () => trimGeoTable(broken, defaultGeoipCountries),
        throwsA(isA<GeoTableFormatException>()),
      );
    });
  });

  group('writing a table of categories', () {
    test('a plain name is written as the core writes one', () {
      expect(
        encodeGeoSiteTable({
          'GOOGLE': [(GeoSiteMatch.plain, 'example.com')],
        }),
        category('GOOGLE', names: <List<String>>[<String>[]]),
      );
    });

    test('what is written reads back category by category', () {
      final long = '${'a' * 200}.example';
      final written = encodeGeoSiteTable({
        'NAMES': [
          (GeoSiteMatch.name, 'ads.example.net'),
          (GeoSiteMatch.name, long),
        ],
        'ZONES-2': [
          for (var index = 0; index < 300; index++)
            (GeoSiteMatch.zone, 'n$index.example'),
        ],
      });

      expect(geoSiteCodes(written), <String, int>{'NAMES': 2, 'ZONES-2': 300});
      expect(
        trimGeoTable(written, <String>['names']),
        encodeGeoSiteTable({
          'NAMES': [
            (GeoSiteMatch.name, 'ads.example.net'),
            (GeoSiteMatch.name, long),
          ],
        }),
      );
    });
  });

  /// Tables written by `server/netkit/geotable`, which the service and router
  /// readers must accept. A record is counted and kept by its last code.
  group('the shared corpus', () {
    const root = 'server/netkit/geotable/testdata';
    final cases = switch (jsonDecode(
      File('$root/cases.json').readAsStringSync(),
    )) {
      final List<Object?> list => list.whereType<Map<String, Object?>>(),
      _ => throw StateError('cases.json is not a list'),
    };

    test('is there to be read', () {
      expect(cases, isNotEmpty);
    });

    for (final entry in cases) {
      final name = entry['name'];
      test('$name', () {
        final table = File('$root/$name.dat').readAsBytesSync();
        switch (entry['records']) {
          case final Map<String, Object?> records:
            expect(geoIpCodes(table), records);
            final ru = records['RU'];
            expect(
              geoIpCodes(trimGeoTable(table, <String>['ru'])),
              ru == null ? isEmpty : <String, Object?>{'RU': ru},
            );
          default:
            expect(
              () => geoIpCodes(table),
              throwsA(isA<GeoTableFormatException>()),
            );
            expect(
              () => trimGeoTable(table, <String>['ru']),
              throwsA(isA<GeoTableFormatException>()),
            );
        }
      });
    }
  });

  group('the countries an address is in', () {
    /// A `GeoIP` record with real ranges: the address bytes and the prefix.
    Uint8List ranges(String code, List<(List<int>, int)> cidrs) =>
        field(1, <int>[
          ...text(1, code),
          for (final (address, prefix) in cidrs)
            ...field(2, <int>[...field(1, address), 2 << 3, prefix]),
        ]);

    final countries = table(<Uint8List>[
      ranges('RU', [
        ([198, 51, 100, 0], 24),
        ([0x20, 0x01, 0x0d, 0xb8, ...List.filled(12, 0)], 32),
      ]),
      ranges('DE', [
        ([203, 0, 113, 0], 24),
      ]),
    ]);

    test('names each asked code whose ranges hold the address', () {
      expect(
        geoIpCountriesOf(
          countries,
          {'ru', 'de'},
          ['198.51.100.7', '2001:db8::1', '203.0.113.9', '192.0.2.1'],
        ),
        {
          '198.51.100.7': {'ru'},
          '2001:db8::1': {'ru'},
          '203.0.113.9': {'de'},
          '192.0.2.1': <String>{},
        },
      );
    });

    test('the IPv4 ranges of a code are read, the other family is not', () {
      expect(geoIpRangesOf(countries, {'ru'}), {
        'ru': ['198.51.100.0/24'],
      });
    });

    test('a code nobody asked about is not read', () {
      expect(geoIpCountriesOf(countries, {'de'}, ['198.51.100.7']), {
        '198.51.100.7': <String>{},
      });
    });
  });
}
