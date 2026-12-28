import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import '../../core/logging/app_logger.dart';
import 'linux_support_directory.dart';
import 'secure_store.dart';

const AppLogger _logger = AppLogger('storage');

/// Why the Secret Service did not answer, with libsecret's message.
final class SecretServiceFailure implements Exception {
  const SecretServiceFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The one item `flutter_secure_storage_linux` keeps, as a JSON string map.
abstract interface class SecretServiceItem {
  /// Null when there is no such item. Throws [SecretServiceFailure].
  Future<String?> lookup();

  /// Throws [SecretServiceFailure].
  Future<void> store(String value);
}

/// Reads the window's key without the plugin, which the console binary cannot
/// use. An empty answer is trusted only over an empty directory: a locked
/// collection answers just as empty.
final class LibsecretKeyStore implements SecretKeyStore {
  LibsecretKeyStore(this.directory, {SecretServiceItem? item})
    : _item = item ?? _LibsecretItem();

  final Directory directory;
  final SecretServiceItem _item;

  /// The plugin's own name, which existing installations were written under.
  static const String _keyName = 'amnezia.storage.key';

  @override
  Future<SecretKeyAnswer> read() async {
    final entries = await _entries();
    if (entries == null) return const SecretKeyUnavailable();
    final encoded = entries[_keyName];
    if (encoded == null || encoded.isEmpty) {
      return _holdsDocuments()
          ? const SecretKeyUnavailable()
          : const SecretKeyAbsent();
    }
    try {
      return SecretKeyFound(base64.decode(encoded));
    } on FormatException catch (error) {
      _logger.error('The keyring holds a value that is not a key', error);
      return const SecretKeyLost();
    }
  }

  @override
  Future<bool> write(List<int> key) async {
    final entries = await _entries();
    if (entries == null) return false;
    return _save({...entries, _keyName: base64.encode(key)});
  }

  @override
  Future<bool> delete() async {
    final entries = await _entries();
    if (entries == null) return false;
    return _save(entries..remove(_keyName));
  }

  /// Null when the service did not answer, which is not an empty item.
  Future<Map<String, String>?> _entries() async {
    try {
      final stored = await _item.lookup();
      if (stored == null || stored.isEmpty) return <String, String>{};
      final decoded = jsonDecode(stored);
      if (decoded is! Map) return null;
      return decoded.map(
        (key, value) => MapEntry<String, String>('$key', '$value'),
      );
    } on SecretServiceFailure catch (error) {
      _logger.error('The keyring did not answer', error);
      return null;
    } on FormatException catch (error) {
      _logger.error('The keyring item is not the plugin\'s map', error);
      return null;
    }
  }

  Future<bool> _save(Map<String, String> entries) async {
    try {
      await _item.store(jsonEncode(entries));
      return true;
    } on SecretServiceFailure catch (error) {
      _logger.error('The keyring refused the key', error);
      return false;
    }
  }

  /// The documents are named `verqis_*.json`, the settings file is not one.
  bool _holdsDocuments() =>
      directory.existsSync() &&
      directory.listSync().whereType<File>().any((file) {
        final name = file.uri.pathSegments.last;
        return name.startsWith('verqis_') && name.endsWith('.json');
      });
}

/// `SecretSchema` of libsecret: a name, flags, 32 attribute slots, padding.
final class _Schema extends Struct {
  external Pointer<Utf8> name;

  @Int32()
  external int flags;

  @Array(32)
  external Array<_SchemaAttribute> attributes;

  @Int32()
  external int reserved;

  external Pointer<Void> reserved1;
  external Pointer<Void> reserved2;
  external Pointer<Void> reserved3;
  external Pointer<Void> reserved4;
  external Pointer<Void> reserved5;
  external Pointer<Void> reserved6;
  external Pointer<Void> reserved7;
}

final class _SchemaAttribute extends Struct {
  external Pointer<Utf8> name;

  @Int32()
  external int type;
}

final class _GError extends Struct {
  @Uint32()
  external int domain;

  @Int32()
  external int code;

  external Pointer<Utf8> message;
}

typedef _Lookup = Pointer<Utf8> Function(
  Pointer<_Schema> schema,
  Pointer<Void> attributes,
  Pointer<Void> cancellable,
  Pointer<Pointer<_GError>> error,
);
typedef _LookupNative = Pointer<Utf8> Function(
  Pointer<_Schema>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Pointer<_GError>>,
);
typedef _Store = int Function(
  Pointer<_Schema> schema,
  Pointer<Void> attributes,
  Pointer<Utf8> collection,
  Pointer<Utf8> label,
  Pointer<Utf8> password,
  Pointer<Void> cancellable,
  Pointer<Pointer<_GError>> error,
);
typedef _StoreNative = Int32 Function(
  Pointer<_Schema>,
  Pointer<Void>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Utf8>,
  Pointer<Void>,
  Pointer<Pointer<_GError>>,
);
typedef _HashNew = Pointer<Void> Function(Pointer<Void>, Pointer<Void>);
typedef _Insert = void Function(Pointer<Void>, Pointer<Void>, Pointer<Void>);
typedef _InsertNative = Void Function(
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Void>,
);
typedef _Release = void Function(Pointer<Void>);
typedef _ReleaseNative = Void Function(Pointer<Void>);

/// The item as `flutter_secure_storage_linux` addresses it: schema named by
/// its label, one `account` attribute, the default collection.
final class _LibsecretItem implements SecretServiceItem {
  /// A collection that has to be created or unlocked waits on a prompt that
  /// a console has nobody to show, so the call is abandoned.
  static const Duration _deadline = Duration(seconds: 10);

