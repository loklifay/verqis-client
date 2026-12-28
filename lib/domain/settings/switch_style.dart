import 'package:meta/meta.dart';

/// A named [SwitchLook], or the user's own.
enum SwitchSkin {
  /// A plate on a sunken track carrying ○ or |.
  rocker,

  /// A round thumb on a rounded track.
  round,

  /// The round thumb carrying ✕ or ✓.
  marked,

  /// A thin track under a larger thumb.
  thread,

  /// Two cells, O and I, the chosen one filled.
  segments,

  /// No fill: the outline and the thumb turn the accent.
  outline,

  /// O or I on the free side of the track.
  labelled,

  /// The look as the user set it.
  custom;

  /// Null for [custom].
  SwitchLook? get preset => switch (this) {
    rocker => SwitchLook.rockerPreset,
    round => SwitchLook.roundPreset,
    marked => SwitchLook.markedPreset,
    thread => SwitchLook.threadPreset,
    segments => SwitchLook.segmentsPreset,
    outline => SwitchLook.outlinePreset,
    labelled => SwitchLook.labelledPreset,
    custom => null,
  };
}

/// A rounded rectangle at the theme's small radius, or a pill.
enum SwitchShape { round, rect }

/// A track the thumb sits in, or a thin one it overhangs.
enum SwitchTrack { regular, thin }

enum SwitchMarks {
  none,

  /// ○ or | on the thumb.
  ringBar,

  /// ✕ or ✓ on the thumb.
  crossCheck,

  /// O and I on the track itself.
  track,
}

/// A thumb of its own size, or one as wide as half the track.
enum SwitchThumb { knob, half }

/// How switches and the checkboxes beside them are drawn: one set of choices
/// that every skin fills in.
@immutable
final class SwitchLook {
  const SwitchLook({
    required this.shape,
    required this.track,
    required this.filled,
    required this.marks,
    required this.thumb,
    required this.glow,
  });

  static const SwitchLook rockerPreset = SwitchLook(
    shape: SwitchShape.rect,
    track: SwitchTrack.regular,
    filled: true,
    marks: SwitchMarks.ringBar,
    thumb: SwitchThumb.knob,
    glow: false,
  );

  static const SwitchLook roundPreset = SwitchLook(
    shape: SwitchShape.round,
    track: SwitchTrack.regular,
    filled: true,
    marks: SwitchMarks.none,
    thumb: SwitchThumb.knob,
    glow: false,
  );

  static const SwitchLook markedPreset = SwitchLook(
    shape: SwitchShape.round,
    track: SwitchTrack.regular,
    filled: true,
    marks: SwitchMarks.crossCheck,
    thumb: SwitchThumb.knob,
    glow: false,
  );

  static const SwitchLook threadPreset = SwitchLook(
    shape: SwitchShape.round,
    track: SwitchTrack.thin,
    filled: true,
    marks: SwitchMarks.none,
    thumb: SwitchThumb.knob,
    glow: false,
  );

  static const SwitchLook segmentsPreset = SwitchLook(
    shape: SwitchShape.rect,
    track: SwitchTrack.regular,
    filled: false,
    marks: SwitchMarks.track,
    thumb: SwitchThumb.half,
    glow: false,
  );

  static const SwitchLook outlinePreset = SwitchLook(
    shape: SwitchShape.round,
    track: SwitchTrack.regular,
    filled: false,
    marks: SwitchMarks.none,
    thumb: SwitchThumb.knob,
    glow: false,
  );

  static const SwitchLook labelledPreset = SwitchLook(
    shape: SwitchShape.round,
    track: SwitchTrack.regular,
    filled: true,
    marks: SwitchMarks.track,
    thumb: SwitchThumb.knob,
    glow: false,
  );

  final SwitchShape shape;
  final SwitchTrack track;

  /// The track takes the accent when on, not only its outline.
  final bool filled;

  final SwitchMarks marks;
  final SwitchThumb thumb;

  /// The switch that is on lights its surroundings, under the Glass theme
  /// alone: on a solid surface a glow reads as a smudge.
  final bool glow;

  bool get _thin => track == SwitchTrack.thin;

  /// A thin track has no room inside it: no fill to leave out, no marks and
  /// no half-width thumb. The choices stay stored and come back with the
  /// regular track.
  bool get drawsFillChoice => !_thin;

  /// A half-width thumb is a cell of two, and only O and I make two cells.
  bool get drawsThumbChoice => !_thin && marks == SwitchMarks.track;

  bool allows(SwitchMarks marks) => !(_thin && marks == SwitchMarks.track);

  /// What is drawn: the stored choices with the ones the others rule out
  /// falling back.
  SwitchLook get drawn {
    final drawnMarks = allows(marks) ? marks : SwitchMarks.none;
    return copyWith(
      filled: _thin || filled,
      marks: drawnMarks,
      thumb: !_thin && drawnMarks == SwitchMarks.track
          ? thumb
          : SwitchThumb.knob,
    );
  }

  SwitchLook copyWith({
    SwitchShape? shape,
    SwitchTrack? track,
    bool? filled,
    SwitchMarks? marks,
    SwitchThumb? thumb,
    bool? glow,
  }) => SwitchLook(
    shape: shape ?? this.shape,
    track: track ?? this.track,
    filled: filled ?? this.filled,
    marks: marks ?? this.marks,
    thumb: thumb ?? this.thumb,
    glow: glow ?? this.glow,
  );

  @override
  bool operator ==(Object other) =>
      other is SwitchLook &&
      other.shape == shape &&
      other.track == track &&
      other.filled == filled &&
      other.marks == marks &&
      other.thumb == thumb &&
      other.glow == glow;

  @override
  int get hashCode => Object.hash(shape, track, filled, marks, thumb, glow);
}

/// The skin worn and the user's own look, kept while a preset is worn so
/// that coming back to [SwitchSkin.custom] finds it.
@immutable
final class SwitchStyle {
  const SwitchStyle({
    this.skin = SwitchSkin.rocker,
    this.custom = SwitchLook.rockerPreset,
  });

  final SwitchSkin skin;
  final SwitchLook custom;

  SwitchLook get look => skin.preset ?? custom;

  /// A change to any choice makes the look the user's own.
  SwitchStyle edited(SwitchLook Function(SwitchLook) change) =>
      SwitchStyle(skin: SwitchSkin.custom, custom: change(look));

  @override
  bool operator ==(Object other) =>
      other is SwitchStyle && other.skin == skin && other.custom == custom;

  @override
  int get hashCode => Object.hash(skin, custom);
}
