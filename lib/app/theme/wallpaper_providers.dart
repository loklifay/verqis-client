import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/settings/preference_writes.dart';
import '../../data/storage/chosen_file_store.dart';
import '../../data/wallpaper/wallpaper_picture.dart';
import '../../domain/settings/haze_look.dart';
import 'theme_providers.dart';
import 'look_preferences.dart';

part 'wallpaper_providers.g.dart';

const String _wallpaperKey = 'appearance.wallpaper';
const String _wallpaperFadeKey = 'appearance.wallpaperFade';
const String _wallpaperBlurKey = 'appearance.wallpaperBlur';
const String _wallpaperFocusXKey = 'appearance.wallpaperFocusX';
const String _wallpaperFocusYKey = 'appearance.wallpaperFocusY';
const String _wallpaperKindKey = 'appearance.wallpaperKind';
const String _blobToneKey = 'appearance.blobTone';
const String _blobPatternKey = 'appearance.blobPattern';
const String _blobsMovingKey = 'appearance.blobsMoving';
const String _hazeSpeedKey = 'appearance.hazeSpeed';
const String _hazeSwirlKey = 'appearance.hazeSwirl';
const String _hazeVividnessKey = 'appearance.hazeVividness';
const String _hazePulseKey = 'appearance.hazePulse';

const Set<String> wallpaperPreferenceKeys = <String>{
  _wallpaperKey,
  _wallpaperFadeKey,
  _wallpaperBlurKey,
  _wallpaperFocusXKey,
  _wallpaperFocusYKey,
  _wallpaperKindKey,
  _blobToneKey,
  _blobPatternKey,
  _blobsMovingKey,
  _hazeSpeedKey,
  _hazeSwirlKey,
  _hazeVividnessKey,
  _hazePulseKey,
};

/// What stands behind the main screen, and behind every screen of a glass
/// theme. A stored picture outlives a switch to another kind.
enum WallpaperKind { none, picture, blobs, haze }

/// Shades are light on a dark theme and dark on a light one, a neutral
/// accent gives them too.
enum BlobTone { accent, shades }

const AppLogger _logger = AppLogger('appearance');

@Riverpod(keepAlive: true)
ChosenFileStore wallpaperStore(Ref ref) =>
    const SupportFileStore(wallpaperFileName);

/// The picture behind the main screen, null for none. Awaited before the
/// first frame, so the screen does not open bare and fill a moment later.
@Riverpod(keepAlive: true)
class WallpaperController extends _$WallpaperController {
  @override
  Future<Uint8List?> build() async {
    final chosen =
        ref.watch(lookPreferencesProvider).getBool(_wallpaperKey) ?? false;
    if (!chosen) return null;
    final picture = await ref.watch(wallpaperStoreProvider).read();
    if (picture == null) _logger.warning('The chosen wallpaper is gone');
    return picture;
  }

  Future<Result<void>> use(
    Uint8List source, {
    WallpaperFocus focus = WallpaperFocus.centre,
  }) async {
    final image = await decodeWallpaper(source);
    if (image == null) {
      return const Result.failure(FileFailure(FileFailureReason.notAPicture));
    }
    try {
      return await useImage(image, focus: focus);
    } finally {
      image.dispose();
    }
  }

  /// [image] stays the caller's. [focus] is a point of the picture once turned
  /// by [quarterTurns].
  Future<Result<void>> useImage(
    ui.Image image, {
    int quarterTurns = 0,
    WallpaperFocus focus = WallpaperFocus.centre,
  }) async {
    final picture = await wallpaperPicture(image, quarterTurns: quarterTurns);
    if (picture == null) {
      return const Result.failure(FileFailure(FileFailureReason.notAPicture));
    }
    if (await ref.read(wallpaperStoreProvider).write(picture) case Failure(
      :final failure,
    )) {
      return Result.failure(failure);
    }
    await ref.read(sharedPreferencesProvider).persistBool(_wallpaperKey, true);
    await ref.read(wallpaperFocusControllerProvider.notifier).select(focus);
    state = AsyncData(picture);
    await ref
        .read(wallpaperKindControllerProvider.notifier)
        .select(WallpaperKind.picture);
    return const Result.success(null);
  }

  /// The stored picture, decoded as [image], turned and anchored anew.
  /// A quarter turn of a PNG loses nothing, so turning again does not wear it.
  Future<Result<void>> reframe(
    ui.Image image, {
    required int quarterTurns,
    required WallpaperFocus focus,
  }) async {
    if (state.value == null) return const Result.success(null);
    if (quarterTurns % 4 == 0) {
      await ref.read(wallpaperFocusControllerProvider.notifier).select(focus);
      return const Result.success(null);
    }
    return useImage(image, quarterTurns: quarterTurns, focus: focus);
  }

