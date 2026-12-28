import 'dart:typed_data';

/// The family a TrueType or OpenType file names itself by, null for anything
/// else since the format requires the `name` table. A collection answers for
/// its first face.
String? fontFamilyOf(Uint8List bytes) {
  final reader = _Reader(ByteData.sublistView(bytes));
  var face = 0;
  if (reader.u32(0) == _collectionTag) face = reader.u32(12) ?? -1;
  if (!_faceTags.contains(reader.u32(face))) return null;

  final tables = reader.u16(face + 4) ?? 0;
  for (var index = 0; index < tables; index++) {
    final record = face + 12 + index * 16;
    if (reader.u32(record) != _nameTag) continue;
    final offset = reader.u32(record + 8);
    return offset == null ? null : _familyIn(reader, offset);
  }
  return null;
}

const int _collectionTag = 0x74746366;
const int _nameTag = 0x6E616D65;

/// TrueType outlines, CFF outlines (`OTTO`) and Apple's `true`.
const Set<int> _faceTags = {0x00010000, 0x4F54544F, 0x74727565};

/// The typographic family before the legacy one, which splits off styles.
const List<int> _familyIds = [16, 1];

const int _windowsPlatform = 3;
const int _macintoshPlatform = 1;
const int _englishUnitedStates = 0x0409;

String? _familyIn(_Reader reader, int table) {
  final count = reader.u16(table + 2);
  final storage = reader.u16(table + 4);
  if (count == null || storage == null) return null;

  for (final id in _familyIds) {
    String? fallback;
    for (var index = 0; index < count; index++) {
      final record = table + 6 + index * 12;
      if (reader.u16(record + 6) != id) continue;
      final platform = reader.u16(record);
      final length = reader.u16(record + 8);
      final offset = reader.u16(record + 10);
      if (platform == null || length == null || offset == null) continue;
      final text = reader
          .text(
            table + storage + offset,
            length,
            utf16: platform != _macintoshPlatform,
          )
          ?.trim();
      if (text == null || text.isEmpty) continue;
      if (platform == _windowsPlatform &&
          reader.u16(record + 4) == _englishUnitedStates) {
        return text;
      }
      fallback ??= text;
    }
    if (fallback != null) return fallback;
  }
  return null;
}

/// Big-endian reads that answer null past the end instead of throwing.
final class _Reader {
  const _Reader(this.data);

  final ByteData data;

  int? u16(int at) =>
      at >= 0 && at + 2 <= data.lengthInBytes ? data.getUint16(at) : null;

  int? u32(int at) =>
      at >= 0 && at + 4 <= data.lengthInBytes ? data.getUint32(at) : null;

  /// Mac Roman agrees with Latin-1 on everything a family name is likely to
  /// hold.
  String? text(int at, int length, {required bool utf16}) {
    if (at < 0 || at + length > data.lengthInBytes) return null;
    if (!utf16) {
      return String.fromCharCodes(Uint8List.sublistView(data, at, at + length));
    }
    if (length.isOdd) return null;
    return String.fromCharCodes([
      for (var position = at; position < at + length; position += 2)
        data.getUint16(position),
    ]);
  }
}
