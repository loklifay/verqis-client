import 'package:meta/meta.dart';

/// The bounds both platform engines refuse outside of. The largest is the
/// smallest MTU a tunnel is ever raised with.
const int minimumCoverSize = 64;
const int maximumCoverSize = 1280;

/// The floor keeps cover from turning into a flood.
const Duration minimumCoverPeriod = Duration(milliseconds: 50);
const Duration maximumCoverPeriod = Duration(seconds: 10);

const Duration minimumCoverQuiet = Duration(milliseconds: 250);
const Duration maximumCoverQuiet = Duration(minutes: 1);

/// Padding changes packets that exist, cover makes the ones that do not, hiding
/// idle silence and bursts.
enum CoverMode {
  /// The default: cover costs megabytes and battery, so somebody has to choose it.
  off('off'),

  /// Sends only while nothing else is: hides idle from working, cheap enough to
  /// leave running.
  quiet('quiet'),

  /// About twice the cost, the only mode that hides a burst.
  steady('steady');

  const CoverMode(this.wireName);

  final String wireName;

  static CoverMode? fromWireName(String name) {
    for (final mode in values) {
      if (mode.wireName == name) return mode;
    }
    return null;
  }
}

/// Whether anything inside the tunnel answers the cover of this session.
///
/// [silent] means cover is on with nothing to echo off, doing nothing.
enum CoverReach {
  /// Cover is off, the tunnel is down, or the targets are still being tried.
  unknown,
  answering,
  silent;

  static CoverReach fromCode(int code) => switch (code) {
    1 => CoverReach.answering,
    2 => CoverReach.silent,
    _ => CoverReach.unknown,
  };
}

/// What a session sends when it has nothing to send.
///
/// Bands, not numbers: an even stream of identical packets is itself a pattern.
@immutable
final class TrafficCover {
  const TrafficCover({
    this.mode = CoverMode.off,
    this.minSize = defaultMinSize,
    this.maxSize = defaultMaxSize,
    this.minPeriod = defaultMinPeriod,
    this.maxPeriod = defaultMaxPeriod,
    this.quietFor = defaultQuietFor,
  });

  static const TrafficCover off = TrafficCover();

  /// The ceiling stays under the smallest MTU a tunnel is raised with.
  static const int defaultMinSize = 128;
  static const int defaultMaxSize = 1024;

  /// Half a second on average: about eight megabytes an hour with the sizes above.
  static const Duration defaultMinPeriod = Duration(milliseconds: 150);
  static const Duration defaultMaxPeriod = Duration(milliseconds: 850);

  /// Longer than a gap inside a live connection, shorter than the silence after a
  /// page has loaded.
  static const Duration defaultQuietFor = Duration(seconds: 2);

  final CoverMode mode;
  final int minSize;
  final int maxSize;
  final Duration minPeriod;
  final Duration maxPeriod;
  final Duration quietFor;

  bool get isEnabled => mode != CoverMode.off;

  bool get isValid =>
      minSize >= minimumCoverSize &&
      maxSize <= maximumCoverSize &&
      maxSize >= minSize &&
      minPeriod >= minimumCoverPeriod &&
      maxPeriod <= maximumCoverPeriod &&
      maxPeriod >= minPeriod &&
      (mode != CoverMode.quiet ||
          (quietFor >= minimumCoverQuiet && quietFor <= maximumCoverQuiet));

  /// Both directions: an echo reply is the size of its request. For
  /// [CoverMode.quiet] it is the ceiling, paid only while the session is silent.
  int get bytesPerHour {
    if (!isEnabled || !isValid) return 0;
    final period = (minPeriod + maxPeriod) ~/ 2;
    if (period <= Duration.zero) return 0;
    final packets =
        const Duration(hours: 1).inMilliseconds ~/ period.inMilliseconds;
    return packets * ((minSize + maxSize) ~/ 2) * 2;
  }

  TrafficCover copyWith({
    CoverMode? mode,
    int? minSize,
    int? maxSize,
    Duration? minPeriod,
    Duration? maxPeriod,
    Duration? quietFor,
  }) => TrafficCover(
    mode: mode ?? this.mode,
    minSize: minSize ?? this.minSize,
    maxSize: maxSize ?? this.maxSize,
    minPeriod: minPeriod ?? this.minPeriod,
    maxPeriod: maxPeriod ?? this.maxPeriod,
    quietFor: quietFor ?? this.quietFor,
  );

  @override
  bool operator ==(Object other) =>
      other is TrafficCover &&
      other.mode == mode &&
      other.minSize == minSize &&
      other.maxSize == maxSize &&
      other.minPeriod == minPeriod &&
      other.maxPeriod == maxPeriod &&
      other.quietFor == quietFor;

  @override
  int get hashCode =>
      Object.hash(mode, minSize, maxSize, minPeriod, maxPeriod, quietFor);
}

/// Two numbers and a dash, null for anything else, one number included: a
/// single size at a single cadence hides the least.
({int from, int to})? parseCoverBand(String text) {
  final ends = text.split('-');
  if (ends.length != 2) return null;

  final from = int.tryParse(ends.first.trim());
  final to = int.tryParse(ends.last.trim());
  if (from == null || to == null || to < from) return null;
  return (from: from, to: to);
}
