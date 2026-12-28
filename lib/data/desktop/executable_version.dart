import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

/// Tells one build of an executable from another. The write time may be the
/// build's own, older than the start of the process that asks.
typedef ExecutableStamp = ({DateTime written, String? version});

Future<ExecutableStamp> executableStamp(String path) async => (
  written: (await File(path).stat()).modified,
  version: await executableVersion(path),
);

/// The fixed file version of [path] as `a.b.c.d`, or null off Windows and for
/// a file that carries none. An installer keeps the build's write time on the
/// files it lays down, so the version is what tells a new release apart.
Future<String?> executableVersion(String path) async {
  if (!Platform.isWindows) return null;
  return Isolate.run(() => _read(path));
}

String? _read(String path) {
  final name = path.toNativeUtf16();
  final fixed = calloc<Pointer>();
  final length = calloc<Uint32>();
  final root = r'\'.toNativeUtf16();
  Pointer<Uint8>? block;
  try {
    final size = GetFileVersionInfoSize(PCWSTR(name), null).value;
    if (size == 0) return null;
    block = calloc<Uint8>(size);
    if (!GetFileVersionInfo(PCWSTR(name), size, block).value) return null;
    if (!VerQueryValue(block, PCWSTR(root), fixed, length) ||
        length.value < sizeOf<VS_FIXEDFILEINFO>()) {
      return null;
    }
    final info = fixed.value.cast<VS_FIXEDFILEINFO>().ref;
    return '${info.dwFileVersionMS >> 16}.${info.dwFileVersionMS & 0xffff}.'
        '${info.dwFileVersionLS >> 16}.${info.dwFileVersionLS & 0xffff}';
  } finally {
    if (block != null) calloc.free(block);
    calloc
      ..free(root)
      ..free(length)
      ..free(fixed)
      ..free(name);
  }
}
