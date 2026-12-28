import 'dart:convert';

import '../../core/digest.dart';
import '../../core/ids.dart';
import '../../core/result.dart';
import '../../domain/settings/mcp_access.dart';
import '../config/json_read.dart';
import '../storage/secure_store.dart';

/// The variable an MCP client passes the token in, read by the console.
const String mcpTokenVariable = 'VERQIS_MCP_TOKEN';

const String _tokenPrefix = 'vqmcp_';

abstract final class _Keys {
  static const String enabled = 'enabled';
  static const String tokens = 'tokens';
  static const String id = 'id';
  static const String name = 'name';
  static const String level = 'level';
  static const String digest = 'digest';
  static const String createdAt = 'createdAt';
  static const String lastUsedAt = 'lastUsedAt';
}

Map<String, Object?> encodeMcpAccess(McpAccess access) => <String, Object?>{
  _Keys.enabled: access.enabled,
  _Keys.tokens: [
    for (final token in access.tokens)
      <String, Object?>{
        _Keys.id: token.id,
        _Keys.name: token.name,
        _Keys.level: token.level.name,
        _Keys.digest: token.digest,
        _Keys.createdAt: token.createdAt.toUtc().toIso8601String(),
        if (token.lastUsedAt case final DateTime used)
          _Keys.lastUsedAt: used.toUtc().toIso8601String(),
      },
  ],
};

/// A token missing its level or digest is dropped.
McpAccess decodeMcpAccess(Map<String, Object?> document) => McpAccess(
  enabled: document[_Keys.enabled] == true,
  tokens: [
    for (final entry in readObjectList(document, _Keys.tokens))
      if (_decodeToken(entry) case final McpToken token) token,
  ],
);

McpToken? _decodeToken(Map<String, Object?> entry) {
  final id = readString(entry, _Keys.id);
  final level = McpLevel.parse(entry[_Keys.level]);
  final digest = readString(entry, _Keys.digest);
  final created = DateTime.tryParse(readString(entry, _Keys.createdAt) ?? '');
  if (id == null || level == null || digest == null || created == null) {
    return null;
  }
  return McpToken(
    id: id,
    name: readString(entry, _Keys.name) ?? '',
    level: level,
    digest: digest,
    createdAt: created,
    lastUsedAt: DateTime.tryParse(readString(entry, _Keys.lastUsedAt) ?? ''),
  );
}

String mcpDigestOf(String secret) => sha256Hex(utf8.encode(secret));

/// The whole digest is compared, so a near miss costs as long as a far one.
McpToken? mcpTokenFor(McpAccess access, String? secret) {
  if (secret == null || !secret.startsWith(_tokenPrefix)) return null;
  final digest = mcpDigestOf(secret);
  McpToken? found;
  for (final token in access.tokens) {
    if (_sameDigest(token.digest, digest)) found = token;
  }
  return found;
}

bool _sameDigest(String stored, String offered) {
  if (stored.length != offered.length) return false;
  var difference = 0;
  for (var index = 0; index < stored.length; index++) {
    difference |= stored.codeUnitAt(index) ^ offered.codeUnitAt(index);
  }
  return difference == 0;
}

final class McpAccessRepository {
  const McpAccessRepository(this._store);

  final SecureStore _store;

  Future<Result<McpAccess>> load() async => switch (await _store.load()) {
    Success(:final value) => Result.success(decodeMcpAccess(value)),
    Failure(:final failure) => Result.failure(failure),
  };

  Future<Result<void>> save(McpAccess access) =>
      _store.save(encodeMcpAccess(access));

  /// On the document as stored now: a revocation in the window must not be
  /// undone by a write the console prepared before it.
  Future<Result<McpAccess>> update(
    McpAccess Function(McpAccess access) change,
  ) async => switch (await _store.update(
    (stored) => encodeMcpAccess(change(decodeMcpAccess(stored))),
  )) {
    Success(:final value) => Result.success(decodeMcpAccess(value)),
    Failure(:final failure) => Result.failure(failure),
  };
}

/// The secret goes to the caller once and is not kept anywhere.
({McpAccess access, String secret}) issueMcpToken(
  McpAccess access, {
  required String name,
  required McpLevel level,
  required DateTime now,
}) {
  final secret = '$_tokenPrefix${newSecret(40)}';
  final token = McpToken(
    id: newLocalId(8),
    name: name,
    level: level,
    digest: mcpDigestOf(secret),
    createdAt: now,
  );
  return (access: access.withToken(token), secret: secret);
}
