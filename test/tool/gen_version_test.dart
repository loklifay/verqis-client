import 'package:flutter_test/flutter_test.dart';

import '../../tool/gen_version.dart';

void main() {
  const List<String> pubspec = <String>[
    'name: verqis_client',
    'version: 2026.9.8+1',
    'publish_to: none',
  ];

  String versionOf(List<String> lines) =>
      lines.firstWhere((line) => line.startsWith('version:'));

  // Windows Installer replaces nothing at an equal version.
  test('a day of its own starts the count over', () {
    expect(
      versionOf(stamp(pubspec, DateTime(2026, 9, 9))),
      'version: 2026.9.9+1',
    );
  });

  test('the same day again counts up', () {
    final once = stamp(pubspec, DateTime(2026, 9, 8));
    expect(versionOf(once), 'version: 2026.9.8+2');
    expect(versionOf(stamp(once, DateTime(2026, 9, 8))), 'version: 2026.9.8+3');
  });

  // `pub` refuses a leading zero, which semver forbids.
  test('the month and the day are written without padding', () {
    expect(
      versionOf(stamp(pubspec, DateTime(2026, 1, 2))),
      'version: 2026.1.2+1',
    );
  });

  test(
    'a version that was not a calendar one is replaced rather than read',
    () {
      expect(
        versionOf(stamp(<String>['version: 0.1.0+3'], DateTime(2026, 9, 8))),
        'version: 2026.9.8+1',
      );
    },
  );

  test('the constants carry the release with and without its build', () {
    final source = render('2026.9.8', '2026.9.8+2');
    expect(source, contains("const String appVersion = '2026.9.8';"));
    expect(source, contains("const String appRelease = '2026.9.8+2';"));
  });

  test('nothing but the version line is touched', () {
    final stamped = stamp(pubspec, DateTime(2026, 9, 9));
    expect(stamped.first, pubspec.first);
    expect(stamped.last, pubspec.last);
    expect(stamped, hasLength(pubspec.length));
  });

  test('the first version line is the one that counts', () {
    expect(versionIn(pubspec), '2026.9.8+1');
    expect(versionIn(<String>['version: 1.0.0', 'version: 2.0.0']), '1.0.0');
  });

  test('a pubspec without a version has none', () {
    expect(versionIn(<String>['name: verqis_client']), isNull);
    expect(versionIn(<String>[' version: 1.0.0']), isNull);
    expect(versionIn(const <String>[]), isNull);
  });

  test('a version line without a value reads as empty', () {
    expect(versionIn(<String>['version:']), '');
  });
}
