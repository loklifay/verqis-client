import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/windows_resources.dart';

Uint8List _portableExecutable({required int magic, int certificates = 0}) {
  const header = 0x80;
  final bytes = Uint8List(0x200);
  final view = ByteData.sublistView(bytes)
    ..setUint16(0, 0x5a4d, Endian.little)
    ..setUint32(0x3c, header, Endian.little)
    ..setUint32(header, 0x4550, Endian.little)
    ..setUint16(header + 24, magic, Endian.little);
  final directories = header + 24 + (magic == 0x20b ? 112 : 96);
  view.setUint32(directories + 4 * 8 + 4, certificates, Endian.little);
  return bytes;
}

void main() {
  group('isSigned', () {
    test('reads the certificate table of 64- and 32-bit images', () {
      expect(
        isSigned(_portableExecutable(magic: 0x20b, certificates: 9000)),
        isTrue,
      );
      expect(
        isSigned(_portableExecutable(magic: 0x10b, certificates: 9000)),
        isTrue,
      );
      expect(isSigned(_portableExecutable(magic: 0x20b)), isFalse);
    });

    test('a file that is not an image is not signed', () {
      expect(isSigned(Uint8List(0x200)), isFalse);
      expect(isSigned(Uint8List(8)), isFalse);
      expect(isSigned(_portableExecutable(magic: 0x107)), isFalse);
    });
  });

  test('a version that does not fit the resource is refused', () {
    expect(
      () =>
          versionInfo(version: '2026.10', description: 'x', fileName: 'x.exe'),
      throwsFormatException,
    );
    expect(
      () => versionInfo(
        version: '2026.10.10+70000',
        description: 'x',
        fileName: 'x.exe',
      ),
      throwsFormatException,
    );
  });

  group('stampVersion', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('version_stamp'));

    tearDown(() => root.deleteSync(recursive: true));

    // Read back through `GetFileVersionInfo`, as Explorer does.
    test('Windows reads back what was stamped', () {
      final copy = File(Platform.resolvedExecutable)
          .copySync('${root.path}/verqis.exe');

      stampVersion(
        copy.path,
        versionInfo(
          version: '2026.10.10+6',
          description: 'Verqis console',
          fileName: 'verqis.exe',
        ),
      );

      expect(readVersionString(copy.path, 'CompanyName'), companyName);
      expect(readVersionString(copy.path, 'ProductName'), productName);
      expect(readVersionString(copy.path, 'FileDescription'), 'Verqis console');
      expect(readVersionString(copy.path, 'FileVersion'), '2026.10.10+6');
      expect(readVersionString(copy.path, 'OriginalFilename'), 'verqis.exe');
      expect(readVersionString(copy.path, 'InternalName'), 'verqis');
      expect(readFileVersion(copy.path), '2026.10.10.6');
    }, skip: !Platform.isWindows);
  });
}
