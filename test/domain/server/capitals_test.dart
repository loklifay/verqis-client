import 'dart:io';

import 'package:verqis_client/domain/server/capitals.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('capitals', () {
    test('name only flags the app draws', () {
      final flags = {
        for (final file in Directory('assets/flags').listSync())
          file.uri.pathSegments.last.split('.').first,
      };

      expect(flags.containsAll(capitals.keys), isTrue);
    });

    test('lie on the globe, latitude first', () {
      for (final MapEntry(key: code, value: point) in capitals.entries) {
        expect(point.latitude, inInclusiveRange(-90, 90), reason: code);
        expect(point.longitude, inInclusiveRange(-180, 180), reason: code);
      }
      expect(capitals['ru'], const GeoPoint(55.7541, 37.6136));
      expect(capitals['us'], const GeoPoint(38.9015, -77.0114));
      expect(capitals['au'], const GeoPoint(-35.283, 149.129));
    });

    test('leave out what is no country', () {
      expect(capitals.keys, isNot(contains('eu')));
      expect(capitals.keys, isNot(contains('un')));
    });
  });
}
