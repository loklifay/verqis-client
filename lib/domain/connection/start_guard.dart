import 'package:meta/meta.dart';

/// Automatic raises of one server in a row that may take the engine down.
const int _startFailureLimit = 2;

@immutable
final class ProcessExit {
  const ProcessExit({
    required this.process,
    required this.crashed,
    required this.at,
  });

  final String process;

  /// A fault of its own, not swiped away, killed for memory or updated.
  final bool crashed;

  final DateTime at;
}

@immutable
final class StartRecord {
  const StartRecord({this.failures = 0, this.serverId, this.raisingSince});

  static const StartRecord clean = StartRecord();

  final int failures;

  final String? serverId;

  /// Stored before the raise is sent, so a process dying mid-raise leaves it for
  /// the next start.
  final DateTime? raisingSince;

  /// The count carries on only for the server it was counting.
  StartRecord began(String server, DateTime at) => StartRecord(
    failures: server == serverId ? failures : 0,
    serverId: server,
    raisingSince: at,
  );

  /// Counted once per raise: the system restarting the service is not a new one.
  StartRecord engineStopped() => raisingSince == null
      ? this
      : StartRecord(failures: failures + 1, serverId: serverId);

  /// Refused, unanswered or stopped: says nothing about the engine.
  StartRecord ended() => raisingSince == null
      ? this
      : StartRecord(failures: failures, serverId: serverId);

  /// Another server is a deliberate choice and is raised as usual.
  bool holdsBack(String? activeServerId) =>
      activeServerId != null &&
      activeServerId == serverId &&
      failures >= _startFailureLimit;

  /// The moment: a [DateTime] read back from disk is local, one built elsewhere
  /// may be UTC, and those are never `==`.
  @override
  bool operator ==(Object other) =>
      other is StartRecord &&
      other.failures == failures &&
      other.serverId == serverId &&
      other.raisingSince?.millisecondsSinceEpoch ==
          raisingSince?.millisecondsSinceEpoch;

  @override
  int get hashCode =>
      Object.hash(failures, serverId, raisingSince?.millisecondsSinceEpoch);
}

/// Only a crash since the raise began counts. A run ending with no recorded
/// reason, as on Windows and below Android 11, does not.
StartRecord settleLeftover(StartRecord record, List<ProcessExit> exits) {
  final since = record.raisingSince;
  if (since == null) return record;
  final crashed = exits.any((exit) => exit.crashed && !exit.at.isBefore(since));
  return crashed ? record.engineStopped() : record.ended();
}
