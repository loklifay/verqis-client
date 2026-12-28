import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/platform/host_capabilities.dart' as capabilities;
import '../../data/desktop/service_providers.dart';
import '../../data/traffic/dpi_probe.dart';
import '../../data/traffic/dpi_probe_candidates.dart';
import '../../domain/network/trusted_network.dart';
import '../../domain/traffic/dpi_auto_name.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../networks/trusted_networks_providers.dart';
import '../settings/settings_providers.dart';

part 'dpi_probe_providers.g.dart';

/// Replaced in tests, which must not open connections.
@Riverpod(keepAlive: true)
DpiProbe dpiProbeChannel(Ref ref) => capabilities.hasDesktopService
    ? ServiceDpiProbe(ref.watch(serviceClientProvider))
    : DpiProbeChannel();

@immutable
sealed class DpiProbeState {
  const DpiProbeState();
}

final class _DpiProbeIdle extends DpiProbeState {
  const _DpiProbeIdle();
}

enum DpiProbePhase {
  /// Every candidate once on each name's first address, after the control.
  quick,

  /// The best of them again on every address.
  confirm,

  quic,
}

@immutable
final class DpiProbeProgress {
  const DpiProbeProgress({
    this.phase = DpiProbePhase.quick,
    this.done = 0,
    this.pending = 0,
    this.share = 0,
  });

  final DpiProbePhase phase;

  /// Attempts of [phase] made so far, and still queued for it.
  final int done;
  final int pending;

  /// Of the whole search, never goes back.
  final double share;
}

final class DpiProbeRunning extends DpiProbeState {
  const DpiProbeRunning({required this.names, required this.progress});

  final List<String> names;

  /// Moves with every candidate, so only the bar that shows it listens.
  final ValueListenable<DpiProbeProgress> progress;
}

/// Stopped by hand: nothing it measured is ranked, and the climb stays.
final class DpiProbeCancelled extends DpiProbeState {
  const DpiProbeCancelled();
}

/// How one candidate did over every name and every round.
@immutable
final class DpiProbeScore {
  const DpiProbeScore({
    required this.strategy,
    required this.cost,
    required this.namesPassed,
    required this.succeeded,
    required this.tried,
    required this.elapsed,
    this.proven = 0,
    this.confirmed = 0,
  });

  final DpiStrategy strategy;

  /// Its place in the walk, cheapest first.
  final int cost;

  /// Names it opened in every round it was asked: the COVERAGE of
  /// blockcheck2.
  final int namesPassed;

  final int succeeded;

  /// Attempts measured, and the rounds a set dropped after a failure skipped:
  /// it has failed them too. Attempts the budget left out are not here.
  final int tried;

  /// The mean of the answered attempts.
  final Duration elapsed;

  /// Attempts it answered itself. [succeeded] also credits it with names that
  /// opened with no strategy at all, where it was never tried.
  final int proven;

  /// Names it opened on the quick pass and then on every address again,
  /// failing nowhere: only such a set is written to the climb.
  final int confirmed;

  DpiProbeScore withStrategy(DpiStrategy strategy) => DpiProbeScore(
    strategy: strategy,
    cost: cost,
    namesPassed: namesPassed,
    succeeded: succeeded,
    tried: tried,
    elapsed: elapsed,
    proven: proven,
    confirmed: confirmed,
  );
}

final class DpiProbeFinished extends DpiProbeState {
  const DpiProbeFinished({
    required this.names,
    required this.scores,
    this.quic = const {},
    this.quicUnchecked = const {},
    this.withoutHttp3 = const {},
    this.unreachable = const {},
    this.spoofed = const {},
    this.unmeasured = const {},
    this.measured = 0,
    this.skipped = 0,
  });

  final List<String> names;

  /// One plain QUIC Initial per name, apart from the ranking: a strategy's
  /// decoy before an Initial does not move the boxes that read it. Empty where
  /// the engine could not ask.
  final Map<String, DpiQuicOutcome> quic;

  /// Names the search meant to ask and has no verdict on: their question
  /// failed, or the budget ran out before it. Empty where the engine could not
  /// ask.
  final Set<String> quicUnchecked;

