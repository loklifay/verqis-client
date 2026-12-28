// Checks that every 64-bit native library of the built archives loads on a
// device with 16 KB pages, a plugin's or a dependency's as much as our own.
//
//   dart run tool/check_page_alignment.dart <apk or aab>...

import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'script_support.dart';

/// The page size Android 15 devices may run with.
const int pageSize = 16384;

const int _loadSegment = 1;
const int _elf64 = 2;
const int _stored = 0;

void main(List<String> arguments) {
  if (arguments.isEmpty) {
    fail('Usage: dart run tool/check_page_alignment.dart <apk or aab>...');
  }
  final List<String> complaints = <String>[];
  for (final String path in arguments) {
    final File archive = File(path);
    if (!archive.existsSync()) fail('$path does not exist.');
    complaints.addAll(
      misaligned(
        archive.readAsBytesSync(),
        name: path,
        // bundletool lays out the APKs a bundle becomes on its own.
        checkOffsets: path.endsWith('.apk'),
      ),
    );
  }
  if (complaints.isNotEmpty) {
    stderr.writeln(complaints.join('\n'));
    exit(1);
  }
  stdout.writeln(
    'Every 64-bit library of ${arguments.length} archives loads with '
    '${pageSize ~/ 1024} KB pages.',
  );
}

/// With [checkOffsets] an uncompressed library must also start on a page.
List<String> misaligned(
  Uint8List archive, {
  required String name,
  required bool checkOffsets,
}) {
  final List<String> complaints = <String>[];
  final Map<String, ({int method, int dataOffset})> entries = zipEntries(
    archive,
  );
  final Archive decoded = ZipDecoder().decodeBytes(archive);
  for (final ArchiveFile file in decoded.files) {
    if (!file.isFile || !_isLibrary(file.name)) continue;
    final Uint8List bytes = file.readBytes() ?? Uint8List(0);
    if (bytes.length < 0x40 || !_isElf(bytes) || bytes[4] != _elf64) continue;
    for (final int align in loadAlignments(bytes)) {
      if (align < pageSize) {
        complaints.add(
          '$name: ${file.name} has a load segment aligned to $align bytes.',
        );
        break;
      }
    }
    final entry = entries[file.name];
    if (checkOffsets &&
        entry != null &&
        entry.method == _stored &&
        entry.dataOffset % pageSize != 0) {
      complaints.add(
        '$name: ${file.name} is stored at offset ${entry.dataOffset}, '
        'not on a page.',
      );
    }
  }
  return complaints;
}

bool _isLibrary(String path) =>
    path.endsWith('.so') &&
    (path.startsWith('lib/') || path.startsWith('base/lib/'));

bool _isElf(Uint8List bytes) =>
    bytes[0] == 0x7f &&
    bytes[1] == 0x45 &&
    bytes[2] == 0x4c &&
    bytes[3] == 0x46;

List<int> loadAlignments(Uint8List elf) {
  final ByteData data = ByteData.sublistView(elf);
  final int table = data.getUint64(0x20, Endian.little);
  final int entrySize = data.getUint16(0x36, Endian.little);
  final int count = data.getUint16(0x38, Endian.little);
  return <int>[
    for (int index = 0; index < count; index++)
      if (table + index * entrySize + 56 <= elf.length &&
          data.getUint32(table + index * entrySize, Endian.little) ==
              _loadSegment)
        data.getUint64(table + index * entrySize + 48, Endian.little),
  ];
}

/// The archive package hides both.
Map<String, ({int method, int dataOffset})> zipEntries(Uint8List zip) {
  final ByteData data = ByteData.sublistView(zip);
  int end = -1;
  for (
    int at = zip.length - 22;
    at >= 0 && at >= zip.length - 22 - 65535;
    at--
  ) {
    if (data.getUint32(at, Endian.little) == 0x06054b50) {
      end = at;
      break;
    }
  }
  if (end < 0) fail('The archive has no end of central directory.');
  final int count = data.getUint16(end + 10, Endian.little);
  int at = data.getUint32(end + 16, Endian.little);
  if (count == 0xffff || at == 0xffffffff) {
    fail('The archive is ZIP64, which this check does not read.');
  }
  final Map<String, ({int method, int dataOffset})> entries =
      <String, ({int method, int dataOffset})>{};
  for (int index = 0; index < count; index++) {
    if (data.getUint32(at, Endian.little) != 0x02014b50) {
      fail('The central directory is broken at entry $index.');
    }
    final int method = data.getUint16(at + 10, Endian.little);
    final int nameLength = data.getUint16(at + 28, Endian.little);
    final int extraLength = data.getUint16(at + 30, Endian.little);
    final int commentLength = data.getUint16(at + 32, Endian.little);
    final int local = data.getUint32(at + 42, Endian.little);
    final String name = String.fromCharCodes(
      zip.sublist(at + 46, at + 46 + nameLength),
    );
    final int localName = data.getUint16(local + 26, Endian.little);
    final int localExtra = data.getUint16(local + 28, Endian.little);
    entries[name] = (
      method: method,
      dataOffset: local + 30 + localName + localExtra,
    );
    at += 46 + nameLength + extraLength + commentLength;
  }
  return entries;
}
