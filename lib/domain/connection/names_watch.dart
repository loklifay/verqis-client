import 'package:meta/meta.dart';

import 'connection_state.dart';

/// How far back the resolver's failures are counted.
const Duration namesWindow = Duration(seconds: 30);

/// Fewer failures than this are a name that does not exist or a slow site.
const int _fewestFailures = 3;

/// The share of failures, one in five, below which the resolver mostly works.
const int _failedShareDivisor = 5;

@immutable
final class _NamesSample {
  const _NamesSample(this.at, this.asked, this.failed, this.received);

  final DateTime at;
  final int asked;
  final int failed;
  final int received;
}

/// Whether names stop resolving while the tunnel still carries bytes: a hint
/// that the resolver, not the connection, is what fails.
@immutable
final class NamesWatch {
  const NamesWatch({this.degraded = false, this.episodes = 0})
    : _samples = const [];

  const NamesWatch._(this._samples, this.degraded, this.episodes);

  final List<_NamesSample> _samples;

  final bool degraded;

  /// How many times this session turned degraded.
  final int episodes;

  /// Names asked and left unanswered over the window, zero before two samples.
  ({int asked, int failed}) get recent {
    if (_samples.length < 2) return (asked: 0, failed: 0);
    final first = _samples.first;
    final last = _samples.last;
    return (
      asked: last.asked - first.asked,
      failed: last.failed - first.failed,
    );
  }

  NamesWatch withSample(TunnelStatistics sample, DateTime now) {
    final next = _NamesSample(
      now,
      sample.resolverQueries,
      sample.resolverFailed,
      sample.receivedBytes,
    );
    final last = _samples.isEmpty ? null : _samples.last;
    // Counters below the last mean another session or a resolver raised again.
    if (last != null &&
        (next.asked < last.asked ||
            next.failed < last.failed ||
            next.received < last.received)) {
      return NamesWatch._([next], false, episodes);
    }
    final kept = <_NamesSample>[
      for (final sample in _samples)
        if (now.difference(sample.at) <= namesWindow) sample,
      next,
    ];
    final first = kept.first;
    final asked = next.asked - first.asked;
    final failed = next.failed - first.failed;
    final carries = next.received > first.received;
    final failing =
        carries &&
        failed >= _fewestFailures &&
        failed * _failedShareDivisor >= asked;
    return NamesWatch._(
      kept,
      failing,
      episodes + (failing && !degraded ? 1 : 0),
    );
  }
}
