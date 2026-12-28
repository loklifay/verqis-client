import '../../domain/connection/session_terms.dart';
import '../config/json_read.dart';

const String _anchorServerId = 'anchorServerId';
const String _endpointPort = 'endpointPort';
const String _answers = 'answers';

/// Null for terms that say nothing a window could not work out itself.
Map<String, Object?>? encodeSessionTerms(SessionTerms terms) {
  final block = <String, Object?>{
    _anchorServerId: ?terms.anchorServerId,
    _endpointPort: ?terms.endpointPort,
    if (terms.answers case final answers?)
      _answers: {
        for (final MapEntry(:key, :value) in answers.entries)
          key: value.inMicroseconds,
      },
  };
  return block.isEmpty ? null : block;
}

/// The terms of the session standing on [serverId], null where the platform
/// names none: keys arrive as [Object] from a channel.
SessionTerms? decodeSessionTerms(Object? value, {required String? serverId}) {
  if (value is! Map || serverId == null) return null;
  final block = <String, Object?>{
    for (final MapEntry(:key, :value) in value.entries)
      if (key is String) key: value,
  };
  return SessionTerms(
    serverId: serverId,
    anchorServerId: readString(block, _anchorServerId),
    endpointPort: readInt(block, _endpointPort),
    answers: switch (block[_answers]) {
      final Map<Object?, Object?> answers => {
        for (final MapEntry(:key, :value) in answers.entries)
          if ((key, value) case (final String id, final num micros))
            id: Duration(microseconds: micros.toInt()),
      },
      _ => null,
    },
  );
}
