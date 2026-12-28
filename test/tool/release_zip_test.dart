import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/release_zip.dart';

void main() {
  group('the folder zipped for a release', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('release_zip'));

    tearDown(() => root.deleteSync(recursive: true));

    test(
      'unpacks to the same files, minus the unshipped ones at the top',
      () async {
        final folder = Directory('${root.path}/bundle')..createSync();
        final text = Uint8List.fromList(
          List<int>.generate(70000, (i) => i % 7),
        );
        File('${folder.path}/app.exe').writeAsBytesSync(text);
        File('${folder.path}/dartjni.dll').writeAsStringSync('debug only');
        File('${folder.path}/data/nested/dartjni.dll')
          ..createSync(recursive: true)
          ..writeAsStringSync('kept: not at the top');
        File('${folder.path}/data/empty.bin').writeAsBytesSync(const <int>[]);
        final target = '${root.path}/bundle.zip';

        await zipFolders(
          [(folder: folder, target: target, replaced: {})],
          unshipped: ['dartjni.dll'],
        );

        final archive = ZipDecoder().decodeBytes(
          File(target).readAsBytesSync(),
        );
        final files = {
          for (final file in archive.files.where((file) => file.isFile))
            file.name: file.content,
        };

        expect(
          files.keys,
          unorderedEquals(<String>[
            'app.exe',
            'data/nested/dartjni.dll',
            'data/empty.bin',
          ]),
        );
        expect(files['app.exe'], text);
        expect(
          String.fromCharCodes(files['data/nested/dartjni.dll'] ?? []),
          'kept: not at the top',
        );
        expect(files['data/empty.bin'], isEmpty);
        expect(
          archive.files.where((file) => file.isDirectory).map((d) => d.name),
          unorderedEquals(<String>['data/', 'data/nested/']),
        );
        expect(File(target).lengthSync(), lessThan(text.length ~/ 10));
      },
    );

    test('a folder zipped twice differs only in what is replaced', () async {
      final folder = Directory('${root.path}/bundle')..createSync();
      File('${folder.path}/app.exe').writeAsStringSync('app' * 1000);
      File('${folder.path}/service.exe').writeAsStringSync('service for x64');
      File('${folder.path}/data/large.bin')
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.generate(3 << 20, (i) => i * i % 251));
      final service = File('${root.path}/service.exe')
        ..writeAsStringSync('service for arm64');
      final driver = File('${root.path}/driver.sys')
        ..writeAsStringSync('driver');

      await zipFolders([
        (folder: folder, target: '${root.path}/x64.zip', replaced: {}),
        (
          folder: folder,
          target: '${root.path}/arm64.zip',
          replaced: {'service.exe': service, 'driver.sys': driver},
        ),
      ]);

      Map<String, List<int>> unpacked(String name) => {
        for (final file in ZipDecoder().decodeBytes(
          File('${root.path}/$name').readAsBytesSync(),
          verify: true,
        ))
          if (file.isFile) file.name: file.content,
      };
      final x64 = unpacked('x64.zip');
      final arm64 = unpacked('arm64.zip');

      expect(
        x64.keys,
        unorderedEquals(['app.exe', 'service.exe', 'data/large.bin']),
      );
      expect(x64['service.exe'], 'service for x64'.codeUnits);
      expect(
        x64['data/large.bin'],
        File('${folder.path}/data/large.bin').readAsBytesSync(),
      );
      expect(arm64, {
        ...x64,
        'service.exe': 'service for arm64'.codeUnits,
        'driver.sys': 'driver'.codeUnits,
      });
    });
  });
}
