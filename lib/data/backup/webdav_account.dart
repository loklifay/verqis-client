import '../../core/result.dart';
import '../config/json_read.dart';
import '../storage/secure_store.dart';

final class WebDavAccount {
  const WebDavAccount({
    required this.folder,
    required this.user,
    required this.password,
    this.certificate,
  });

  /// Always ends with a slash, or resolving against it lands beside the folder.
  final Uri folder;
  final String user;
  final String password;

  /// Hex SHA-256 confirmed by hand. Consulted only when the system refuses the
  /// certificate, so a CA renewal does not break the backup.
  final String? certificate;

  WebDavAccount withCertificate(String? certificate) => WebDavAccount(
    folder: folder,
    user: user,
    password: password,
    certificate: certificate,
  );

  /// Whether [other] keeps its backup in the same place under the same name.
  bool sameStorageAs(WebDavAccount other) =>
      folder == other.folder && user == other.user;

  /// Whether a confirmed certificate still applies to [other].
  bool sameServerAs(WebDavAccount other) =>
      folder.scheme == other.folder.scheme &&
      folder.host == other.folder.host &&
      folder.port == other.folder.port;

  @override
  bool operator ==(Object other) =>
      other is WebDavAccount &&
      other.folder == folder &&
      other.user == user &&
      other.password == password &&
      other.certificate == certificate;

  @override
  int get hashCode => Object.hash(folder, user, password, certificate);
}

String readableCertificate(String certificate) => [
  for (var index = 0; index + 1 < certificate.length; index += 2)
    certificate.substring(index, index + 2).toUpperCase(),
].join(':');

/// Null for an unusable address. Credentials in the URL are refused, since it
/// is shown wherever the URL is.
Uri? parseWebDavFolder(String typed) {
  final address = Uri.tryParse(typed.trim());
  if (address == null) return null;
  if (address.scheme != 'https' && address.scheme != 'http') return null;
  if (address.host.isEmpty || address.userInfo.isNotEmpty) return null;
  if (address.hasQuery || address.hasFragment) return null;
  final path = address.path.endsWith('/') ? address.path : '${address.path}/';
  return address.replace(path: path);
}

abstract final class _WebDavKeys {
  static const String account = 'webdav';

  static const String folder = 'folder';
  static const String user = 'user';
  static const String password = 'password';
  static const String certificate = 'certificate';
  static const String knownCopy = 'knownCopy';
}

/// Outside the backup: the key to the storage does not travel inside it.
final class WebDavAccountRepository {
  const WebDavAccountRepository(this._store);

  final SecureStore _store;

  Future<Result<WebDavAccount?>> load() async {
    switch (await _store.load()) {
      case Failure(:final failure):
        return Result.failure(failure);
      case Success(:final value):
        return Result.success(
          _accountIn(readObject(value, _WebDavKeys.account)),
        );
    }
  }

  static WebDavAccount? _accountIn(Map<String, Object?> stored) {
    final folder = parseWebDavFolder(
      readString(stored, _WebDavKeys.folder) ?? '',
    );
    if (folder == null) return null;
    return WebDavAccount(
      folder: folder,
      user: readString(stored, _WebDavKeys.user) ?? '',
      password: readString(stored, _WebDavKeys.password) ?? '',
      certificate: readString(stored, _WebDavKeys.certificate),
    );
  }

  /// The copy known in the storage stays known only while the storage does. A
  /// document that cannot be read is written over: connecting again mends it.
  Future<Result<void>> save(WebDavAccount account) async {
    final stored = switch (await _store.load()) {
      Success(:final value) => readObject(value, _WebDavKeys.account),
      Failure() => const <String, Object?>{},
    };
    final kept = _accountIn(stored)?.sameStorageAs(account) ?? false;
    return _store.save(<String, Object?>{
      _WebDavKeys.account: <String, Object?>{
        _WebDavKeys.folder: account.folder.toString(),
        _WebDavKeys.user: account.user,
        _WebDavKeys.password: account.password,
        _WebDavKeys.certificate: ?account.certificate,
        if (kept) _WebDavKeys.knownCopy: ?stored[_WebDavKeys.knownCopy],
      },
    });
  }

  /// When the copy this device last uploaded or restored was written, by the
  /// storage's clock. Null when it knows none.
  Future<Result<DateTime?>> knownCopy() async => switch (await _store.load()) {
    Failure(:final failure) => Result.failure(failure),
    Success(:final value) => Result.success(
      DateTime.tryParse(
        readString(
              readObject(value, _WebDavKeys.account),
              _WebDavKeys.knownCopy,
            ) ??
            '',
      ),
    ),
  };

  /// Null forgets it. Nothing is written once [account] was replaced by one
  /// of another storage.
  Future<Result<void>> rememberCopy(
    WebDavAccount account,
    DateTime? writtenAt,
  ) async {
    final written = await _store.update((entries) {
      final stored = readObject(entries, _WebDavKeys.account);
      if (!(_accountIn(stored)?.sameStorageAs(account) ?? false)) return null;
      return <String, Object?>{
        _WebDavKeys.account: <String, Object?>{
          for (final MapEntry(:key, :value) in stored.entries)
            if (key != _WebDavKeys.knownCopy) key: value,
          _WebDavKeys.knownCopy: ?writtenAt?.toUtc().toIso8601String(),
        },
      };
    });
    return switch (written) {
      Failure(:final failure) => Result.failure(failure),
      Success() => const Result.success(null),
    };
  }

  Future<Result<void>> forget() => _store.save(const <String, Object?>{});
}