  Future<void> clear() async {
    state = const AsyncData(null);
    final kind = ref.read(wallpaperKindControllerProvider.notifier);
    if (ref.read(wallpaperKindControllerProvider) == WallpaperKind.picture) {
      await kind.select(WallpaperKind.none);
    }
    await ref.read(sharedPreferencesProvider).forget(_wallpaperKey);
    await ref.read(wallpaperFocusControllerProvider.notifier).forget();
    await ref.read(wallpaperStoreProvider).delete();
  }
}

/// Percent of the theme's background laid over the picture. The floor keeps
/// the text readable whatever the picture.
@Riverpod(keepAlive: true)
class WallpaperFadeController extends _$WallpaperFadeController {
  static const int fallback = 70;

  static const int minimum = 40;
  static const int maximum = 90;

  @override
  int build() =>
      ref.watch(lookPreferencesProvider).getInt(_wallpaperFadeKey) ?? fallback;

  Future<void> select(int percent) async {
    final chosen = percent.clamp(minimum, maximum);
    if (state == chosen) return;
    state = chosen;
    await ref
        .read(sharedPreferencesProvider)
        .persistInt(_wallpaperFadeKey, chosen);
  }
}

@Riverpod(keepAlive: true)
class WallpaperBlurController extends _$WallpaperBlurController {
  @override
  bool build() =>
      ref.watch(lookPreferencesProvider).getBool(_wallpaperBlurKey) ?? false;

  Future<void> select(bool blurred) async {
    if (state == blurred) return;
    state = blurred;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(_wallpaperBlurKey, blurred);
  }
}

@Riverpod(keepAlive: true)
class WallpaperFocusController extends _$WallpaperFocusController {
  @override
  WallpaperFocus build() {
    final preferences = ref.watch(lookPreferencesProvider);
    double share(String key) =>
        (preferences.getDouble(key) ?? 0.5).clamp(0.0, 1.0);
    return WallpaperFocus(
      share(_wallpaperFocusXKey),
      share(_wallpaperFocusYKey),
    );
  }

  Future<void> select(WallpaperFocus focus) async {
    final chosen = WallpaperFocus(
      focus.x.clamp(0.0, 1.0),
      focus.y.clamp(0.0, 1.0),
    );
    if (state == chosen) return;
    state = chosen;
    final preferences = ref.read(sharedPreferencesProvider);
    await preferences.persistDouble(_wallpaperFocusXKey, chosen.x);
    await preferences.persistDouble(_wallpaperFocusYKey, chosen.y);
  }

  Future<void> forget() async {
    state = WallpaperFocus.centre;
    final preferences = ref.read(sharedPreferencesProvider);
    await preferences.forget(_wallpaperFocusXKey);
    await preferences.forget(_wallpaperFocusYKey);
  }
}

/// Before kinds, a stored picture was the wallpaper.
@Riverpod(keepAlive: true)
class WallpaperKindController extends _$WallpaperKindController {
  @override
  WallpaperKind build() {
    final preferences = ref.watch(lookPreferencesProvider);
    return preferences.named(
      WallpaperKind.values,
      _wallpaperKindKey,
      preferences.getBool(_wallpaperKey) ?? false
          ? WallpaperKind.picture
          : WallpaperKind.none,
    );
  }

  Future<void> select(WallpaperKind kind) async {
    if (state == kind) return;
    state = kind;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_wallpaperKindKey, kind.name);
  }
}

@Riverpod(keepAlive: true)
class BlobToneController extends _$BlobToneController {
  @override
  BlobTone build() => ref
      .watch(lookPreferencesProvider)
      .named(BlobTone.values, _blobToneKey, BlobTone.accent);

  Future<void> select(BlobTone tone) async {
    if (state == tone) return;
    state = tone;
    await ref
        .read(sharedPreferencesProvider)
        .persistString(_blobToneKey, tone.name);
  }
}

/// Which of the blob layouts is drawn, the first is the one shown until a
/// pattern is chosen.
@Riverpod(keepAlive: true)
class BlobPatternController extends _$BlobPatternController {
  static const int first = 1;
  static const int last = 10;

  @override
  int build() =>
      (ref.watch(lookPreferencesProvider).getInt(_blobPatternKey) ?? first)
          .clamp(first, last);

  Future<void> select(int pattern) async {
    final chosen = pattern.clamp(first, last);
    if (state == chosen) return;
    state = chosen;
    await ref
        .read(sharedPreferencesProvider)
        .persistInt(_blobPatternKey, chosen);
  }
}

@Riverpod(keepAlive: true)
class BlobsMovingController extends _$BlobsMovingController {
  @override
  bool build() =>
      ref.watch(lookPreferencesProvider).getBool(_blobsMovingKey) ?? false;

  Future<void> select(bool moving) async {
    if (state == moving) return;
    state = moving;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(_blobsMovingKey, moving);
  }
}

/// A new installation's haze is the live one.
@Riverpod(keepAlive: true)
class HazeLookController extends _$HazeLookController {
  static const HazeLook fallback = liveHaze;

