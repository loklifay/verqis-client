import 'dart:convert';

import 'package:meta/meta.dart';
import 'package:flutter/services.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../desktop/service_client.dart';
import '../desktop/service_protocol.dart';
import '../platform/channel_missing.dart';
import '../platform/pigeon/dpi_probe.g.dart';
import 'dpi_engine_plan.dart';
import 'dpi_probe_candidates.dart';
import 'dpi_strategy_codec.dart';

const AppLogger _logger = AppLogger('dpi');

@immutable
final class DpiProbeOutcome {
  const DpiProbeOutcome({
    required this.strategy,
    required this.answered,
    this.elapsed = Duration.zero,
    this.problem = '',
    this.http3,
    this.unreachable = false,
    this.spoofed = false,
  });

  final DpiStrategy strategy;

  /// Whether the handshake completed.
  final bool answered;

  final Duration elapsed;

  /// The router's own sentence, shown as is.
  final String problem;

  /// Whether the answer's head offered HTTP/3, null where the engine does not
  /// say, as an older Windows service.
  final bool? http3;

  /// A failure that is the name's and not the strategy's: no address it
  /// reaches, or no connection made. The Windows service does not tell.
  final bool unreachable;

  /// The [unreachable] name the network's resolver answered only with
  /// non-public addresses, where no set is measured.
  final bool spoofed;
}

/// What one call of a search answered.
@immutable
final class DpiProbeAnswer {
  const DpiProbeAnswer(this.outcomes, {this.moved = false, this.over = false});

  /// The candidates measured, one missing was not and is no failure.
  final List<DpiProbeOutcome> outcomes;

  /// The device left the network the search holds, so [outcomes] are about a
  /// path no longer taken.
  final bool moved;

  /// The run or the call ended, by its budget or a stop, before every
  /// candidate was measured.
  final bool over;
}

/// One search, from [DpiProbe.begin] to [DpiProbe.end]: every call in between
/// names it, and its budget bounds them all. The budget runs on a monotonic
/// clock, [elapsed] stands in for it in a test.
@immutable
final class DpiProbeRun {
  DpiProbeRun(this.id, this._budget, {Duration Function()? elapsed})
    : _elapsed = elapsed ?? _started();

  final int id;
  final Duration _budget;
  final Duration Function() _elapsed;

  Duration get remaining => _budget - _elapsed();

  static Duration Function() _started() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }
}

/// What a server's first packet to a QUIC Initial was. Each proves the
/// Initial reached it.
enum DpiQuicAnswer {
  /// The handshake going on: the server speaks QUIC version 1.
  initial,

  /// The server asking for the Initial again with a token.
  retry,

  /// The server not speaking version 1 at all, so HTTP/3 there is not lost to
  /// the network.
  negotiation,
}

/// One QUIC Initial for a name, with no strategy: whether the network lets
/// the name's QUIC through at all.
@immutable
final class DpiQuicOutcome {
  const DpiQuicOutcome({
    required this.answered,
    this.elapsed = Duration.zero,
    this.problem = '',
    this.answer,
    this.versionTwo,
    this.prelude,
    this.moved = false,
    this.over = false,
  });

  final bool answered;
  final Duration elapsed;
  final String problem;

  /// Null where the engine does not say, as an older one does not.
  final DpiQuicAnswer? answer;

  /// Whether a version 2 Initial got through where version 1 was silenced:
  /// true is a box reading version 1 alone. Null where it was not asked.
  final bool? versionTwo;

  /// The same for a version 1 Initial after a datagram of a reserved version:
  /// true is a box that judges a flow by its first packet.
  final bool? prelude;

  /// As [DpiProbeAnswer.moved].
  final bool moved;

  /// The run ended before an answer, which is no verdict at all.
  final bool over;
}

const Result<DpiProbeAnswer> _over = Result.success(
  DpiProbeAnswer([], over: true),
);

/// Runs the strategy search outside any session. Where nothing can, it fails,
/// as an empty list would read as «nothing works here».
abstract interface class DpiProbe {
  /// What this engine tries, cheapest first, starting with nothing.
  List<DpiStrategy> get candidates;

  /// How many names may be walked at once. One name is never walked twice at
  /// once: a burst of handshakes for one name is what a box freezes for.
  int get concurrency;

  /// The longest a whole search runs, QUIC included.
  Duration get budget;

  /// Starts a search of [budget] on the network the device stands on now,
  /// held for the whole of it where the engine holds one.
  Future<Result<DpiProbeRun>> begin();

  /// Tries [candidates] in order within [run], allowing each address
  /// [timeout], [firstOnly] asks the name's first address alone. At [budget]
  /// the call answers what it measured, [DpiProbeAnswer.over].
  Future<Result<DpiProbeAnswer>> probe(
    DpiProbeRun run, {
    required String name,
    required List<DpiStrategy> candidates,
    required Duration timeout,
    required Duration budget,
    bool firstOnly = false,
  });

