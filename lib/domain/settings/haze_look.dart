import 'package:meta/meta.dart';

/// How the haze behind the screens moves and glows, each from 0 to 1.
@immutable
final class HazeLook {
  const HazeLook({
    required this.speed,
    required this.swirl,
    required this.vividness,
    required this.pulse,
  });

  final double speed;

  /// How far the noise bends the colours into eddies.
  final double swirl;

  /// How much colour there is, and how saturated it is.
  final double vividness;

  /// How deep the slow breathing goes.
  final double pulse;

  /// The preset these numbers are, or [HazePreset.own] when none.
  HazePreset get preset => HazePreset.values.firstWhere(
    (preset) => preset.look == this,
    orElse: () => HazePreset.own,
  );

  HazeLook copyWith({
    double? speed,
    double? swirl,
    double? vividness,
    double? pulse,
  }) => HazeLook(
    speed: _unit(speed ?? this.speed),
    swirl: _unit(swirl ?? this.swirl),
    vividness: _unit(vividness ?? this.vividness),
    pulse: _unit(pulse ?? this.pulse),
  );

  @override
  bool operator ==(Object other) =>
      other is HazeLook &&
      other.speed == speed &&
      other.swirl == swirl &&
      other.vividness == vividness &&
      other.pulse == pulse;

  @override
  int get hashCode => Object.hash(speed, swirl, vividness, pulse);
}

double _unit(double value) => value.clamp(0.0, 1.0);

/// What a new installation wears.
const HazeLook liveHaze = HazeLook(
  speed: 0.4,
  swirl: 0.5,
  vividness: 0.4,
  pulse: 0.2,
);

/// The three hazes of the player this is modelled on, and whatever the
/// sliders made of them.
enum HazePreset {
  live(liveHaze),
  vivid(HazeLook(speed: 0.3, swirl: 0.35, vividness: 1, pulse: 0.25)),
  pulse(HazeLook(speed: 0.6, swirl: 0.9, vividness: 0.7, pulse: 0.8)),
  own(null);

  const HazePreset(this.look);

  /// Null for [own], which has no numbers of its own.
  final HazeLook? look;
}
