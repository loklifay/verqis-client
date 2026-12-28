import 'dart:io';
import 'dart:typed_data';

final class GeoArchiveException implements Exception {
  const GeoArchiveException(this.message);

  final String message;

  @override
  String toString() => 'GeoArchiveException: $message';
}

/// Strict: one entry named [expecting], deflated or stored, sized in its own
/// header. The CRC is not checked: the archive's SHA-256 already was. `.xz` is
/// smaller but the SDK has no decoder.
Uint8List inflateGeoArchive(Uint8List archive, {required String expecting}) {
  final entry = _entryOf(archive, expecting: expecting);
  final compressed = Uint8List.sublistView(
    archive,
    entry.start,
    entry.start + entry.compressedLength,
  );

  final Uint8List inflated;
  if (entry.stored) {
    inflated = Uint8List.fromList(compressed);
  } else {
    try {
      inflated = Uint8List.fromList(ZLibCodec(raw: true).decode(compressed));
    } on FormatException catch (error) {
      throw GeoArchiveException('the entry does not inflate: ${error.message}');
    }
  }
  if (inflated.length != entry.length) {
    throw GeoArchiveException(
      'the entry inflated to ${inflated.length} bytes rather than '
      '${entry.length}',
    );
  }
  return inflated;
}

typedef _Entry = ({int start, int compressedLength, int length, bool stored});

const int _endSignature = 0x06054b50;
const int _centralSignature = 0x02014b50;
const int _localSignature = 0x04034b50;
const int _methodStored = 0;
const int _methodDeflate = 8;

/// Set by streaming writers, whose local header sizes are then wrong.
const int _sizesAfterData = 0x08;

/// 22 bytes plus a comment of up to 0xffff.
const int _endRecordSearch = 22 + 0xffff;

_Entry _entryOf(Uint8List archive, {required String expecting}) {
  final end = _endRecordAt(archive);
  final entries = _read16(archive, end + 10);
  if (entries != 1) {
    throw GeoArchiveException('the archive holds $entries entries, not one');
  }

  final central = _read32(archive, end + 16);
  if (central + 46 > archive.length ||
      _read32(archive, central) != _centralSignature) {
    throw const GeoArchiveException('the archive has no directory entry');
  }
  final flags = _read16(archive, central + 8);
  final method = _read16(archive, central + 10);
  final compressedLength = _read32(archive, central + 20);
  final length = _read32(archive, central + 24);
  final nameLength = _read16(archive, central + 28);
  final localAt = _read32(archive, central + 42);
  final name = String.fromCharCodes(
    Uint8List.sublistView(archive, central + 46, central + 46 + nameLength),
  );

  if (name != expecting) {
    throw GeoArchiveException('the archive holds «$name» rather than the file');
  }
  if (method != _methodDeflate && method != _methodStored) {
    throw GeoArchiveException('the entry is stored with method $method');
  }
  if (flags & _sizesAfterData != 0) {
    throw const GeoArchiveException('the entry declares its size after itself');
  }

  // The local header's extra fields may differ from the central one's.
  if (localAt + 30 > archive.length ||
      _read32(archive, localAt) != _localSignature) {
    throw const GeoArchiveException('the entry has no header of its own');
  }
  final start =
      localAt +
      30 +
      _read16(archive, localAt + 26) +
      _read16(archive, localAt + 28);
  if (start + compressedLength > archive.length) {
    throw const GeoArchiveException('the entry runs past the archive');
  }
  return (
    start: start,
    compressedLength: compressedLength,
    length: length,
    stored: method == _methodStored,
  );
}

/// Searched from the tail: the signature may also occur in compressed data.
int _endRecordAt(Uint8List archive) {
  final floor = archive.length - _endRecordSearch;
  for (var at = archive.length - 22; at >= (floor < 0 ? 0 : floor); at--) {
    if (_read32(archive, at) == _endSignature) return at;
  }
  throw const GeoArchiveException('the file is not a zip');
}

int _read16(Uint8List bytes, int at) {
  if (at + 2 > bytes.length) {
    throw const GeoArchiveException('a field runs past the archive');
  }
  return bytes[at] | bytes[at + 1] << 8;
}

int _read32(Uint8List bytes, int at) {
  if (at + 4 > bytes.length) {
    throw const GeoArchiveException('a field runs past the archive');
  }
  return bytes[at] |
      bytes[at + 1] << 8 |
      bytes[at + 2] << 16 |
      bytes[at + 3] << 24;
}
