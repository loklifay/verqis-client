// The version resource and the Authenticode signature of the executables a
// release ships.

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

const String companyName = 'io.verqis';
const String productName = 'Verqis';
const String copyright =
    'Copyright (C) 2026 Verqis. Licensed under the GNU GPL v3 or later.';

/// US English in UTF-16: what `VerQueryValue` callers look for first.
const int _language = 0x0409;
const int _codePage = 1200;
const int _versionResource = 16;

Uint8List versionInfo({
  required String version,
  required String description,
  required String fileName,
}) {
  final numbers = _fileVersion(version);
  final strings = <String, String>{
    'CompanyName': companyName,
    'FileDescription': description,
    'FileVersion': version,
    'InternalName': fileName.replaceFirst(RegExp(r'\.exe$'), ''),
    'LegalCopyright': copyright,
    'OriginalFilename': fileName,
    'ProductName': productName,
    'ProductVersion': version,
  };
  final table =
      '${_language.toRadixString(16).padLeft(4, '0')}'
      '${_codePage.toRadixString(16).padLeft(4, '0')}';

  return _block(
    'VS_VERSION_INFO',
    value: _fixedFileInfo(numbers),
    children: [
      _block(
        'StringFileInfo',
        text: true,
        children: [
          _block(
            table,
            text: true,
            children: [
              for (final MapEntry(:key, :value) in strings.entries)
                _block(key, value: _utf16('$value\x00'), text: true),
            ],
          ),
        ],
      ),
      _block(
        'VarFileInfo',
        text: true,
        children: [
          _block(
            'Translation',
            value:
                (ByteData(4)
                      ..setUint16(0, _language, Endian.little)
                      ..setUint16(2, _codePage, Endian.little))
                    .buffer
                    .asUint8List(),
          ),
        ],
      ),
    ],
  );
}

/// Voids a signature, so it runs before signing.
void stampVersion(String path, Uint8List info) {
  final name = File(path).absolute.path.toNativeUtf16();
  final data = calloc<Uint8>(info.length);
  try {
    data.asTypedList(info.length).setAll(0, info);
    final Win32Result(value: update, :error) = BeginUpdateResource(
      PCWSTR(name),
      false,
    );
    if (update.isNull) throw WindowsException(HRESULT.fromWin32(error));
    final written = UpdateResource(
      update,
      PCWSTR(Pointer.fromAddress(_versionResource)),
      PCWSTR(Pointer.fromAddress(1)),
      _language,
      data,
      info.length,
    );
    final ended = EndUpdateResource(update, !written.value);
    if (!written.value) {
      throw WindowsException(HRESULT.fromWin32(written.error));
    }
    if (!ended.value) throw WindowsException(HRESULT.fromWin32(ended.error));
  } finally {
    calloc
      ..free(data)
      ..free(name);
  }
}

/// Vendor binaries keep their own signature.
bool isSigned(Uint8List bytes) {
  if (bytes.length < 0x40) return false;
  final view = ByteData.sublistView(bytes);
  if (view.getUint16(0, Endian.little) != 0x5a4d) return false;
  final header = view.getUint32(0x3c, Endian.little);
  final optional = header + 24;
  if (optional + 2 > bytes.length) return false;
  final directories = switch (view.getUint16(optional, Endian.little)) {
    0x20b => optional + 112,
    0x10b => optional + 96,
    _ => null,
  };
  const security = 4;
  final entry = directories == null ? null : directories + security * 8;
  if (entry == null || entry + 8 > bytes.length) return false;
  return view.getUint32(entry + 4, Endian.little) != 0;
}

String fileVersionNumbers(String version) => _fileVersion(version).join('.');

List<int> _fileVersion(String version) {
  final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?$')
      .firstMatch(version);
  if (match == null) throw FormatException('Not a version', version);
  final numbers = [
    for (var group = 1; group <= 4; group++) int.parse(match[group] ?? '0'),
  ];
  if (numbers.any((number) => number > 0xffff)) {
    throw FormatException('A part does not fit 16 bits', version);
  }
  return numbers;
}