  /// Allows each address of [name] [timeout].
  Future<Result<DpiQuicOutcome>> probeQuic(
    DpiProbeRun run, {
    required String name,
    required Duration timeout,
  });

  /// Stops [run]: a call of it in flight then answers at once with what it
  /// measured. Ending a run that ended already does nothing.
  Future<void> end(DpiProbeRun run);
}

/// Android: the router in the application's own process.
final class DpiProbeChannel implements DpiProbe {
  DpiProbeChannel([DpiProbeHostApi? api]) : _api = api ?? DpiProbeHostApi();

  final DpiProbeHostApi _api;

  @override
  List<DpiStrategy> get candidates => dpiProbeCandidates;

  @override
  int get concurrency => 3;

  @override
  Duration get budget => dpiProbeBudget;

  static const Result<Never> _noNetwork = Result.failure(
    DpiEngineFailure(DpiEngineFailureReason.noInterface),
  );

  @override
  Future<Result<DpiProbeRun>> begin() async {
    try {
      final network = await _api.pinNetwork();
      if (network == null) return _noNetwork;
      final run = await _api.begin(network, budget.inMilliseconds);
      return Result.success(DpiProbeRun(run, budget));
    } on PlatformException catch (error, stackTrace) {
      return _refused('The search did not begin', error, stackTrace);
    }
  }

  @override
  Future<Result<DpiProbeAnswer>> probe(
    DpiProbeRun run, {
    required String name,
    required List<DpiStrategy> candidates,
    required Duration timeout,
    required Duration budget,
    bool firstOnly = false,
  }) async {
    if (budget.inMilliseconds <= 0) return _over;
    try {
      final answer = await _api.probe(
        run.id,
        name,
        jsonEncode([
          for (final candidate in candidates) encodeDpiStrategy(candidate),
        ]),
        timeout.inMilliseconds,
        firstOnly,
        budget.inMilliseconds,
      );
      return Result.success(_dpiProbeAnswer(jsonDecode(answer), candidates));
    } on PlatformException catch (error, stackTrace) {
      return _refused('The search failed', error, stackTrace);
    }
  }

  @override
  Future<Result<DpiQuicOutcome>> probeQuic(
    DpiProbeRun run, {
    required String name,
    required Duration timeout,
  }) async {
    try {
      final answer = await _api.probeQuic(run.id, name, timeout.inMilliseconds);
      return Result.success(_dpiQuicOutcome(jsonDecode(answer)));
    } on PlatformException catch (error, stackTrace) {
      return _refused('The QUIC probe failed', error, stackTrace);
    }
  }

  @override
  Future<void> end(DpiProbeRun run) async {
    try {
      await _api.end(run.id);
    } on PlatformException catch (error, stackTrace) {
      if (isChannelMissing(error)) return;
      _logger.warning('The search would not end', error, stackTrace);
    }
  }

  static Result<Never> _refused(
    String message,
    PlatformException error,
    StackTrace stackTrace,
  ) {
    if (isChannelMissing(error)) {
      _logger.warning('The search is not available here', error, stackTrace);
      return const Result.failure(
        PlatformFailure(PlatformFailureReason.channelMissing),
      );
    }
    _logger.warning(message, error, stackTrace);
    return const Result.failure(
      PlatformFailure(PlatformFailureReason.callFailed),
    );
  }
}

/// Windows: the service runs winws2 for each candidate and dials past the
/// tunnel, on a connection of its own.
final class ServiceDpiProbe implements DpiProbe {
  ServiceDpiProbe(this._client);

  final ServiceClient _client;

  /// Starting winws2 the first time loads its driver.
  static const Duration _startAllowance = Duration(seconds: 25);

  static const Duration _resolveAllowance = Duration(seconds: 10);

  /// The service ends a call at its budget and answers, this is the answer's
  /// way back.
  static const Duration _replyAllowance = Duration(seconds: 5);

  /// Told apart by the service so one run's learned addresses and late stop do
  /// not reach the next. Numbered from the time, as the service outlives the
  /// window that numbered the last.
  static int _lastRun = 0;

  @override
  List<DpiStrategy> get candidates => dpiEngineCandidates;

  /// Each candidate raises a winws2 of its own, and two beside each other were
  /// never run on hardware.
  @override
  int get concurrency => 1;

  /// Twice the router's: one name at a time, and a winws2 to raise for every
  /// candidate.
  @override
  Duration get budget => dpiProbeBudget * 2;

  /// The service measures past the tunnel at every call.
  @override
  Future<Result<DpiProbeRun>> begin() async {
    final now = DateTime.now().microsecondsSinceEpoch;
    _lastRun = now > _lastRun ? now : _lastRun + 1;
    return Result.success(DpiProbeRun(_lastRun, budget));
  }