  static const String _label = '$linuxApplicationId/FlutterSecureStorage';
  static const String _account = '$linuxApplicationId.secureStorage';

  /// `SECRET_SCHEMA_ATTRIBUTE_STRING`.
  static const int _stringAttribute = 0;

  @override
  Future<String?> lookup() => _bounded(() => _LibsecretItem()._lookup());

  @override
  Future<void> store(String value) =>
      _bounded(() => _LibsecretItem()._store(value));

  /// On an isolate of its own, since the call blocks the one it runs on.
  static Future<T> _bounded<T>(T Function() call) => Isolate.run(call).timeout(
    _deadline,
    onTimeout: () => throw const SecretServiceFailure(
      'the keyring did not answer: it may be waiting for a prompt',
    ),
  );

  String? _lookup() => _call((libraries, schema, attributes, error) {
    final lookup = libraries.secret.lookupFunction<_LookupNative, _Lookup>(
      'secret_password_lookupv_sync',
    );
    final result = lookup(schema, attributes, nullptr, error);
    _throwIfFailed(libraries, error);
    if (result == nullptr) return null;
    try {
      return result.toDartString();
    } finally {
      libraries.secret.lookupFunction<_ReleaseNative, _Release>(
        'secret_password_free',
      )(result.cast());
    }
  });

  void _store(String value) => _call((libraries, schema, attributes, error) {
    final store = libraries.secret.lookupFunction<_StoreNative, _Store>(
      'secret_password_storev_sync',
    );
    final label = _label.toNativeUtf8();
    final password = value.toNativeUtf8();
    try {
      store(schema, attributes, nullptr, label, password, nullptr, error);
      _throwIfFailed(libraries, error);
    } finally {
      malloc
        ..free(label)
        ..free(password);
    }
  });

  T _call<T>(
    T Function(
      _Libraries libraries,
      Pointer<_Schema> schema,
      Pointer<Void> attributes,
      Pointer<Pointer<_GError>> error,
    )
    work,
  ) {
    final libraries = _Libraries.open();
    final name = _label.toNativeUtf8();
    final attributeName = 'account'.toNativeUtf8();
    final account = _account.toNativeUtf8();
    final schema = calloc<_Schema>();
    final error = calloc<Pointer<_GError>>();
    schema.ref
      ..name = name
      ..flags = 0;
    schema.ref.attributes[0]
      ..name = attributeName
      ..type = _stringAttribute;
    final glib = libraries.glib;
    final table = glib.lookupFunction<_HashNew, _HashNew>('g_hash_table_new')(
      glib.lookup<Void>('g_str_hash'),
      glib.lookup<Void>('g_str_equal'),
    );
    try {
      glib.lookupFunction<_InsertNative, _Insert>('g_hash_table_insert')(
        table,
        attributeName.cast(),
        account.cast(),
      );
      return work(libraries, schema, table, error);
    } finally {
      glib.lookupFunction<_ReleaseNative, _Release>('g_hash_table_unref')(
        table,
      );
      calloc
        ..free(schema)
        ..free(error);
      malloc
        ..free(name)
        ..free(attributeName)
        ..free(account);
    }
  }

  static void _throwIfFailed(
    _Libraries libraries,
    Pointer<Pointer<_GError>> error,
  ) {
    final failure = error.value;
    if (failure == nullptr) return;
    final message = failure.ref.message.toDartString();
    libraries.glib.lookupFunction<_ReleaseNative, _Release>('g_error_free')(
      failure.cast(),
    );
    error.value = nullptr;
    throw SecretServiceFailure(message);
  }
}

final class _Libraries {
  const _Libraries(this.secret, this.glib);

  /// Throws [SecretServiceFailure] where libsecret is not installed.
  factory _Libraries.open() {
    if (!Platform.isLinux) {
      throw const SecretServiceFailure('libsecret is a Linux library');
    }
    try {
      return _Libraries(
        DynamicLibrary.open('libsecret-1.so.0'),
        DynamicLibrary.open('libglib-2.0.so.0'),
      );
    } on ArgumentError catch (error) {
      throw SecretServiceFailure('libsecret is not installed: $error');
    }
  }

  final DynamicLibrary secret;
  final DynamicLibrary glib;
}
