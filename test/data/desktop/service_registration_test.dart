import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/desktop/service_registration.dart';

const String _codesPath = '../verqis-service/internal/winsvc/winsvc_windows.go';

void main() {
  group('the codes the service stops with', () {
    final noService = File(_codesPath).existsSync()
        ? false
        : 'no service beside this repository';

    test('are the ones it declares, by name and number', () {
      final declared = {
        for (final match in RegExp(
          r'\bExit(\w+)\s+uint32\s*=\s*(\d+)',
        ).allMatches(File(_codesPath).readAsStringSync()))
          match.group(1)!.toLowerCase(): int.parse(match.group(2)!),
      };

      expect(declared, {
        for (final refusal in ServiceStartRefusal.values)
          refusal.name.toLowerCase(): refusal.code,
      });
    }, skip: noService);
  });

  group('a Linux service counts as registered', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('registration'));
    tearDown(() => root.deleteSync(recursive: true));

    void place(String path) =>
        File('${root.path}$path').createSync(recursive: true);

    test('by its unit under systemd', () async {
      Directory('${root.path}/run/systemd/system').createSync(recursive: true);
      expect(await linuxServiceRegistered(root.path), isFalse);
      place('/usr/lib/systemd/system/verqis-service.service');
      expect(await linuxServiceRegistered(root.path), isTrue);
    });

    test('by what install wrote under another init', () async {
      place('/usr/lib/systemd/system/verqis-service.service');
      expect(await linuxServiceRegistered(root.path), isFalse);
      place('/etc/runit/sv/verqis-service/run');
      expect(await linuxServiceRegistered(root.path), isTrue);
    });
  });

  test('a code the window does not know names no reason', () {
    expect(ServiceStartRefusal.fromCode(3), ServiceStartRefusal.folderExposed);
    expect(ServiceStartRefusal.fromCode(99), isNull);
  });
}
