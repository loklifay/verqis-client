import '../../domain/traffic/resolver_check.dart';
import '../config/json_read.dart';

/// The verdict every engine answers in: `{"firstMillis", "repeatMillis"}` of a
/// resolver that answered, `{"stage", "reason", "issuedTo"}` of one that failed.
ResolverCheck? parseResolverCheck(String? encoded) {
  if (encoded == null || encoded.isEmpty) return null;
  final decoded = decodeJsonObject(encoded);
  return decoded == null ? null : resolverCheckOf(decoded);
}

/// Null for a stage this build does not know and for a verdict that names
/// neither a stage nor a time: neither reads as a resolver that answers.
ResolverCheck? resolverCheckOf(Map<String, Object?> decoded) {
  final stage = readString(decoded, 'stage');
  if (stage == null) {
    final first = _duration(decoded, 'firstMillis');
    if (first == null) return null;
    return ResolverCheck(
      first: first,
      repeat: _duration(decoded, 'repeatMillis'),
    );
  }
  final failedAt = ResolverStage.values.asNameMap()[stage];
  if (failedAt == null) return null;
  return ResolverCheck(
    failedAt: failedAt,
    failure:
        ResolverStageFailure.values.asNameMap()[readString(
          decoded,
          'reason',
        )] ??
        ResolverStageFailure.failed,
    issuedTo: readString(decoded, 'issuedTo'),
  );
}

Duration? _duration(Map<String, Object?> decoded, String key) =>
    switch (readInt(decoded, key)) {
      final millis? => Duration(milliseconds: millis),
      null => null,
    };