  @override
  Future<Result<DpiProbeAnswer>> probe(
    DpiProbeRun run, {
    required String name,
    required List<DpiStrategy> candidates,
    required Duration timeout,
    required Duration budget,
    bool firstOnly = false,
  }) async {
    if (budget.inMilliseconds <= 0) return _over;
    final whole =
        _resolveAllowance +
        (_startAllowance + timeout * dpiProbeAddressesAtMost) *
            candidates.length;
    final allowed = whole < budget ? whole : budget;
    try {
      final answer = await _client.callAside(
        ServiceProtocol.methodDpiProbe,
        <String, Object?>{
          'name': name,
          'candidates': [
            for (final candidate in candidates) encodeDpiStrategy(candidate),
          ],
          'timeout': timeout.inMilliseconds,
          'budget': allowed.inMilliseconds,
          'run': run.id,
          if (firstOnly) 'firstOnly': true,
        },
        deadline: allowed + _replyAllowance,
      );
      final decoded = _dpiProbeAnswer(answer, candidates);
      if (decoded.over || run.remaining > Duration.zero) {
        return Result.success(decoded);
      }
      // A service older than the run tells no end of its own.
      return Result.success(DpiProbeAnswer(decoded.outcomes, over: true));
    } on AppFailure catch (failure) {
      _logger.failure('The search failed', failure);
      return Result.failure(failure);
    }
  }

  @override
  Future<Result<DpiQuicOutcome>> probeQuic(
    DpiProbeRun run, {
    required String name,
    required Duration timeout,
  }) async {
    final remaining = run.remaining;
    if (remaining <= Duration.zero) {
      return const Result.success(DpiQuicOutcome(answered: false, over: true));
    }
    final whole = _resolveAllowance + dpiProbeQuicAtMost(timeout);
    final budget = whole < remaining ? whole : remaining;
    try {
      final answer = await _client.callAside(
        ServiceProtocol.methodDpiProbeQuic,
        <String, Object?>{
          'name': name,
          'timeout': timeout.inMilliseconds,
          'budget': budget.inMilliseconds,
          'run': run.id,
        },
        deadline: budget + _replyAllowance,
      );
      return Result.success(_dpiQuicOutcome(answer));
    } on AppFailure catch (failure) {
      _logger.failure('The QUIC probe failed', failure);
      return Result.failure(failure);
    }
  }

  @override
  Future<void> end(DpiProbeRun run) async {
    try {
      await _client.call(ServiceProtocol.methodDpiProbeStop, <String, Object?>{
        'run': run.id,
      });
    } on AppFailure catch (failure) {
      _logger.failure('The search would not stop', failure);
    }
  }
}

/// Both engines answer by index into [candidates].
DpiProbeAnswer _dpiProbeAnswer(Object? document, List<DpiStrategy> candidates) {
  if (document is! Map<String, Object?>) return const DpiProbeAnswer([]);
  final moved = document['moved'] == true;
  final over = document['over'] == true;
  final results = document['results'];
  if (results is! List) {
    return DpiProbeAnswer(const [], moved: moved, over: over);
  }

  final outcomes = <DpiProbeOutcome>[];
  for (final result in results) {
    if (result is! Map<String, Object?>) continue;
    final index = result['index'];
    if (index is! int || index < 0 || index >= candidates.length) continue;
    outcomes.add(
      DpiProbeOutcome(
        strategy: candidates[index],
        answered: result['ok'] == true,
        elapsed: Duration(
          milliseconds: switch (result['millis']) {
            final int millis => millis,
            _ => 0,
          },
        ),
        problem: switch (result['error']) {
          final String problem => problem,
          _ => '',
        },
        http3: switch (result['h3']) {
          final bool http3 => http3,
          _ => null,
        },
        unreachable: result['unreachable'] == true,
        spoofed: result['spoofed'] == true,
      ),
    );
  }
  return DpiProbeAnswer(outcomes, moved: moved, over: over);
}

/// Both engines answer one object of the shape a candidate's result has.
DpiQuicOutcome _dpiQuicOutcome(Object? document) {
  if (document is! Map<String, Object?>) {
    return const DpiQuicOutcome(answered: false);
  }
  return DpiQuicOutcome(
    answered: document['ok'] == true,
    elapsed: Duration(
      milliseconds: switch (document['millis']) {
        final int millis => millis,
        _ => 0,
      },
    ),
    problem: switch (document['error']) {
      final String problem => problem,
      _ => '',
    },
    answer: switch (document['answer']) {
      'initial' => DpiQuicAnswer.initial,
      'retry' => DpiQuicAnswer.retry,
      'negotiation' => DpiQuicAnswer.negotiation,
      _ => null,
    },
    versionTwo: switch (document['v2']) {
      final bool passed => passed,
      _ => null,
    },
    prelude: switch (document['prelude']) {
      final bool passed => passed,
      _ => null,
    },
    moved: document['moved'] == true,
    over: document['over'] == true,
  );
}
