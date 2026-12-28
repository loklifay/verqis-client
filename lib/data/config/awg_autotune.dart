import 'dart:math';

import 'package:meta/meta.dart';

import '../../domain/protocol/vpn_protocol.dart';
import 'awg_generator.dart';
import 'awg_mimicry.dart';
import 'awg_overhead.dart';
import 'config_keys.dart';
import 'json_read.dart';

/// The mimicry floor is an admission condition, not a criterion: nothing here
/// measures hiding, so without it a run picks the cheapest, plainest set.
@immutable
final class TuningCriteria {
  const TuningCriteria({
    this.minVersion = AwgVersion.v3,
    this.requireSignature = true,
    this.holdWindow = defaultHold,
  });

  static const Duration defaultHold = Duration(minutes: 1);

  static const List<Duration> holdChoices = <Duration>[
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 3),
    Duration(minutes: 10),
  ];

  final AwgVersion minVersion;

  /// Signature packets are the part that imitates another protocol outright.
  final bool requireSignature;

  final Duration holdWindow;

  TuningCriteria copyWith({
    AwgVersion? minVersion,
    bool? requireSignature,
    Duration? holdWindow,
  }) => TuningCriteria(
    minVersion: minVersion ?? this.minVersion,
    requireSignature: requireSignature ?? this.requireSignature,
    holdWindow: holdWindow ?? this.holdWindow,
  );

  bool admits(Map<String, Object?> settings) {
    final version = awgVersionOf(settings);
    if (version == null || !(version >= minVersion)) return false;
    return !requireSignature || carriesSignature(settings);
  }

  String encode() => <String>[
    minVersion.wireName,
    '$requireSignature',
    '${holdWindow.inSeconds}',
  ].join('|');

  /// Anything unreadable falls back to the defaults as a whole.
  static TuningCriteria decode(String? stored) {
    if (stored == null) return const TuningCriteria();
    final parts = stored.split('|');
    if (parts.length != 3) return const TuningCriteria();
    final seconds = int.tryParse(parts[2]);
    if (seconds == null || seconds <= 0) return const TuningCriteria();
    return TuningCriteria(
      minVersion: AwgVersion.fromWireName(parts[0]),
      requireSignature: parts[1] != 'false',
      holdWindow: Duration(seconds: seconds),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TuningCriteria &&
      other.minVersion == minVersion &&
      other.requireSignature == requireSignature &&
      other.holdWindow == holdWindow;

  @override
  int get hashCode => Object.hash(minVersion, requireSignature, holdWindow);
}

bool carriesSignature(Map<String, Object?> settings) => const [
  ConfigKeys.specialJunk1,
  ConfigKeys.specialJunk2,
  ConfigKeys.specialJunk3,
  ConfigKeys.specialJunk4,
  ConfigKeys.specialJunk5,
].any((key) => (readString(settings, key) ?? '').trim().isNotEmpty);

enum CandidateKind {
  /// The running set. It wins a tie.
  current,
  preset,
  junkCount,
  junkSize,
  padding,
  timings,
  mimicry,
}

@immutable
final class TuningCandidate {
  const TuningCandidate({
    required this.settings,
    required this.kind,
    this.preset,
    this.detail,
  });

  final Map<String, Object?> settings;
  final CandidateKind kind;

  final AwgPreset? preset;

  /// As the screen shows it: `Jc = 9`, a profile name, a range.
  final String? detail;

  AwgOverhead get overhead => awgObfuscationOverhead(settings);
}

/// [speeds] holds several samples for finalists: one sample of a noisy channel
/// is noise.
@immutable
final class CandidateMeasurement {
  const CandidateMeasurement({
    required this.overhead,
    this.rise,
    this.held = false,
    this.speeds = const <double>[],
  });

  /// Null when there never was a handshake.
  final Duration? rise;

  /// Held the whole window without handshaking again.
  final bool held;

  /// Mbit/s, one entry per run.
  final List<double> speeds;

  final AwgOverhead overhead;

  bool get rose => rise != null;

  /// The median, not the best: the best run is when the channel happened to be
  /// free.
  double? get speed {
    if (speeds.isEmpty) return null;
    final sorted = [...speeds]..sort();
    return sorted[sorted.length ~/ 2];
  }

  double? get slowest => speeds.isEmpty ? null : speeds.reduce(min);

  double? get fastest => speeds.isEmpty ? null : speeds.reduce(max);

  CandidateMeasurement withSpeed(double sample) => CandidateMeasurement(
    overhead: overhead,
    rise: rise,
    held: held,
    speeds: <double>[...speeds, sample],
  );
}

const int _presetRunCount = 5;

const int repeatedRunCount = 2;

/// An upper bound: candidates equal to the winner are dropped unmeasured.
int _descentRunCount({required bool withSignature}) =>
    2 + 3 + 3 + 2 + (withSignature ? 2 : 0);

/// An upper bound: how many generated sets repeat the winner is unknown.
int plannedRunCount(TuningCriteria criteria) =>
    _presetRunCount +
    _descentRunCount(withSignature: criteria.requireSignature) +
    repeatedRunCount;

const Duration speedWindow = Duration(seconds: 10);

/// Session, rewrite and teardown per candidate. An unmeasured estimate that
/// must stay within a factor of two.
const Duration _perCandidateOverhead = Duration(seconds: 25);

/// Uses the full rise window: a candidate that never comes up spends all of it.
Duration estimateTuningTime({
  required int runs,
  required Duration hold,
  required Duration riseWindow,
}) => (riseWindow + hold + speedWindow + _perCandidateOverhead) * runs;

const Duration _riseTolerance = Duration(seconds: 2);

/// A share of the faster speed.
const double _speedTolerance = 0.1;

/// Negative when [a] is better. Lexicographic rather than a weighted sum, so
/// nothing is silently traded: rose, held, rise, speed, then counted overhead.
int compareMeasurements(CandidateMeasurement a, CandidateMeasurement b) {
  final (riseA, riseB) = (a.rise, b.rise);
  if (riseA == null || riseB == null) {
    return riseA == riseB ? 0 : (riseA != null ? -1 : 1);
  }
  if (a.held != b.held) return a.held ? -1 : 1;

  final riseGap = riseA - riseB;
  if (riseGap.abs() > _riseTolerance) return riseGap.isNegative ? -1 : 1;

  final speedOrder = _compareSpeeds(a, b);
  if (speedOrder != 0) return speedOrder;

  return a.overhead.compareTo(b.overhead);
}

/// Equal when the medians are within [_speedTolerance] or the repeated sample
/// ranges overlap, as they do on a wide channel.
int _compareSpeeds(CandidateMeasurement a, CandidateMeasurement b) {
  final fast = a.speed;
  final slow = b.speed;
  if (fast == null || slow == null) return 0;

  if (a.speeds.length > 1 && b.speeds.length > 1) {
    if ((a.slowest, a.fastest, b.slowest, b.fastest)
        case (
          final double slowestA,
          final double fastestA,
          final double slowestB,
          final double fastestB,
        )
        when slowestA <= fastestB && slowestB <= fastestA) {
      return 0;
    }
  }

  final gap = (fast - slow).abs();
  if (gap <= _speedTolerance * max(fast, slow)) return 0;
  return fast > slow ? -1 : 1;
}

@immutable
final class TuningResult {
  const TuningResult({required this.candidate, required this.measurement});

  final TuningCandidate candidate;
  final CandidateMeasurement measurement;
}

enum TuningRefusal {
  noneRose,

  /// Naming one of two indistinguishable sets would report a coin toss.
  tooCloseToCall,

  currentIsBest,

  stopped,
}

@immutable
final class TuningOutcome {
  const TuningOutcome({this.winner, this.refusal});

  /// Null when [refusal] says why there is none.
  final TuningResult? winner;

  final TuningRefusal? refusal;

  bool get decided => winner != null;
}

/// The running set wins a tie: rolling the obfuscation costs every holder of a
/// config a new file.
TuningOutcome chooseWinner(List<TuningResult> results) {
  final ranked = [...results]
    ..sort((a, b) => compareMeasurements(a.measurement, b.measurement));
  if (ranked.isEmpty) {
    return const TuningOutcome(refusal: TuningRefusal.noneRose);
  }
  if (!ranked.first.measurement.rose) {
    return const TuningOutcome(refusal: TuningRefusal.noneRose);
  }

  final best = ranked.first;
  if (ranked.length > 1 &&
      compareMeasurements(best.measurement, ranked[1].measurement) == 0) {
    return const TuningOutcome(refusal: TuningRefusal.tooCloseToCall);
  }
  if (best.candidate.kind == CandidateKind.current) {
    return const TuningOutcome(refusal: TuningRefusal.currentIsBest);
  }
  return TuningOutcome(winner: best);
}

/// Presets are generated at the criteria floor rather than their own version,
/// so the comparison is of shape, not of which parameters were allowed.
Future<List<TuningCandidate>> planPresets({
  required Map<String, Object?> current,
  required TuningCriteria criteria,
  required DockerContainer container,
  Random? random,
}) async {
  final candidates = <TuningCandidate>[
    if (criteria.admits(current))
      TuningCandidate(settings: current, kind: CandidateKind.current),
  ];

  for (final preset in AwgPreset.values) {
    final settings = obfuscationFor(
      container,
      await generateAwgObfuscation(
        AwgGenerationRequest(
          preset: preset,
          version: criteria.minVersion,
          mimicry: criteria.requireSignature
              ? AwgMimicry.dnsQuery
              : AwgMimicry.none,
        ),
        random: random,
      ),
    );
    if (!criteria.admits(settings)) continue;
    candidates.add(
      TuningCandidate(
        settings: settings,
        kind: CandidateKind.preset,
        preset: preset,
      ),
    );
  }

  return candidates;
}

/// Each candidate moves one parameter of the winner, so a difference between
/// runs can be attributed.
Future<List<TuningCandidate>> planDescent({
  required Map<String, Object?> winner,
  required TuningCriteria criteria,
  required DockerContainer container,
  Random? random,
}) async {
  final allowed = containerObfuscationKeys(container);
  final candidates = <TuningCandidate>[];

  void offer(Map<String, Object?> changes, CandidateKind kind, String detail) {
    final settings = obfuscationFor(container, <String, Object?>{
      ...winner,
      for (final entry in changes.entries)
        if (allowed.contains(entry.key)) entry.key: entry.value,
    });
    if (!criteria.admits(settings)) return;
    if (_sameSet(settings, winner)) return;
    candidates.add(
      TuningCandidate(settings: settings, kind: kind, detail: detail),
    );
  }

  final junkCount = _numberOf(winner, ConfigKeys.junkPacketCount) ?? 4;
  for (final count in <int>{max(1, junkCount - 3), junkCount + 3}) {
    if (count == junkCount) continue;
    offer(
      <String, Object?>{ConfigKeys.junkPacketCount: '$count'},
      CandidateKind.junkCount,
      '${ConfigKeys.junkPacketCount} = $count',
    );
  }

  const List<(int, int)> junkSizes = [(8, 32), (16, 64), (40, 200)];
  for (final (low, high) in junkSizes) {
    offer(
      <String, Object?>{
        ConfigKeys.junkPacketMinSize: '$low',
        ConfigKeys.junkPacketMaxSize: '$high',
      },
      CandidateKind.junkSize,
      '$low–$high',
    );
  }

  for (final padding in const ['', '16-64', '32-128']) {
    offer(
      <String, Object?>{ConfigKeys.contentPaddingAddition: padding},
      CandidateKind.padding,
      padding.isEmpty ? '—' : padding,
    );
  }

  for (final preset in const [AwgPreset.balanced, AwgPreset.disguise]) {
    offer(awgTimingsOf(preset), CandidateKind.timings, preset.wireName);
  }

  if (criteria.requireSignature) {
    for (final profile in const [
      AwgMimicry.quicInitial,
      AwgMimicry.stunBinding,
    ]) {
      offer(
        buildSignaturePackets(profile, random: random),
        CandidateKind.mimicry,
        profile.wireName,
      );
    }
  }

  return candidates;
}

int? _numberOf(Map<String, Object?> settings, String key) {
  final value = (readString(settings, key) ?? '').trim();
  return value.isEmpty ? null : int.tryParse(value);
}

bool _sameSet(Map<String, Object?> a, Map<String, Object?> b) {
  for (final key in ConfigKeys.awgProtocolKeys) {
    if (readString(a, key) != readString(b, key)) return false;
  }
  return true;
}
