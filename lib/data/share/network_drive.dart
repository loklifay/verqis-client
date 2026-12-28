import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../../core/logging/app_logger.dart';

const AppLogger _logger = AppLogger('share');

const int _noError = 0;
const int _notConnected = 2250;
const int _remoteNameLength = 1024;

final RegExp _driveLetter = RegExp(r'^([A-Za-z]:)[\\/]');

/// A file picked off a mapped drive, named by its share: the service runs as
/// LocalSystem and sees none of this session's letters.
String sharedNameOf(String path) =>
    Platform.isWindows ? sharedNameWith(path, _connectionOf) : path;

/// [connectionOf] answers the share behind a letter such as `Z:`, or null.
String sharedNameWith(String path, String? Function(String) connectionOf) {
  final letter = _driveLetter.firstMatch(path)?.group(1);
  if (letter == null) return path;
  final share = connectionOf(letter);
  return share == null ? path : '$share${path.substring(letter.length)}';
}

final int Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Uint32>)
_getConnection = DynamicLibrary.open('mpr.dll')
    .lookupFunction<
      Uint32 Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Uint32>),
      int Function(Pointer<Utf16>, Pointer<Utf16>, Pointer<Uint32>)
    >('WNetGetConnectionW');

String? _connectionOf(String letter) {
  final local = letter.toNativeUtf16(allocator: calloc);
  final remote = calloc<Uint16>(_remoteNameLength).cast<Utf16>();
  final length = calloc<Uint32>()..value = _remoteNameLength;
  try {
    final code = _getConnection(local, remote, length);
    if (code == _noError) return remote.toDartString();
    if (code != _notConnected) {
      _logger.warning('The share behind a drive letter was not read: $code');
    }
    return null;
  } finally {
    calloc
      ..free(local)
      ..free(remote)
      ..free(length);
  }
}
