import 'package:meta/meta.dart';

/// Measured, not chosen: the cost of an AmneziaWG handshake depends on server
/// parameters. The slowest recent time to the first answer times [margin],
/// clamped to the tunnel's own timers.
@immutable
final class HandshakeThreshold {
  const HandshakeThreshold([this.rises = const <Duration>[]]);

  /// Newest first, older ones fall off so one bad night is not remembered.
  final List<Duration> rises;

  static const int keptRises = 8;

  /// Four initiations of five-second `RekeyTimeout`. Anything shorter gives up
  /// on a merely lossy link.
  static const Duration floor = Duration(seconds: 20);

  /// `RekeyAttemptTime`, past which the tunnel stops sending initiations.
  static const Duration ceiling = Duration(seconds: 90);

  static const int margin = 3;

  Duration get value {
    if (rises.isEmpty) return floor;
    final slowest = rises.reduce((a, b) => a > b ? a : b) * margin;
    if (slowest < floor) return floor;
    if (slowest > ceiling) return ceiling;
    return slowest;
  }

  /// A non-positive rise means the clock, not the handshake, and is dropped.
  HandshakeThreshold withRise(Duration rise) {
    if (rise <= Duration.zero) return this;
    return HandshakeThreshold(<Duration>[rise, ...rises.take(keptRises - 1)]);
  }

  List<String> encode() => <String>[
    for (final rise in rises) '${rise.inMilliseconds}',
  ];

  /// Anything but a positive number of milliseconds is dropped.
  static HandshakeThreshold decode(List<String>? stored) {
    if (stored == null) return const HandshakeThreshold();
    return HandshakeThreshold(<Duration>[
      for (final entry in stored.take(keptRises))
        if (int.tryParse(entry) case final int milliseconds
            when milliseconds > 0)
          Duration(milliseconds: milliseconds),
    ]);
  }
}
