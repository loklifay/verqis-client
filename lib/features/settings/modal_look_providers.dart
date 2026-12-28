import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/settings/modal_look.dart';
import '../../app/theme/look_preferences.dart';

part 'modal_look_providers.g.dart';

const String _skinKey = 'modals.skin';
const String _toneOnTopKey = 'modals.toneOnTop';
const String _toneSourceKey = 'modals.toneSource';
const String _scrimKey = 'modals.scrim';
const String _titleIconKey = 'modals.titleIcon';
const String _answerLayoutKey = 'modals.answers.layout';
const String _cancelStyleKey = 'modals.answers.cancel';
const String _actionStyleKey = 'modals.answers.action';
const String _actionIconKey = 'modals.answers.icon';
const String _holdDangerKey = 'modals.answers.hold';
const String _dockFullWidthKey = 'modals.dock.fullWidth';
const String _dockToBottomKey = 'modals.dock.toBottom';
const String _dockSubjectKey = 'modals.dock.subject';
const String _glassBlurKey = 'modals.glass.blur';
const String _glassSurfaceKey = 'modals.glass.surface';
const String _rowLiftKey = 'modals.row.lift';
const String _haloGlowKey = 'modals.halo.glow';
const String _haloBadgeKey = 'modals.halo.badge';

/// Chosen on the modals' settings screen, so a reset of the settings takes
/// them.
const Set<String> modalLookPreferenceKeys = <String>{
  _skinKey,
  _toneOnTopKey,
  _toneSourceKey,
  _scrimKey,
  _titleIconKey,
  _answerLayoutKey,
  _cancelStyleKey,
  _actionStyleKey,
  _actionIconKey,
  _holdDangerKey,
  _dockFullWidthKey,
  _dockToBottomKey,
  _dockSubjectKey,
  _glassBlurKey,
  _glassSurfaceKey,
  _rowLiftKey,
  _haloGlowKey,
  _haloBadgeKey,
};

@Riverpod(keepAlive: true)
class ModalLookController extends _$ModalLookController {
  @override
  ModalLook build() {
    final preferences = ref.watch(lookPreferencesProvider);
    const defaults = ModalLook();
    final named = preferences.named;
    bool flag(String key, bool fallback) =>
        preferences.getBool(key) ?? fallback;

    return ModalLook(
      skin: named(ModalSkin.values, _skinKey, defaults.skin),
      toneOnTop: flag(_toneOnTopKey, defaults.toneOnTop),
      toneSource: named(
        ModalToneSource.values,
        _toneSourceKey,
        defaults.toneSource,
      ),
      scrim: named(ModalScrim.values, _scrimKey, defaults.scrim),
      titleIcon: flag(_titleIconKey, defaults.titleIcon),
      answerLayout: named(
        ModalAnswerLayout.values,
        _answerLayoutKey,
        defaults.answerLayout,
      ),
      cancelStyle: named(
        ModalCancelStyle.values,
        _cancelStyleKey,
        defaults.cancelStyle,
      ),
      actionStyle: named(
        ModalActionStyle.values,
        _actionStyleKey,
        defaults.actionStyle,
      ),
      actionIcon: flag(_actionIconKey, defaults.actionIcon),
      holdDanger: flag(_holdDangerKey, defaults.holdDanger),
      dockFullWidth: flag(_dockFullWidthKey, defaults.dockFullWidth),
      dockToBottom: flag(_dockToBottomKey, defaults.dockToBottom),
      dockSubject: flag(_dockSubjectKey, defaults.dockSubject),
      glassBlur: named(GlassBlur.values, _glassBlurKey, defaults.glassBlur),
      glassSurface: named(
        GlassSurface.values,
        _glassSurfaceKey,
        defaults.glassSurface,
      ),
      rowLift: flag(_rowLiftKey, defaults.rowLift),
      haloGlow: named(HaloGlow.values, _haloGlowKey, defaults.haloGlow),
      haloBadge: named(HaloBadge.values, _haloBadgeKey, defaults.haloBadge),
    );
  }

  Future<void> setSkin(ModalSkin skin) {
    state = state.copyWith(skin: skin);
    return _name(_skinKey, skin);
  }

  Future<void> setToneOnTop(bool on) {
    state = state.copyWith(toneOnTop: on);
    return _flag(_toneOnTopKey, on);
  }

  Future<void> setToneSource(ModalToneSource source) {
    state = state.copyWith(toneSource: source);
    return _name(_toneSourceKey, source);
  }

  Future<void> setScrim(ModalScrim scrim) {
    state = state.copyWith(scrim: scrim);
    return _name(_scrimKey, scrim);
  }

  Future<void> setTitleIcon(bool on) {
    state = state.copyWith(titleIcon: on);
    return _flag(_titleIconKey, on);
  }

  Future<void> setAnswerLayout(ModalAnswerLayout layout) {
    state = state.copyWith(answerLayout: layout);
    return _name(_answerLayoutKey, layout);
  }

  Future<void> setCancelStyle(ModalCancelStyle style) {
    state = state.copyWith(cancelStyle: style);
    return _name(_cancelStyleKey, style);
  }

  Future<void> setActionStyle(ModalActionStyle style) {
    state = state.copyWith(actionStyle: style);
    return _name(_actionStyleKey, style);
  }

  Future<void> setActionIcon(bool on) {
    state = state.copyWith(actionIcon: on);
    return _flag(_actionIconKey, on);
  }

  Future<void> setHoldDanger(bool on) {
    state = state.copyWith(holdDanger: on);
    return _flag(_holdDangerKey, on);
  }

  Future<void> setDockFullWidth(bool on) {
    state = state.copyWith(dockFullWidth: on);
    return _flag(_dockFullWidthKey, on);
  }

  Future<void> setDockToBottom(bool on) {
    state = state.copyWith(dockToBottom: on);
    return _flag(_dockToBottomKey, on);
  }

  Future<void> setDockSubject(bool on) {
    state = state.copyWith(dockSubject: on);
    return _flag(_dockSubjectKey, on);
  }

  Future<void> setGlassBlur(GlassBlur blur) {
    state = state.copyWith(glassBlur: blur);
    return _name(_glassBlurKey, blur);
  }

  Future<void> setGlassSurface(GlassSurface surface) {
    state = state.copyWith(glassSurface: surface);
    return _name(_glassSurfaceKey, surface);
  }

  Future<void> setRowLift(bool on) {
    state = state.copyWith(rowLift: on);
    return _flag(_rowLiftKey, on);
  }

  Future<void> setHaloGlow(HaloGlow glow) {
    state = state.copyWith(haloGlow: glow);
    return _name(_haloGlowKey, glow);
  }

  Future<void> setHaloBadge(HaloBadge badge) {
    state = state.copyWith(haloBadge: badge);
    return _name(_haloBadgeKey, badge);
  }

  Future<void> _name(String key, Enum value) =>
      ref.read(sharedPreferencesProvider).persistString(key, value.name);

  Future<void> _flag(String key, bool value) =>
      ref.read(sharedPreferencesProvider).persistBool(key, value);
}
