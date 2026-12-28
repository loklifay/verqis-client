import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../storage/secure_store.dart';
import 'dart_ssh_session.dart';

const AppLogger _logger = AppLogger('ssh');

/// A key kept before its type was, matched by fingerprint alone.
const String _untyped = '';

/// Key type to fingerprint, as `known_hosts` keeps a line per type.
typedef _HostKeys = Map<String, String>;

/// The key an unknown host showed, waiting for a person to trust it.
@immutable
final class HostKeySighting {
  const HostKeySighting({
    required this.hostName,
    required this.type,
    required this.fingerprint,
  });

  final String hostName;
  final String type;
  final String fingerprint;

  @override
  bool operator ==(Object other) =>
      other is HostKeySighting &&
      other.hostName == hostName &&
      other.type == type &&
      other.fingerprint == fingerprint;

  @override
  int get hashCode => Object.hash(hostName, type, fingerprint);
}

/// Trust on first use: a changed key, or a type the host did not show before,
/// stops the connection. Kept in a document of its own, since [SecureStore]
/// writes whole documents.
final class KnownHostsRepository implements HostKeyCheck {
  KnownHostsRepository(this._store);

  final SecureStore _store;

  @override
  Future<Set<String>> knownTypes(String hostName) async =>
      (await _keysOf(hostName)).keys.where((type) => type != _untyped).toSet();

  /// Accepts and remembers an unknown host. Throws the store's failure when it
  /// cannot be read or keeps no new key.
  @override
  Future<bool> admit(String hostName, String algorithm, String fingerprint) =>
      _admit(hostName, hostKeyType(algorithm), fingerprint, adding: true);

  /// Kept on a person's word, the host's other kept types stay.
  Future<void> trust(HostKeySighting sighting) async {
    final answer = await _store.update((entries) {
      final known = _knownIn(entries);
      final keys = known[sighting.hostName] ?? const {};
      if (keys[sighting.type] == sighting.fingerprint) return null;
      return _with(entries, known, sighting.hostName, {
        ...keys,
        sighting.type: sighting.fingerprint,
      });
    });
    if (answer case Failure(:final failure)) {
      _logger.warning('Could not keep a host key', failure);
      throw failure;
    }
  }

  /// True when [hostName] has a key kept, of any type.
  Future<bool> knows(String hostName) async =>
      (await _keysOf(hostName)).isNotEmpty;

  /// The strongest kept key, for showing. Null for a machine not visited yet.
  Future<String?> fingerprintOf(String hostName) async {
    final keys = await _keysOf(hostName);
    for (final type in _shownFirst) {
      if (keys[type] case final String fingerprint) return fingerprint;
    }
    return keys.values.firstOrNull;
  }

  /// A machine that changed its address keeps proving the key it had: [to]
  /// then refuses another key instead of trusting it on first contact. A key
  /// already kept for [to] stays.
  Future<void> carry({required String from, required String to}) async {
    final answer = await _store.update((entries) {
      final known = _knownIn(entries);
      final keys = known[from];
      if (keys == null || known.containsKey(to)) return null;
      return _with(entries, known, to, keys);
    });
    if (answer case Failure(:final failure)) {
      _logger.warning('Could not carry a host key', failure);
    }
  }

  /// The next connection then accepts whatever key it is given.
  Future<void> forget(String host) async {
    final answer = await _store.update((entries) {
      final known = _knownIn(entries);
      if (!known.containsKey(host)) return null;
      return {
        ...entries,
        StorageKeys.knownHosts: {
          for (final entry in known.entries)
            if (entry.key != host) entry.key: entry.value,
        },
      };
    });
    if (answer case Failure(:final failure)) {
      _logger.warning('Could not forget a host key', failure);
    }
  }

  Future<bool> _admit(
    String hostName,
    String type,
    String fingerprint, {
    required bool adding,
  }) async {
    final answer = await _store.update((entries) {
      final known = _knownIn(entries);
      final keys = known[hostName];
      if (keys == null) {
        if (!adding) return null;
        return _with(entries, known, hostName, {type: fingerprint});
      }
      if (keys.containsKey(type) || keys[_untyped] != fingerprint) return null;
      return _with(entries, known, hostName, {
        for (final entry in keys.entries)
          if (entry.key != _untyped) entry.key: entry.value,
        type: fingerprint,
      });
    });
    switch (answer) {
      case Failure(:final failure):
        _logger.warning('Known host keys are out of reach', failure);
        throw failure;
      case Success(:final value):
        if (_knownIn(value)[hostName]?[type] == fingerprint) return true;
        _logger.warning('Host key changed for a known server');
        return false;
    }
  }

  Future<_HostKeys> _keysOf(String hostName) async {
    switch (await _store.load()) {
      case Failure(:final failure):
        _logger.warning('Known host keys are out of reach', failure);
        return const {};
      case Success(:final value):
        return _knownIn(value)[hostName] ?? const {};
    }
  }

  static const List<String> _shownFirst = [
    'ssh-ed25519',
    'ecdsa-sha2-nistp256',
    'ecdsa-sha2-nistp384',
    'ecdsa-sha2-nistp521',
    'ssh-rsa',
  ];

  static Map<String, Object?> _with(
    Map<String, Object?> entries,
    Map<String, _HostKeys> known,
    String hostName,
    _HostKeys keys,
  ) => {
    ...entries,
    StorageKeys.knownHosts: {...known, hostName: keys},
  };

  /// A bare string is a key kept before types were, matched by fingerprint.
  static Map<String, _HostKeys> _knownIn(Map<String, Object?> entries) {
    final known = entries[StorageKeys.knownHosts];
    if (known is! Map<String, Object?>) return const {};
    return {
      for (final entry in known.entries)
        if (_keysIn(entry.value) case final _HostKeys keys) entry.key: keys,
    };
  }

  static _HostKeys? _keysIn(Object? value) => switch (value) {
    final String fingerprint => {_untyped: fingerprint},
    final Map<String, Object?> types => {
      for (final type in types.entries)
        if (type.value case final String fingerprint) type.key: fingerprint,
    },
    _ => null,
  };
}

/// For the wizard: an unknown host ends the connection with
/// `hostKeyUnconfirmed` until a person trusts the [sighting] it left.
final class ConfirmingHostKeys implements HostKeyCheck {
  ConfirmingHostKeys(this._known);

  final KnownHostsRepository _known;

  /// The last unknown key shown. Null when every host was known.
  HostKeySighting? sighting;

  @override
  Future<Set<String>> knownTypes(String hostName) =>
      _known.knownTypes(hostName);

  @override
  Future<bool> admit(
    String hostName,
    String algorithm,
    String fingerprint,
  ) async {
    final type = hostKeyType(algorithm);
    if (await _known.knows(hostName)) {
      return _known._admit(hostName, type, fingerprint, adding: false);
    }
    sighting = HostKeySighting(
      hostName: hostName,
      type: type,
      fingerprint: fingerprint,
    );
    throw const SshFailure(SshFailureReason.hostKeyUnconfirmed);
  }
}

/// For a live stand and a probe: every key is let in and nothing is kept.
final class AnyHostKey implements HostKeyCheck {
  const AnyHostKey();

  @override
  Future<Set<String>> knownTypes(String hostName) async => const {};

  @override
  Future<bool> admit(
    String hostName,
    String algorithm,
    String fingerprint,
  ) async => true;
}
