import 'package:meta/meta.dart';

import '../../core/result.dart';
import '../storage/secure_store.dart';
import 'issued_configs.dart';

abstract final class _StaleKeys {
  static const String stale = 'Share/staleAccesses';
}

/// Accesses whose handed-out config predates an obfuscation rollover, kept
/// until each gets a new file. On the device, since the server has no field
/// the original client would not overwrite.
@immutable
final class StaleAccesses {
  const StaleAccesses(this._byContainer);

  static const StaleAccesses empty = StaleAccesses(<String, Set<String>>{});

  final Map<String, Set<String>> _byContainer;

  Set<String> of(String serverId, String containerName) =>
      _byContainer[_key(serverId, containerName)] ?? const <String>{};

  bool holds(IssuedAccess access) =>
      of(access.serverId, access.containerName).contains(access.clientId);

  bool get isEmpty => _byContainer.isEmpty;

  /// Resets the whole container: a second rotation makes re-sent files stale.
  StaleAccesses marked(
    String serverId,
    String containerName,
    Iterable<String> clientIds,
  ) {
    final marked = clientIds.toSet();
    if (marked.isEmpty) return cleared(serverId, containerName);
    return StaleAccesses({
      ..._byContainer,
      _key(serverId, containerName): marked,
    });
  }

  /// One access more, the rest of its container kept.
  StaleAccesses added(IssuedAccess access) => StaleAccesses({
    ..._byContainer,
    _key(access.serverId, access.containerName): {
      ...of(access.serverId, access.containerName),
      access.clientId,
    },
  });

  StaleAccesses handed(IssuedAccess access) {
    final key = _key(access.serverId, access.containerName);
    final left = {...of(access.serverId, access.containerName)}
      ..remove(access.clientId);
    return left.isEmpty
        ? cleared(access.serverId, access.containerName)
        : StaleAccesses({..._byContainer, key: left});
  }

  StaleAccesses cleared(String serverId, String containerName) {
    final key = _key(serverId, containerName);
    return StaleAccesses({
      for (final entry in _byContainer.entries)
        if (entry.key != key) entry.key: entry.value,
    });
  }

  Map<String, Object?> toJson() => <String, Object?>{
    for (final entry in _byContainer.entries) entry.key: entry.value.toList(),
  };

  static StaleAccesses fromJson(Map<String, Object?> json) => StaleAccesses({
    for (final entry in json.entries)
      if (entry.value case final List<Object?> ids)
        entry.key: {
          for (final id in ids)
            if (id is String && id.isNotEmpty) id,
        },
  });

  static String _key(String serverId, String containerName) =>
      '$serverId/$containerName';
}

final class StaleAccessesRepository {
  const StaleAccessesRepository(this._store);

  final SecureStore _store;

  Future<Result<StaleAccesses>> load() async {
    switch (await _store.load()) {
      case Success(:final value):
        final stored = value[_StaleKeys.stale];
        return Result.success(
          stored is Map<String, Object?>
              ? StaleAccesses.fromJson(stored)
              : StaleAccesses.empty,
        );
      case Failure(:final failure):
        return Result.failure(failure);
    }
  }

  Future<Result<void>> save(StaleAccesses accesses) =>
      _store.save(<String, Object?>{_StaleKeys.stale: accesses.toJson()});
}
