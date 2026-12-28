import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/check_page_alignment.dart';

/// A little-endian ELF64 object whose load segments are aligned to [aligns].
Uint8List elf64(List<int> aligns, {int elfClass = 2}) {
  const int header = 0x40;
  const int entry = 56;
  final ByteData data = ByteData(header + entry * aligns.length);
  for (final (int index, int byte) in <int>[0x7f, 0x45, 0x4c, 0x46].indexed) {
    data.setUint8(index, byte);
  }
  data.setUint8(4, elfClass);
  data.setUint64(0x20, header, Endian.little);
  data.setUint16(0x36, entry, Endian.little);
  data.setUint16(0x38, aligns.length, Endian.little);
  for (final (int index, int align) in aligns.indexed) {
    data.setUint32(header + index * entry, 1, Endian.little);
    data.setUint64(header + index * entry + 48, align, Endian.little);
  }
  return data.buffer.asUint8List();
}

/// A ZIP of stored entries, each with its bytes padded to start at a multiple
/// of [startAt] past the local header.
Uint8List storedZip(Map<String, Uint8List> entries, {required int startAt}) {
  final BytesBuilder body = BytesBuilder();
  final BytesBuilder directory = BytesBuilder();
  void put16(BytesBuilder into, int value) => into.add(
    (ByteData(2)..setUint16(0, value, Endian.little)).buffer.asUint8List(),
  );
  void put32(BytesBuilder into, int value) => into.add(
    (ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List(),
  );
  for (final MapEntry(key: String name, value: Uint8List bytes)
      in entries.entries) {
    final int local = body.length;
    final int crc = getCrc32(bytes);
    final int beforePad = local + 30 + name.length;
    final int pad = (startAt - beforePad % startAt) % startAt;
    put32(body, 0x04034b50);
    put16(body, 10);
    put16(body, 0);
    put16(body, 0);
    put32(body, 0);
    put32(body, crc);
    put32(body, bytes.length);
    put32(body, bytes.length);
    put16(body, name.length);
    put16(body, pad);
    body.add(name.codeUnits);
    body.add(Uint8List(pad));
    body.add(bytes);

    put32(directory, 0x02014b50);
    put16(directory, 10);
    put16(directory, 10);
    put16(directory, 0);
    put16(directory, 0);
    put32(directory, 0);
    put32(directory, crc);
    put32(directory, bytes.length);
    put32(directory, bytes.length);
    put16(directory, name.length);
    put16(directory, 0);
    put16(directory, 0);
    put16(directory, 0);
    put16(directory, 0);
    put32(directory, 0);
    put32(directory, local);
    directory.add(name.codeUnits);
  }
  final int directoryAt = body.length;
  final int directoryLength = directory.length;
  body.add(directory.takeBytes());
  put32(body, 0x06054b50);
  put16(body, 0);
  put16(body, 0);
  put16(body, entries.length);
  put16(body, entries.length);
  put32(body, directoryLength);
  put32(body, directoryAt);
  put16(body, 0);
  return body.takeBytes();
}

void main() {
  test('a library aligned to the page passes', () {
    final Uint8List apk = storedZip(<String, Uint8List>{
      'lib/arm64-v8a/libgojni.so': elf64(<int>[16384, 65536]),
    }, startAt: pageSize);

    expect(misaligned(apk, name: 'a.apk', checkOffsets: true), isEmpty);
  });

  test('a load segment aligned to 4 KB fails, whoever built it', () {
    final Uint8List apk = storedZip(<String, Uint8List>{
      'lib/arm64-v8a/libgojni.so': elf64(<int>[16384]),
      'lib/arm64-v8a/libplugin.so': elf64(<int>[16384, 4096]),
    }, startAt: pageSize);

    final List<String> complaints = misaligned(
      apk,
      name: 'a.apk',
      checkOffsets: true,
    );

    expect(complaints, hasLength(1));
    expect(complaints.single, contains('libplugin.so'));
    expect(complaints.single, contains('4096'));
  });

  test('a stored library off the page fails in an APK and not in a bundle', () {
    final Uint8List archive = storedZip(<String, Uint8List>{
      'lib/arm64-v8a/libgojni.so': elf64(<int>[16384]),
    }, startAt: 4096);

    expect(
      misaligned(archive, name: 'a.apk', checkOffsets: true).single,
      contains('not on a page'),
    );
    expect(misaligned(archive, name: 'a.aab', checkOffsets: false), isEmpty);
  });

  test('a 32-bit library and what is not a library are left alone', () {
    final Uint8List apk = storedZip(<String, Uint8List>{
      'lib/armeabi-v7a/libgojni.so': elf64(<int>[4096], elfClass: 1),
      'assets/blob.so.txt': elf64(<int>[4096]),
    }, startAt: pageSize);

    expect(misaligned(apk, name: 'a.apk', checkOffsets: true), isEmpty);
  });

  test('a bundle is read under its base module', () {
    final Uint8List bundle = storedZip(<String, Uint8List>{
      'base/lib/arm64-v8a/libgojni.so': elf64(<int>[4096]),
    }, startAt: pageSize);

    expect(
      misaligned(bundle, name: 'a.aab', checkOffsets: false),
      hasLength(1),
    );
  });
}