  /// Names whose whole answer over TCP offered no HTTP/3: their Initial going
  /// unanswered says nothing about the network.
  final Set<String> withoutHttp3;

  /// Names no connection reached even without a strategy: no set could have
  /// opened them, so they count against none.
  final Set<String> unreachable;

  /// The [unreachable] names the network's resolver answered only with
  /// non-public addresses.
  final Set<String> spoofed;

  /// Names the budget ran out before.
  final Set<String> unmeasured;

  /// Attempts made, and attempts the budget left out.
  final int measured;
  final int skipped;

  /// The names a set could be judged on.
  int get reached => names.length - unreachable.length - unmeasured.length;

  /// Names whose HTTP/3 of version 1 gets through.
  int get quicPassed => quic.values
      .where(
        (outcome) =>
            outcome.answered && outcome.answer != DpiQuicAnswer.negotiation,
      )
      .length;

  List<String> get quicSilenced => [
    for (final MapEntry(key: name, value: outcome) in quic.entries)
      if (!outcome.answered && !withoutHttp3.contains(name)) name,
  ];

  /// Names whose HTTP/3 the network does not take: nothing offered over TCP,
  /// or a server that answered the Initial by not speaking version 1.
  List<String> get quicUndeclared => [
    for (final MapEntry(key: name, value: outcome) in quic.entries)
      if (!outcome.answered && withoutHttp3.contains(name) ||
          outcome.answer == DpiQuicAnswer.negotiation)
        name,
  ];

  /// Silenced names whose version 2 Initial got through: a box reading
  /// version 1 alone, which is what a browser writes.
  List<String> get quicVersionFiltered => [
    for (final name in quicSilenced)
      if (quic[name]?.versionTwo ?? false) name,
  ];

  /// Silenced names whose Initial got through after a reserved prelude.
  /// Measured only: no engine writes the prelude yet.
  List<String> get quicOpenedByPrelude => [
    for (final name in quicSilenced)
      if (quic[name]?.prelude ?? false) name,
  ];

  bool get quicDropped =>
      top.isNotEmpty && top.every((score) => score.strategy.blockQuic);

  /// Most reliable first: names passed in every round, then the share of
  /// attempts answered, then the cheaper one. Timings are left out, as runs a
  /// second apart would rank by noise.
  final List<DpiProbeScore> scores;

  static const int _topSize = 5;

  /// Only a set that opened something itself: one credited with names that
  /// opened plainly was never measured.
  List<DpiProbeScore> get top => [
    for (final score in scores)
      if (!score.strategy.isEmpty && score.proven > 0) score,
  ].take(_topSize).toList(growable: false);

  /// What the climb is written from: a set that answered the quick pass alone
  /// was never asked on the name's other addresses.
  List<DpiStrategy> get climb => [
    for (final score in top)
      if (score.confirmed > 0) score.strategy,
  ];

  DpiProbeScore? get winner => top.firstOrNull;

  /// Whether every name answered without any strategy in every round.
  bool get answersUntouched => scores.any(
    (score) =>
        score.strategy.isEmpty &&
        score.tried > 0 &&
        score.succeeded == score.tried,
  );

  DpiProbeFinished withScores(List<DpiProbeScore> scores) => DpiProbeFinished(
    names: names,
    scores: scores,
    quic: quic,
    quicUnchecked: quicUnchecked,
    withoutHttp3: withoutHttp3,
    unreachable: unreachable,
    spoofed: spoofed,
    unmeasured: unmeasured,
    measured: measured,
    skipped: skipped,
  );
}

/// The device moved to another network mid-search: a ranking over both would
/// read as one network's.
final class DpiProbeNetworkChanged extends DpiProbeState {
  const DpiProbeNetworkChanged();
}

final class DpiProbeFailed extends DpiProbeState {
  const DpiProbeFailed(this.failure);

  final AppFailure failure;
}

/// Sets confirmed on every address after the quick pass: the climb takes five.
const int _confirmedAtMost = 5;

enum _Reach { unknown, open, blocked, unreachable }