Uint8List _fixedFileInfo(List<int> numbers) {
  final [major, minor, patch, build] = numbers;
  final info = ByteData(52)
    ..setUint32(0, 0xfeef04bd, Endian.little)
    ..setUint32(4, 0x00010000, Endian.little)
    ..setUint32(8, major << 16 | minor, Endian.little)
    ..setUint32(12, patch << 16 | build, Endian.little)
    ..setUint32(16, major << 16 | minor, Endian.little)
    ..setUint32(20, patch << 16 | build, Endian.little)
    ..setUint32(24, 0x3f, Endian.little)
    ..setUint32(32, 0x00040004, Endian.little)
    ..setUint32(36, 0x1, Endian.little);
  return info.buffer.asUint8List();
}

/// Length, value length (in characters when [text]), type, key, value,
/// children.
Uint8List _block(
  String key, {
  Uint8List? value,
  bool text = false,
  List<Uint8List> children = const [],
}) {
  final body = BytesBuilder()
    ..add(Uint8List(6))
    ..add(_utf16('$key\x00'));
  _align(body);
  if (value != null) body.add(value);
  for (final child in children) {
    _align(body);
    body.add(child);
  }
  final bytes = body.takeBytes();
  final valueLength = value == null
      ? 0
      : (text ? value.length ~/ 2 : value.length);
  ByteData.sublistView(bytes)
    ..setUint16(0, bytes.length, Endian.little)
    ..setUint16(2, valueLength, Endian.little)
    ..setUint16(4, text ? 1 : 0, Endian.little);
  return bytes;
}

void _align(BytesBuilder builder) {
  final gap = (4 - builder.length % 4) % 4;
  if (gap > 0) builder.add(Uint8List(gap));
}

Uint8List _utf16(String text) {
  final units = Uint16List.fromList(text.codeUnits);
  return units.buffer.asUint8List();
}

/// Null without a version resource.
String? readFileVersion(String path) {
  final file = File(path).absolute.path.toNativeUtf16();
  final root = r'\'.toNativeUtf16();
  final value = calloc<Pointer>();
  final length = calloc<Uint32>();
  Pointer<Uint8>? data;
  try {
    final size = GetFileVersionInfoSize(PCWSTR(file), null).value;
    if (size == 0) return null;
    data = calloc<Uint8>(size);
    if (!GetFileVersionInfo(PCWSTR(file), size, data).value) return null;
    if (!VerQueryValue(data, PCWSTR(root), value, length)) return null;
    final info = value.value.cast<VS_FIXEDFILEINFO>().ref;
    return <int>[
      info.dwFileVersionMS >> 16,
      info.dwFileVersionMS & 0xffff,
      info.dwFileVersionLS >> 16,
      info.dwFileVersionLS & 0xffff,
    ].join('.');
  } finally {
    if (data != null) calloc.free(data);
    calloc
      ..free(length)
      ..free(value)
      ..free(root)
      ..free(file);
  }
}

/// Reads [path]'s version the way Explorer does, or null without one.
String? readVersionString(String path, String name) {
  final file = File(path).absolute.path.toNativeUtf16();
  final query =
      '\\StringFileInfo\\'
              '${_language.toRadixString(16).padLeft(4, '0')}'
              '${_codePage.toRadixString(16).padLeft(4, '0')}\\$name'
          .toNativeUtf16();
  final value = calloc<Pointer>();
  final length = calloc<Uint32>();
  Pointer<Uint8>? data;
  try {
    final size = GetFileVersionInfoSize(PCWSTR(file), null).value;
    if (size == 0) return null;
    data = calloc<Uint8>(size);
    if (!GetFileVersionInfo(PCWSTR(file), size, data).value) return null;
    if (!VerQueryValue(data, PCWSTR(query), value, length)) return null;
    return value.value.cast<Utf16>().toDartString(length: length.value - 1);
  } finally {
    if (data != null) calloc.free(data);
    calloc
      ..free(length)
      ..free(value)
      ..free(query)
      ..free(file);
  }
}
