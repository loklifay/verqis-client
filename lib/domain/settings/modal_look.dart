import 'package:meta/meta.dart';

/// Where a modal stands and what it is made of.
enum ModalSkin {
  /// A card at the bottom edge, or at the end edge in a wide window.
  dock,

  /// Frosted over a blurred screen.
  glass,

  /// Opened under the row it was asked from, a dock where there is none.
  row,

  /// Centred, lit from the top by the accent.
  halo,
}

/// What colours a modal that is not about danger: danger is always red.
enum ModalToneSource { accent, meaning }

enum ModalScrim { light, normal, strong }

/// How a modal's answers stand: side by side, the action over the way out,
/// a strip of text along the bottom, or a cross beside one wide action.
enum ModalAnswerLayout { pair, stacked, bar, cross }

enum ModalCancelStyle { text, button }

enum ModalActionStyle { filled, soft }

enum GlassBlur { light, medium, strong }

enum GlassSurface { frosted, clear }

enum HaloGlow { quiet, bright }

/// What tints the halo's round badge: the accent, or the action's own tone.
enum HaloBadge { accent, action }

/// The choices of how modals look, each with the default a new installation
/// has.
@immutable
final class ModalLook {
  const ModalLook({
    this.skin = ModalSkin.dock,
    this.toneOnTop = true,
    this.toneSource = ModalToneSource.accent,
    this.scrim = ModalScrim.normal,
    this.titleIcon = true,
    this.answerLayout = ModalAnswerLayout.stacked,
    this.cancelStyle = ModalCancelStyle.text,
    this.actionStyle = ModalActionStyle.filled,
    this.actionIcon = true,
    this.holdDanger = true,
    this.dockFullWidth = false,
    this.dockToBottom = false,
    this.dockSubject = true,
    this.glassBlur = GlassBlur.medium,
    this.glassSurface = GlassSurface.frosted,
    this.rowLift = true,
    this.haloGlow = HaloGlow.bright,
    this.haloBadge = HaloBadge.action,
  });

  final ModalSkin skin;
  final bool toneOnTop;
  final ModalToneSource toneSource;
  final ModalScrim scrim;
  final bool titleIcon;
  final ModalAnswerLayout answerLayout;
  final ModalCancelStyle cancelStyle;
  final ModalActionStyle actionStyle;

  /// The dialog's icon on its action as well as by its title.
  final bool actionIcon;

  /// What cannot be undone is confirmed by holding, not a press. A bar of text
  /// has nothing to hold.
  final bool holdDanger;

  /// A phone's dock dialog spans the screen rather than standing in from it.
  final bool dockFullWidth;

  /// A phone's dock dialog sits on the bottom edge, square there.
  final bool dockToBottom;

  /// What the modal is about, under its title, where the caller names it.
  final bool dockSubject;

  final GlassBlur glassBlur;
  final GlassSurface glassSurface;

  /// The row the modal opened from stays undimmed above the scrim.
  final bool rowLift;

  final HaloGlow haloGlow;
  final HaloBadge haloBadge;

  ModalLook copyWith({
    ModalSkin? skin,
    bool? toneOnTop,
    ModalToneSource? toneSource,
    ModalScrim? scrim,
    bool? titleIcon,
    ModalAnswerLayout? answerLayout,
    ModalCancelStyle? cancelStyle,
    ModalActionStyle? actionStyle,
    bool? actionIcon,
    bool? holdDanger,
    bool? dockFullWidth,
    bool? dockToBottom,
    bool? dockSubject,
    GlassBlur? glassBlur,
    GlassSurface? glassSurface,
    bool? rowLift,
    HaloGlow? haloGlow,
    HaloBadge? haloBadge,
  }) => ModalLook(
    skin: skin ?? this.skin,
    toneOnTop: toneOnTop ?? this.toneOnTop,
    toneSource: toneSource ?? this.toneSource,
    scrim: scrim ?? this.scrim,
    titleIcon: titleIcon ?? this.titleIcon,
    answerLayout: answerLayout ?? this.answerLayout,
    cancelStyle: cancelStyle ?? this.cancelStyle,
    actionStyle: actionStyle ?? this.actionStyle,
    actionIcon: actionIcon ?? this.actionIcon,
    holdDanger: holdDanger ?? this.holdDanger,
    dockFullWidth: dockFullWidth ?? this.dockFullWidth,
    dockToBottom: dockToBottom ?? this.dockToBottom,
    dockSubject: dockSubject ?? this.dockSubject,
    glassBlur: glassBlur ?? this.glassBlur,
    glassSurface: glassSurface ?? this.glassSurface,
    rowLift: rowLift ?? this.rowLift,
    haloGlow: haloGlow ?? this.haloGlow,
    haloBadge: haloBadge ?? this.haloBadge,
  );

  @override
  bool operator ==(Object other) =>
      other is ModalLook &&
      other.skin == skin &&
      other.toneOnTop == toneOnTop &&
      other.toneSource == toneSource &&
      other.scrim == scrim &&
      other.titleIcon == titleIcon &&
      other.answerLayout == answerLayout &&
      other.cancelStyle == cancelStyle &&
      other.actionStyle == actionStyle &&
      other.actionIcon == actionIcon &&
      other.holdDanger == holdDanger &&
      other.dockFullWidth == dockFullWidth &&
      other.dockToBottom == dockToBottom &&
      other.dockSubject == dockSubject &&
      other.glassBlur == glassBlur &&
      other.glassSurface == glassSurface &&
      other.rowLift == rowLift &&
      other.haloGlow == haloGlow &&
      other.haloBadge == haloBadge;

  @override
  int get hashCode => Object.hashAll([
    skin,
    toneOnTop,
    toneSource,
    scrim,
    titleIcon,
    answerLayout,
    cancelStyle,
    actionStyle,
    actionIcon,
    holdDanger,
    dockFullWidth,
    dockToBottom,
    dockSubject,
    glassBlur,
    glassSurface,
    rowLift,
    haloGlow,
    haloBadge,
  ]);
}