/// What a search learned of one name.
final class _Name {
  _Name(this.name, int candidates)
    : answered = List.filled(candidates, 0),
      failed = List.filled(candidates, 0);

  final String name;
  _Reach reach = _Reach.unknown;
  bool spoofed = false;

  /// Rounds it had an attempt measured in.
  int rounds = 0;

  int controlAnswered = 0;
  int controlTried = 0;
  final List<int> answered;
  final List<int> failed;
}

typedef _Item = ({int candidate, int round});

/// Lanes are taken first come, first served, so waiting names take turns.
final class _Lanes {
  _Lanes(this._free);

  int _free;
  final Queue<Completer<void>> _waiting = Queue();

  Future<void> take() {
    if (_free > 0) {
      _free--;
      return Future.value();
    }
    final turn = Completer<void>();
    _waiting.add(turn);
    return turn.future;
  }

  void give() {
    if (_waiting.isEmpty) {
      _free++;
    } else {
      _waiting.removeFirst().complete();
    }
  }
}

/// What a search of [text] walks: its names, once each, up to the limit.
List<String> dpiProbeNames(String text) => [
  ...{
    for (final part in text.split(RegExp(r'[\s,]+')))
      if (dpiSiteName(part) case final String name) name,
  },
].take(dpiProbeNamesLimit).toList(growable: false);

/// Runs beside a session too: both engines tie the probe's sockets to the
/// physical network, so the tunnel is not what is measured.
@riverpod
class DpiProbeController extends _$DpiProbeController {
  /// Moves on with every search and every stop. A walk of an older one writes
  /// nothing.
  int _generation = 0;
  DpiProbeRun? _run;
  Future<void>? _walking;
  ValueNotifier<DpiProbeProgress>? _progress;

  @override
  DpiProbeState build() {
    final channel = ref.watch(dpiProbeChannelProvider);
    final progress = _progress = ValueNotifier(const DpiProbeProgress());
    ref.onDispose(() {
      _generation++;
      if (_run case final DpiProbeRun run) unawaited(channel.end(run));
      progress.dispose();
    });
    return const _DpiProbeIdle();
  }

  bool _live(int generation) => ref.mounted && generation == _generation;

  /// A quick pass first, then the best few candidates are confirmed on every
  /// address in the remaining rounds. The candidate order differs per name.
  Future<void> run(String text) async {
    final names = dpiProbeNames(text);
    final progress = _progress;
    if (names.isEmpty || state is DpiProbeRunning || progress == null) return;

    final generation = ++_generation;
    progress.value = const DpiProbeProgress();
    state = DpiProbeRunning(names: names, progress: progress);
    final previous = _walking;
    final walking = Completer<void>();
    _walking = walking.future;
    try {
      // The engine is still busy with the stopped search until its call returns.
      await previous;
      if (_live(generation)) await _search(generation, names, progress);
    } finally {
      walking.complete();
    }
  }

  Future<void> _search(
    int generation,
    List<String> texts,
    ValueNotifier<DpiProbeProgress> progress,
  ) async {
    final network = await freshNetworkFingerprint(ref);
    if (!_live(generation)) return;
    final probe = ref.read(dpiProbeChannelProvider);
    final DpiProbeRun run;
    switch (await probe.begin()) {
      case Failure(failure: final refused):
        if (_live(generation)) state = DpiProbeFailed(refused);
        return;
      case Success(:final value):
        run = value;
    }
    _run = run;
    try {
      await _walk(generation, texts, progress, probe, run, network);
    } finally {
      await probe.end(run);
      if (_run == run) _run = null;
    }
  }

