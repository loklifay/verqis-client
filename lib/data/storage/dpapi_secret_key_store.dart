import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import '../../core/logging/app_logger.dart';
import 'secure_store.dart';
import '../../core/file_paths.dart';
import '../../core/file_writes.dart';

const AppLogger _logger = AppLogger('storage');

/// Reads `flutter_secure_storage`'s file (a string map in one DPAPI blob)
/// without the plugin, which the console binary cannot use.
final class DpapiSecretKeyStore implements SecretKeyStore {
  const DpapiSecretKeyStore(this.directory);

  /// Passed in: the window and the console binary resolve it differently.
  final Directory directory;

  /// The plugin's own name, which existing installations were written under.
  static const String _keyName = 'amnezia.storage.key';

  static const String _fileName = 'flutter_secure_storage.dat';

  @override
  Future<SecretKeyAnswer> read() async {
    final Map<String, String>? entries;
    try {
      entries = _read();
    } on WindowsException catch (error) {
      _logger.error('Windows would not unprotect the store', error);
      return SecretKeyUnavailable(detail: _code(error));
    } on FileSystemException catch (error) {
      _logger.error('The protected store cannot be opened', error);
      return SecretKeyUnavailable(detail: systemCodeOf(error));
    } on FormatException catch (error) {
      _logger.error('The protected store is not a map of strings', error);
      return const SecretKeyUnavailable();
    }
    if (entries == null) return const SecretKeyUnavailable();
    final encoded = entries[_keyName];
    if (encoded == null || encoded.isEmpty) return const SecretKeyAbsent();
    try {
      return SecretKeyFound(base64.decode(encoded));
    } on FormatException catch (error) {
      _logger.error(
        'The protected store holds a value that is not a key',
        error,
      );
      return const SecretKeyLost();
    }
  }

  @override
  Future<bool> write(List<int> key) async {
    final entries = _entries();
    return entries != null && _save({...entries, _keyName: base64.encode(key)});
  }

  @override
  Future<bool> delete() async {
    final entries = _entries();
    return entries != null && _save(entries..remove(_keyName));
  }

  /// Null when this user cannot decrypt it, which is not an empty store: the
  /// key may be intact elsewhere and must not be replaced.
  Map<String, String>? _entries() {
    try {
      return _read();
    } on Object catch (error) {
      _logger.error('The protected store cannot be read', error);
      return null;
    }
  }

  /// Null for a store that decrypts to something other than a map.
  Map<String, String>? _read() {
    final file = File(_path);
    if (!file.existsSync()) return <String, String>{};
    final decoded = jsonDecode(utf8.decode(_unprotect(file.readAsBytesSync())));
    if (decoded is! Map) return null;
    return decoded.map(
      (key, value) => MapEntry<String, String>('$key', '$value'),
    );
  }

  /// Replaced whole: the key encrypts the whole store, and a write torn
  /// halfway would leave it unreadable.
  bool _save(Map<String, String> entries) {
    try {
      replaceFileSync(File(_path), _protect(utf8.encode(jsonEncode(entries))));
      return true;
    } on FileSystemException catch (error) {
      _logger.error('The protected store could not be written', error);
      return false;
    } on WindowsException catch (error) {
      _logger.error('Windows would not protect the key', error);
      return false;
    }
  }

  String get _path => pathIn(directory.path, _fileName);
}

String _code(WindowsException error) =>
    '0x${(error.hr.code & 0xFFFFFFFF).toRadixString(16).toUpperCase().padLeft(8, '0')}';

Uint8List _protect(Uint8List plain) => _dpapi(
  plain,
  (input, output) => CryptProtectData(input, null, null, null, 0, output),
);

Uint8List _unprotect(Uint8List encrypted) => _dpapi(
  encrypted,
  (input, output) => CryptUnprotectData(input, null, null, null, 0, output),
);

typedef _DpapiCall = Win32Result<bool> Function(
  Pointer<CRYPT_INTEGER_BLOB> input,
  Pointer<CRYPT_INTEGER_BLOB> output,
);

Uint8List _dpapi(Uint8List bytes, _DpapiCall call) {
  final buffer = calloc<Uint8>(bytes.length);
  final input = calloc<CRYPT_INTEGER_BLOB>();
  final output = calloc<CRYPT_INTEGER_BLOB>();
  try {
    buffer.asTypedList(bytes.length).setAll(0, bytes);
    input.ref
      ..cbData = bytes.length
      ..pbData = buffer;
    final Win32Result(:value, :error) = call(input, output);
    if (!value || output.ref.pbData.address == 0) {
      throw WindowsException(HRESULT.fromWin32(error));
    }
    try {
      return Uint8List.fromList(
        output.ref.pbData.asTypedList(output.ref.cbData),
      );
    } finally {
      LocalFree(HLOCAL(output.ref.pbData.cast()));
    }
  } finally {
    // The plain side is the key itself.
    buffer.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
    free(output);
    free(input);
    free(buffer);
  }
}
