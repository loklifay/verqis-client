import '../../core/result.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/server/premium_account.dart';
import '../config/json_read.dart';
import '../config/server_codec.dart';
import '../storage/secure_store.dart';
import 'premium_gateway.dart';

const String _prefix = 'Premium/';

/// A version without it reads only [_prefix] entries and keeps the rest.
const String _unwrittenPrefix = 'PremiumUnwritten/';

/// `<group id>/<country>`: one file per country of a subscription.
const String _filePrefix = 'PremiumFile/';

const String _countryKey = 'country';
const String _protocolKey = 'protocol';
const String _issuedAtKey = 'issuedAt';
const String _accessExpiresAtKey = 'accessExpiresAt';
const String _serverIdKey = 'serverId';
const String _serverKey = 'server';
const String _nameKey = 'name';
const String _iconKey = 'icon';

/// A config the gateway issued that the catalog has not taken yet: the gateway
/// revoked the one it replaced, so it is all the group has.
final class UnwrittenIssue {
  const UnwrittenIssue({
    required this.country,
    required this.protocol,
    required this.issued,
    required this.issuedAt,
  });

  final String country;
  final PremiumProtocol protocol;
  final PremiumIssued issued;
  final DateTime issuedAt;
}

/// Subscription keys by the id of the group they fill, the issue each group's
/// catalog has not taken yet, and whom its countries' files were handed to.
final class PremiumKeys {
  const PremiumKeys(this._store);

  final SecureStore _store;

  Future<Result<String?>> read(String groupId) async => switch (await _store
      .load()) {
    Success(:final value) => Result.success(switch (value['$_prefix$groupId']) {
      final String key when key.trim().isNotEmpty => key,
      _ => null,
    }),
    Failure(:final failure) => Result.failure(failure),
  };

  /// An issue held under the key before belongs to that key, so it goes.
  Future<Result<void>> write(String groupId, String key) => _change(
    (entries) =>
        {...entries, '$_prefix$groupId': key.trim()}
          ..remove('$_unwrittenPrefix$groupId'),
  );

  Future<Result<void>> forget(String groupId) => _change(
    (entries) => {
      for (final entry in entries.entries)
        if (entry.key != '$_prefix$groupId' &&
            entry.key != '$_unwrittenPrefix$groupId' &&
            !entry.key.startsWith(_filesOf(groupId)))
          entry.key: entry.value,
    },
  );

  /// By country, leaving out a record this version cannot read.
  Future<Result<Map<String, PremiumFileLabel>>> labels(String groupId) async {
    final prefix = _filesOf(groupId);
    return switch (await _store.load()) {
      Success(:final value) => Result.success({
        for (final MapEntry(:key, :value) in value.entries)
          if (key.startsWith(prefix))
            key.substring(prefix.length): ?_decodeLabel(value),
      }),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  /// Null takes the label off.
  Future<Result<void>> writeLabel(
    String groupId,
    String country,
    PremiumFileLabel? label,
  ) {
    final key = '${_filesOf(groupId)}$country';
    return _change(
      (entries) => switch (label) {
        final label? => {...entries, key: _encodeLabel(label)},
        null when entries.containsKey(key) => {...entries}..remove(key),
        null => null,
      },
    );
  }

  /// By group id, leaving out a record this version cannot read.
  Future<Result<Map<String, UnwrittenIssue>>> unwritten() async =>
      switch (await _store.load()) {
        Success(:final value) => Result.success({
          for (final MapEntry(:key, :value) in value.entries)
            if (key.startsWith(_unwrittenPrefix))
              key.substring(_unwrittenPrefix.length): ?_decodeUnwritten(value),
        }),
        Failure(:final failure) => Result.failure(failure),
      };

  Future<Result<void>> keepUnwritten(String groupId, UnwrittenIssue issue) =>
      _change(
        (entries) => {
          ...entries,
          '$_unwrittenPrefix$groupId': _encodeUnwritten(issue),
        },
      );

  Future<Result<void>> forgetUnwritten(String groupId) => _change(
    (entries) => entries.containsKey('$_unwrittenPrefix$groupId')
        ? ({...entries}..remove('$_unwrittenPrefix$groupId'))
        : null,
  );

  Future<Result<void>> _change(
    Map<String, Object?>? Function(Map<String, Object?>) change,
  ) async => switch (await _store.update(change)) {
    Success() => const Result.success(null),
    Failure(:final failure) => Result.failure(failure),
  };
}

String _filesOf(String groupId) => '$_filePrefix$groupId/';

Map<String, Object?> _encodeLabel(PremiumFileLabel label) => {
  _nameKey: label.name,
  _iconKey: ?label.icon?.storedValue,
};

PremiumFileLabel? _decodeLabel(Object? stored) {
  if (stored is! Map<String, Object?>) return null;
  final name = readString(stored, _nameKey);
  if (name == null || name.trim().isEmpty) return null;
  return PremiumFileLabel(
    name: name,
    icon: ChosenIcon.parse(readString(stored, _iconKey)),
  );
}

Map<String, Object?> _encodeUnwritten(UnwrittenIssue issue) => {
  _countryKey: issue.country,
  _protocolKey: issue.protocol.wire,
  _issuedAtKey: issue.issuedAt.toUtc().toIso8601String(),
  _accessExpiresAtKey: ?issue.issued.accessExpiresAt?.toUtc().toIso8601String(),
  _serverIdKey: issue.issued.server.id,
  _serverKey: encodeServer(
    issue.issued.server,
    includeCredentials: true,
    includeLocalState: true,
  ),
};

UnwrittenIssue? _decodeUnwritten(Object? stored) {
  if (stored is! Map<String, Object?>) return null;
  final country = readString(stored, _countryKey);
  final protocol = PremiumProtocol.fromWire(readString(stored, _protocolKey));
  final issuedAt = DateTime.tryParse(readString(stored, _issuedAtKey) ?? '');
  final serverId = readString(stored, _serverIdKey);
  final server = readObject(stored, _serverKey);
  if (country == null ||
      protocol == null ||
      issuedAt == null ||
      serverId == null ||
      server.isEmpty) {
    return null;
  }
  return UnwrittenIssue(
    country: country,
    protocol: protocol,
    issued: PremiumIssued(
      server: decodeServer(id: serverId, json: server),
      accessExpiresAt: DateTime.tryParse(
        readString(stored, _accessExpiresAtKey) ?? '',
      ),
    ),
    issuedAt: issuedAt,
  );
}