  Future<void> _walk(
    int generation,
    List<String> texts,
    ValueNotifier<DpiProbeProgress> progress,
    DpiProbe probe,
    DpiProbeRun run,
    NetworkFingerprint? network,
  ) async {
    final candidates = probe.candidates;
    final control = candidates.indexOf(DpiStrategy.none);
    final names = [for (final text in texts) _Name(text, candidates.length)];
    final millis = List<int>.filled(candidates.length, 0);
    final offersHttp3 = <String>{};
    final saysNoHttp3 = <String>{};
    // What the candidates may still spend, the rest is the QUIC probe's.
    Duration left() =>
        run.remaining -
        dpiProbeQuicReserve(
          names.where((name) => name.reach != _Reach.unreachable).length,
          concurrency: probe.concurrency,
        );

    var measured = 0;
    var skipped = 0;
    var doneBefore = 0;
    AppFailure? failure;
    var moved = false;
    var over = false;
    bool going() => _live(generation) && !moved && failure == null && !over;

    Future<void> phase(
      DpiProbePhase phase,
      Map<_Name, List<_Item>> work,
      int projected,
    ) async {
      var done = 0;
      var pending = work.values.fold(0, (sum, items) => sum + items.length);
      void show() {
        if (!_live(generation)) return;
        final all = doneBefore + done;
        final share = all / (all + pending + projected);
        progress.value = DpiProbeProgress(
          phase: phase,
          done: done,
          pending: pending,
          share: share > progress.value.share ? share : progress.value.share,
        );
      }

      show();
      final lanes = _Lanes(probe.concurrency);
      Future<void> walkName(_Name name, List<_Item> items) async {
        for (final (index, item) in items.indexed) {
          await lanes.take();
          try {
            if (going() && left() <= Duration.zero) over = true;
            if (!going()) {
              skipped += items.length - index;
              return;
            }
            final strategy = candidates[item.candidate];
            final answer = await probe.probe(
              run,
              name: name.name,
              candidates: [strategy],
              timeout: dpiProbeTimeout,
              budget: left(),
              firstOnly: item.round == 1 && item.candidate != control,
            );
            if (!_live(generation)) return;
            pending--;
            switch (answer) {
              case Failure(failure: final refused):
                failure ??= refused;
              case Success(value: DpiProbeAnswer(moved: true)):
                moved = true;
                state = const DpiProbeNetworkChanged();
              case Success(value: DpiProbeAnswer(:final outcomes))
                  when outcomes.isEmpty:
                skipped++;
              case Success(value: DpiProbeAnswer(:final outcomes)):
                done++;
                measured++;
                final outcome = outcomes.first;
                switch (outcome.http3) {
                  case true:
                    offersHttp3.add(name.name);
                  // A candidate that failed carries no head to have said no.
                  case false when outcome.answered:
                    saysNoHttp3.add(name.name);
                  case _:
                }
                _note(name, item, outcome, control);
                if (outcome.answered && item.candidate != control) {
                  millis[item.candidate] += outcome.elapsed.inMilliseconds;
                }
            }
            if (answer case Success(value: DpiProbeAnswer(over: true))) {
              over = true;
            }
            show();
            // Checked between candidates: a result from a left network is discarded.
            if (going() && await _moved(network, generation)) moved = true;
            if (name.reach case _Reach.open || _Reach.unreachable
                when item.round == 1) {
              pending -= items.length - index - 1;
              return;
            }
          } finally {
            lanes.give();
          }
        }
      }

      await Future.wait([
        for (final MapEntry(key: name, value: items) in work.entries)
          walkName(name, items),
      ]);
      doneBefore += done;
    }

    final others = [
      for (var index = 0; index < candidates.length; index++)
        if (index != control) index,
    ];
    final confirming = (names.length * _confirmedAtMost * (dpiProbeRounds - 1));
    await phase(DpiProbePhase.quick, {
      for (final (position, name) in names.indexed)
        name: [
          if (control >= 0) (candidate: control, round: 1),
          for (final candidate in _turned(others, position, names.length))
            (candidate: candidate, round: 1),
        ],
    }, confirming + names.length);

    final best = _best(names, others);
    for (var round = 2; round <= dpiProbeRounds && going(); round++) {
      await phase(DpiProbePhase.confirm, {
        for (final name in names)
          if (name.reach == _Reach.open && control >= 0)
            name: [(candidate: control, round: round)]
          else if (name.reach == _Reach.blocked)
            name: [
              for (final candidate in best)
                if (name.failed[candidate] == 0 &&
                    name.answered[candidate] == round - 1)
                  (candidate: candidate, round: round),
            ],
      }, names.length * _confirmedAtMost * (dpiProbeRounds - round));
    }

    if (!_live(generation) || moved) return;
    if (failure case final AppFailure refused) {
      state = DpiProbeFailed(refused);
      return;
    }
    if (await _moved(network, generation)) return;

    final scores = _rank([
      for (var index = 0; index < candidates.length; index++)
        _score(index, candidates[index], names, millis[index], control),
    ]);
    progress.value = DpiProbeProgress(
      phase: DpiProbePhase.quic,
      share: progress.value.share,
    );
    final quic = await _probeQuic(probe, run, [
      for (final name in names)
        if (name.reach case _Reach.open || _Reach.blocked) name.name,
    ], generation);
    if (!_live(generation)) return;
    if (quic?.values.any((outcome) => outcome.moved) ?? false) {
      state = const DpiProbeNetworkChanged();
      return;
    }
    if (await _moved(network, generation)) return;
    final finished = DpiProbeFinished(
      names: texts,
      scores: scores,
      quic: quic ?? const {},
      quicUnchecked: {
        if (quic != null)
          for (final name in names)
            if (name.reach != _Reach.unreachable &&
                !quic.containsKey(name.name))
              name.name,
      },
      withoutHttp3: saysNoHttp3.difference(offersHttp3),
      unreachable: {
        for (final name in names)
          if (name.reach == _Reach.unreachable) name.name,
      },
      spoofed: {
        for (final name in names)
          if (name.reach == _Reach.unreachable && name.spoofed) name.name,
      },
      unmeasured: {
        for (final name in names)
          if (name.reach == _Reach.unknown) name.name,
      },
      measured: measured,
      skipped: skipped,
    );
    state = finished;
    // A search that confirmed nothing keeps the earlier climb.
    if (finished.climb case final climb when climb.isNotEmpty) {
      await ref.read(dpiClimbOrderControllerProvider.notifier).set(climb);
    }
  }