  @override
  HazeLook build() {
    final preferences = ref.watch(lookPreferencesProvider);
    double read(String key, double initial) =>
        (preferences.getDouble(key) ?? initial).clamp(0.0, 1.0);
    return HazeLook(
      speed: read(_hazeSpeedKey, fallback.speed),
      swirl: read(_hazeSwirlKey, fallback.swirl),
      vividness: read(_hazeVividnessKey, fallback.vividness),
      pulse: read(_hazePulseKey, fallback.pulse),
    );
  }

  /// [HazePreset.own] keeps the numbers as they are.
  Future<void> usePreset(HazePreset preset) async {
    if (preset.look case final HazeLook look) await select(look);
  }

  /// Worn at once and kept by [keep], as a slider shows its value while it
  /// is held and writes it when let go.
  void preview(HazeLook look) => state = look;

  Future<void> keep() => _persist(state);

  Future<void> select(HazeLook look) async {
    if (state == look) return;
    state = look;
    await _persist(look);
  }

  Future<void> _persist(HazeLook look) async {
    final preferences = ref.read(sharedPreferencesProvider);
    await preferences.persistDouble(_hazeSpeedKey, look.speed);
    await preferences.persistDouble(_hazeSwirlKey, look.swirl);
    await preferences.persistDouble(_hazeVividnessKey, look.vividness);
    await preferences.persistDouble(_hazePulseKey, look.pulse);
  }
}

/// Null where the device's renderer refuses the shader, the haze then
/// drifts as blobs.
@Riverpod(keepAlive: true)
Future<ui.FragmentProgram?> hazeProgram(Ref ref) async {
  try {
    return await ui.FragmentProgram.fromAsset('shaders/haze.frag');
  } on Exception catch (error, stackTrace) {
    _logger.warning('The haze shader did not load', error, stackTrace);
    return null;
  }
}

/// When the tunnel last came up or went down, for the haze to flare at it.
@Riverpod(keepAlive: true)
class BackdropFlashController extends _$BackdropFlashController {
  @override
  DateTime? build() => null;

  void flash() => state = DateTime.now();
}

/// One clock for the moving backdrop of every screen, so a route opens on the
/// haze where it stands rather than from its start.
@Riverpod(keepAlive: true)
BackdropClock backdropClock(Ref ref) {
  final clock = BackdropClock();
  ref.onDispose(clock.dispose);
  return clock;
}

/// Moved by whichever backdrops tick, once a frame however many there are,
/// and heard at most [framesPerSecond] times a second.
class BackdropClock extends ChangeNotifier
    implements ValueListenable<({double phase, double glow})> {
  static const int framesPerSecond = 30;

  /// A breath of the haze, and how long a flare takes to fade.
  static const double _breathSeconds = 6;
  static const double _flareSeconds = 0.8;

  /// What a speed of 1 moves through the noise in a second, blobs drift at
  /// the live haze's pace.
  static const double _fastest = 0.25;
  static const double _slowest = 0.02;

  /// The clock stands while nothing ticks, it does not leap on return.
  static const Duration _longestStep = Duration(milliseconds: 100);

  ({double phase, double glow}) _value = (phase: 0, glow: 0);
  Duration? _frame;
  Duration _running = Duration.zero;
  Duration _heard = Duration.zero;
  double _phase = 0;

  @override
  ({double phase, double glow}) get value => _value;

  void advance(
    Duration frame, {
    required HazeLook? haze,
    required DateTime? flash,
  }) {
    final last = _frame;
    if (last == frame) return;
    _frame = frame;
    if (last == null || frame < last) return;
    final step = frame - last < _longestStep ? frame - last : _longestStep;
    _running += step;
    final speed = (haze ?? liveHaze).speed;
    _phase += _seconds(step) * (_slowest + (_fastest - _slowest) * speed);
    if (_running - _heard < const Duration(seconds: 1) ~/ framesPerSecond) {
      return;
    }
    _heard = _running;
    _value = (phase: _phase, glow: _glow(haze?.pulse ?? 0, flash));
    notifyListeners();
  }

  double _glow(double pulse, DateTime? flash) {
    final breath =
        pulse *
        (0.5 +
            0.5 * math.sin(2 * math.pi * _seconds(_running) / _breathSeconds));
    if (flash == null) return breath;
    final since = DateTime.now().difference(flash).inMilliseconds / 1000;
    if (since < 0 || since > 5 * _flareSeconds) return breath;
    return breath + math.exp(-since / _flareSeconds);
  }

  static double _seconds(Duration duration) =>
      duration.inMicroseconds / Duration.microsecondsPerSecond;
}

/// The picture behind the screens, null unless it is the chosen kind.
@Riverpod(keepAlive: true)
Uint8List? shownWallpaper(Ref ref) =>
    ref.watch(wallpaperKindControllerProvider) == WallpaperKind.picture
    ? ref.watch(wallpaperControllerProvider).value
    : null;
