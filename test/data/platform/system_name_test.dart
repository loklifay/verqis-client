import 'package:verqis_client/data/platform/system_name.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the system this device runs', () {
    test('is Windows 11 by the build rather than by the version', () {
      expect(
        systemNameOf('windows', '"Windows 11 Pro" 10.0 (Build 26200)'),
        'Windows 11',
      );
      expect(
        systemNameOf('windows', '"Windows 10 Pro" 10.0 (Build 19045)'),
        'Windows 10',
      );
    });

    test('is read past a product name in another language', () {
      expect(
        systemNameOf(
          'windows',
          '"Майкрософт Windows 11 Pro" 10.0 (Build 26200)',
        ),
        'Windows 11',
      );
    });

    test('carries the release Apple reports', () {
      expect(systemNameOf('macos', 'Version 15.5 (Build 24F74)'), 'macOS 15.5');
      expect(systemNameOf('ios', 'Version 18.5 (Build 22F76)'), 'iOS 18.5');
    });

    /// Android answers with `ro.build.display.id`, which carries no release.
    test('is named without a version where the version is a build id', () {
      expect(
        systemNameOf('android', 'UP1A.231005.007.S938BXXU2AXL5'),
        'Android',
      );
      expect(systemNameOf('linux', 'Linux 6.8.0-51-generic #1 SMP'), 'Linux');
    });

    test('is named without a version where nothing could be read', () {
      expect(systemNameOf('windows', ''), 'Windows');
      expect(systemNameOf('macos', ''), 'macOS');
    });
  });

  group('the release a subscription panel is told', () {
    test('is the version and build on Windows', () {
      expect(
        systemReleaseOf('windows', '"Windows 11 Pro" 10.0 (Build 26200)'),
        '10.0.26200',
      );
    });

    test('is the version Apple reports', () {
      expect(systemReleaseOf('ios', 'Version 18.5 (Build 22F76)'), '18.5');
    });

    test('is left off where only a kernel or a build id is known', () {
      expect(systemReleaseOf('linux', 'Linux 6.8.0-51-generic #1 SMP'), isNull);
      expect(systemReleaseOf('windows', ''), isNull);
    });
  });
}