  /// A candidate's outcome on [name]. One that reached nothing where the
  /// control did has failed itself, as one whose unusual SYN a box drops.
  static void _note(
    _Name name,
    _Item item,
    DpiProbeOutcome outcome,
    int control,
  ) {
    name.rounds = item.round > name.rounds ? item.round : name.rounds;
    if (item.candidate == control) {
      name.controlTried++;
      if (outcome.answered) name.controlAnswered++;
      if (item.round > 1) return;
      name.spoofed = outcome.spoofed;
      name.reach = switch (outcome) {
        DpiProbeOutcome(answered: true) => _Reach.open,
        DpiProbeOutcome(unreachable: true) => _Reach.unreachable,
        _ => _Reach.blocked,
      };
      return;
    }
    if (outcome.answered) {
      name.answered[item.candidate]++;
    } else {
      name.failed[item.candidate]++;
    }
  }

  /// [candidates] begun at a point of its own for the name at [position] of
  /// [count].
  static List<int> _turned(List<int> candidates, int position, int count) {
    final start = position * candidates.length ~/ count;
    return [...candidates.skip(start), ...candidates.take(start)];
  }

  /// What answered the quick pass on the most names, the cheaper first.
  static List<int> _best(List<_Name> names, List<int> candidates) {
    int opened(int candidate) => names
        .where(
          (name) =>
              name.reach == _Reach.blocked &&
              name.answered[candidate] > 0 &&
              name.failed[candidate] == 0,
        )
        .length;
    final answered =
        [
          for (final candidate in candidates)
            if (opened(candidate) > 0) candidate,
        ]..sort(
          (a, b) => switch (opened(b).compareTo(opened(a))) {
            0 => a.compareTo(b),
            final order => order,
          },
        );
    return answered.take(_confirmedAtMost).toList(growable: false);
  }

  /// True when the run ends here: stopped, or on another network than
  /// [network]. Both unknown is no move.
  Future<bool> _moved(NetworkFingerprint? network, int generation) async {
    final now = await freshNetworkFingerprint(ref);
    if (!_live(generation)) return true;
    if (now == network) return false;
    state = const DpiProbeNetworkChanged();
    return true;
  }

