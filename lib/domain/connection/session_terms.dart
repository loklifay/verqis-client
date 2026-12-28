import 'package:meta/meta.dart';

/// What one connection fixes at its start and keeps through every way in it
/// tries and every live edit.
@immutable
final class SessionTerms {
  const SessionTerms({
    this.serverId,
    this.anchorServerId,
    this.endpointPort,
    this.answers,
  });

  /// The server raised, whose alone [endpointPort] is.
  final String? serverId;

  /// The server a chain set out from: a way into another keeps its profile.
  final String? anchorServerId;

  /// Null for the port the container's config carries.
  final int? endpointPort;

  /// The probes by server a selector pinned for the session picks by. Null
  /// before the first connection.
  final Map<String, Duration>? answers;

  /// Null for a server under its own profile.
  String? anchorOf(String serverId) =>
      serverId == this.serverId && serverId != anchorServerId
      ? anchorServerId
      : null;

  int? portOf(String serverId) =>
      serverId == this.serverId ? endpointPort : null;

  SessionTerms onto(String? serverId, {required int? endpointPort}) =>
      SessionTerms(
        serverId: serverId,
        anchorServerId: anchorServerId,
        endpointPort: endpointPort,
        answers: answers,
      );

  /// For a session up that moved: the anchor stays only on the server it was
  /// held on.
  SessionTerms movedTo(String serverId, {required int? endpointPort}) =>
      SessionTerms(
        serverId: serverId,
        anchorServerId: anchorOf(serverId),
        endpointPort: endpointPort,
        answers: answers,
      );

  SessionTerms get withoutAnchor => SessionTerms(
    serverId: serverId,
    endpointPort: endpointPort,
    answers: answers,
  );

  @override
  bool operator ==(Object other) =>
      other is SessionTerms &&
      other.serverId == serverId &&
      other.anchorServerId == anchorServerId &&
      other.endpointPort == endpointPort &&
      _sameAnswers(other.answers, answers);

  @override
  int get hashCode => Object.hash(
    serverId,
    anchorServerId,
    endpointPort,
    switch (answers?.entries) {
      final entries? => Object.hashAllUnordered([
        for (final MapEntry(:key, :value) in entries) Object.hash(key, value),
      ]),
      null => null,
    },
  );
}

bool _sameAnswers(Map<String, Duration>? one, Map<String, Duration>? other) {
  if (identical(one, other)) return true;
  if (one == null || other == null || one.length != other.length) return false;
  return one.entries.every((entry) => other[entry.key] == entry.value);
}
