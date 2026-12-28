import 'package:meta/meta.dart';

import '../../core/result.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../config/server_codec.dart';
import '../storage/secure_store.dart';

abstract final class _IssuedKeys {
  static const String issued = 'Share/issued';
}

/// Client halves of handed-out accesses: a WireGuard private key exists only
/// here, so without it an access can be revoked but not handed over again.
/// Left out of the backup, since other people's keys are not ours to move.
@immutable
final class IssuedConfigs {
  const IssuedConfigs(this._byKey);

  static const IssuedConfigs empty = IssuedConfigs(<String, ContainerConfig>{});

  final Map<String, ContainerConfig> _byKey;

  ContainerConfig? operator [](IssuedAccess access) => _byKey[access._key];

  bool holds(IssuedAccess access) => _byKey.containsKey(access._key);

  List<IssuedAccess> accessesOf(String serverId, String containerName) {
    final prefix = _prefixOf(serverId, containerName);
    return [
      for (final key in _byKey.keys)
        if (key.startsWith(prefix))
          IssuedAccess(
            serverId: serverId,
            containerName: containerName,
            clientId: key.substring(prefix.length),
          ),
    ];
  }

  IssuedConfigs added(IssuedAccess access, ContainerConfig config) =>
      IssuedConfigs({..._byKey, access._key: config});

  IssuedConfigs without(Iterable<IssuedAccess> accesses) {
    final keys = {for (final access in accesses) access._key};
    return _where((key) => !keys.contains(key));
  }

  IssuedConfigs cleared(String serverId, String containerName) {
    final prefix = _prefixOf(serverId, containerName);
    return _where((key) => !key.startsWith(prefix));
  }

  /// Itself when every key stays, which an update takes as nothing to write.
  IssuedConfigs _where(bool Function(String key) kept) =>
      _byKey.keys.every(kept)
      ? this
      : IssuedConfigs({
          for (final entry in _byKey.entries)
            if (kept(entry.key)) entry.key: entry.value,
        });

  /// Ends in `/`, since `amnezia-awg` is a prefix of `amnezia-awg2`.
  static String _prefixOf(String serverId, String containerName) =>
      '$serverId/$containerName/';
}

/// A client id is unique only within its container.
@immutable
final class IssuedAccess {
  const IssuedAccess({
    required this.serverId,
    required this.containerName,
    required this.clientId,
  });

  final String serverId;
  final String containerName;
  final String clientId;

  String get _key => '$serverId/$containerName/$clientId';
}

/// A key an older client wrote under a container it named otherwise.
String _currentKey(String key) {
  for (final MapEntry(key: legacy, value: container)
      in DockerContainer.legacyWireNames.entries) {
    final segment = '/$legacy/';
    if (key.contains(segment)) {
      return key.replaceFirst(segment, '/${container.wireName}/');
    }
  }
  return key;
}

final class IssuedConfigsRepository {
  const IssuedConfigsRepository(this._store);

  final SecureStore _store;

  Future<Result<IssuedConfigs>> load() async {
    switch (await _store.load()) {
      case Success(:final value):
        return Result.success(_decode(value));
      case Failure(:final failure):
        return Result.failure(failure);
    }
  }

  static IssuedConfigs _decode(Map<String, Object?> document) {
    final stored = document[_IssuedKeys.issued];
    if (stored is! Map<String, Object?>) return IssuedConfigs.empty;
    return IssuedConfigs({
      for (final entry in stored.entries)
        if (entry.value case final Map<String, Object?> config)
          _currentKey(entry.key): decodeContainerConfig(config),
    });
  }

  Future<Result<void>> save(IssuedConfigs configs) =>
      _store.save(_encode(configs));

  /// [change] answering the configs it was handed writes nothing.
  Future<Result<void>> update(
    IssuedConfigs Function(IssuedConfigs configs) change,
  ) async => switch (await _store.update((stored) {
    final configs = _decode(stored);
    final changed = change(configs);
    return identical(changed, configs) ? null : _encode(changed);
  })) {
    Success() => const Result.success(null),
    Failure(:final failure) => Result.failure(failure),
  };

  static Map<String, Object?> _encode(IssuedConfigs configs) => {
    _IssuedKeys.issued: {
      for (final entry in configs._byKey.entries)
        entry.key: encodeContainerConfig(entry.value),
    },
  };
}