  /// After the rounds, so its datagrams never race a handshake being timed.
  /// One attempt per name: a refused Initial costs its 4-tuple minutes of
  /// silence. Null where the engine cannot ask.
  Future<Map<String, DpiQuicOutcome>?> _probeQuic(
    DpiProbe probe,
    DpiProbeRun run,
    List<String> names,
    int generation,
  ) async {
    final outcomes = <String, DpiQuicOutcome>{};
    final queue = [...names];
    var asks = true;
    Future<void> walk() async {
      while (queue.isNotEmpty && _live(generation)) {
        final name = queue.removeAt(0);
        final answer = await probe.probeQuic(
          run,
          name: name,
          timeout: dpiProbeQuicTimeout,
        );
        switch (answer) {
          case Success(:final value) when !value.over:
            outcomes[name] = value;
            if (value.moved) queue.clear();
          case Failure(
            failure: PlatformFailure(
                  reason: PlatformFailureReason.channelMissing,
                ) ||
                TunnelFailure(reason: TunnelFailureReason.serviceOutdated),
          ):
            asks = false;
            queue.clear();
          case _:
        }
      }
    }

    await Future.wait([
      for (var worker = 0; worker < probe.concurrency; worker++) walk(),
    ]);
    if (!asks) return null;
    return {
      for (final name in names)
        if (outcomes[name] case final DpiQuicOutcome outcome) name: outcome,
    };
  }

  /// The ranked sets drop QUIC, so an application whose Initial is silenced
  /// falls back to TCP at once. The climb takes them as well.
  Future<void> dropQuic() async {
    if (state case final DpiProbeFinished finished) {
      final dropped = finished.withScores([
        for (final score in finished.scores)
          score.strategy.isEmpty
              ? score
              : score.withStrategy(score.strategy.copyWith(blockQuic: true)),
      ]);
      state = dropped;
      if (dropped.climb case final climb when climb.isNotEmpty) {
        await ref.read(dpiClimbOrderControllerProvider.notifier).set(climb);
      }
    }
  }

  /// Says so at once, the call in flight returns by itself.
  Future<void> stop() async {
    if (state is! DpiProbeRunning) return;
    _generation++;
    state = const DpiProbeCancelled();
    if (_run case final DpiProbeRun run) {
      await ref.read(dpiProbeChannelProvider).end(run);
    }
  }

  void forget() => state = const _DpiProbeIdle();

  /// An unreachable name, or one never reached by the budget, counts for and
  /// against no set.
  static DpiProbeScore _score(
    int index,
    DpiStrategy strategy,
    List<_Name> names,
    int millis,
    int control,
  ) {
    var namesPassed = 0;
    var succeeded = 0;
    var tried = 0;
    var proven = 0;
    var confirmed = 0;
    for (final name in names) {
      switch (name.reach) {
        case _Reach.open:
          final whole = name.controlAnswered == name.controlTried;
          succeeded += name.controlAnswered;
          tried += index == control ? name.controlTried : name.controlAnswered;
          if (whole) namesPassed++;
        case _Reach.blocked when index == control:
          tried += name.rounds;
        case _Reach.blocked:
          final answered = name.answered[index];
          final failed = name.failed[index];
          succeeded += answered;
          proven += answered;
          tried += failed > 0
              ? (name.rounds > answered + failed
                    ? name.rounds
                    : answered + failed)
              : answered;
          if (failed == 0 && answered > 1) {
            namesPassed++;
            confirmed++;
          }
        case _Reach.unknown || _Reach.unreachable:
      }
    }
    return DpiProbeScore(
      strategy: strategy,
      cost: index,
      namesPassed: namesPassed,
      succeeded: succeeded,
      tried: tried,
      elapsed: Duration(milliseconds: proven == 0 ? 0 : millis ~/ proven),
      proven: proven,
      confirmed: confirmed,
    );
  }

  static List<DpiProbeScore> _rank(List<DpiProbeScore> scores) =>
      [...scores]..sort(
        (a, b) => switch (b.namesPassed.compareTo(a.namesPassed)) {
          0 => switch (b.succeeded.compareTo(a.succeeded)) {
            0 => a.cost.compareTo(b.cost),
            final order => order,
          },
          final order => order,
        },
      );
}
