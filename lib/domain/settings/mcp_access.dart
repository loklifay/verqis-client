import 'package:meta/meta.dart';

/// Each level grants the ones before it.
enum McpLevel {
  read,
  control,
  settings;

  bool grants(McpLevel needed) => index >= needed.index;

  static McpLevel? parse(Object? word) {
    for (final level in values) {
      if (level.name == word) return level;
    }
    return null;
  }
}

/// The secret itself is never kept: only its digest, shown once at issue.
@immutable
final class McpToken {
  const McpToken({
    required this.id,
    required this.name,
    required this.level,
    required this.digest,
    required this.createdAt,
    this.lastUsedAt,
  });

  final String id;
  final String name;
  final McpLevel level;

  /// Lower-case hex SHA-256 of the secret.
  final String digest;

  final DateTime createdAt;
  final DateTime? lastUsedAt;

  McpToken usedAt(DateTime moment) => McpToken(
    id: id,
    name: name,
    level: level,
    digest: digest,
    createdAt: createdAt,
    lastUsedAt: moment,
  );
}

@immutable
final class McpAccess {
  const McpAccess({this.enabled = false, this.tokens = const []});

  static const McpAccess off = McpAccess();

  final bool enabled;
  final List<McpToken> tokens;

  McpAccess copyWith({bool? enabled, List<McpToken>? tokens}) => McpAccess(
    enabled: enabled ?? this.enabled,
    tokens: tokens ?? this.tokens,
  );

  McpAccess withToken(McpToken token) => copyWith(tokens: [...tokens, token]);

  McpAccess withoutToken(String id) => copyWith(
    tokens: [
      for (final token in tokens)
        if (token.id != id) token,
    ],
  );

  McpAccess withTokenUsed(String id, DateTime moment) => copyWith(
    tokens: [
      for (final token in tokens) token.id == id ? token.usedAt(moment) : token,
    ],
  );
}
