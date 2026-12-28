import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/desktop/executable_version.dart';

void main() {
  test('a file laid down again over the same one has another stamp', () async {
    final directory = await Directory.systemTemp.createTemp('verqis_stamp');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/plain.txt');
    await file.writeAsString('one build');
    final built = DateTime(2026, 12, 20, 11);
    await file.setLastModified(built);
    final before = await executableStamp(file.path);

    expect(await executableStamp(file.path), before);
    await file.setLastModified(built.add(const Duration(days: 1)));

    expect(await executableStamp(file.path), isNot(before));
  });

  group('executableVersion', () {
    test('reads the four parts of a system file', () async {
      final kernel =
          '${Platform.environment['SystemRoot']}'
          r'\System32\kernel32.dll';

      expect(await executableVersion(kernel), matches(r'^\d+\.\d+\.\d+\.\d+$'));
    }, skip: !Platform.isWindows);

    test('a file without a version resource has none', () async {
      final directory = await Directory.systemTemp.createTemp('verqis_version');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/plain.txt');
      await file.writeAsString('no resource');

      expect(await executableVersion(file.path), isNull);
    }, skip: !Platform.isWindows);
  });
}
