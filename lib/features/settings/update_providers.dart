import 'dart:async';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../app/version.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/update/update_installer.dart';
import '../../data/update/update_key.dart';
import '../../data/update/update_source.dart';
import '../../domain/update/release_version.dart';
import '../../domain/update/retraction.dart';
import '../../domain/update/update_release.dart';
import '../../data/settings/preference_writes.dart';

part 'update_providers.g.dart';

const String updateAutoCheckKey = 'update.autoCheck';
const String updateCheckedAtKey = 'update.checkedAt';

/// So the next start can tell whether the installed release arrived.
const String updatePendingKey = 'update.pending';

/// The latest signing time of a manifest seen, in milliseconds. An older one
/// served afterwards is an old release passed off as the latest.
const String _updateSignedSeenKey = 'update.signedSeen';

/// `<version> <reason>` of the running release, which only a later manifest
/// clears: a network that hides GitHub must not hide the withdrawal too.
const String _updateRetractedKey = 'update.retracted';

const Set<String> updatePreferenceKeys = <String>{
  updateAutoCheckKey,
  updateCheckedAtKey,
  updatePendingKey,
  _updateSignedSeenKey,
  _updateRetractedKey,
};

const Duration _updateCheckEvery = Duration(days: 1);

const Duration updateCheckTick = Duration(hours: 1);

/// Null without a repository or release key, and in every test.
@Riverpod(keepAlive: true)
UpdateSource? updateSource(Ref ref) => null;

/// Null where nothing ticks.
@Riverpod(keepAlive: true)
Duration? updateCheckTickInterval(Ref ref) => null;

@Riverpod(keepAlive: true)
UpdateInstaller? updateInstaller(Ref ref) {
  if (Platform.isAndroid) return AndroidUpdateInstaller();
  if (Platform.isWindows) {
    return WindowsUpdateInstaller(ref.watch(serviceClientProvider));
  }
  return null;
}

/// Null in a build that does not say where its releases are.
@Riverpod(keepAlive: true)
Uri? releasesPage(Ref ref) =>
    updateRepository.isEmpty ? null : latestReleasePage;

@Riverpod(keepAlive: true)
bool updatesSupported(Ref ref) =>
    ref.watch(updateSourceProvider) != null &&
    ref.watch(updateInstallerProvider) != null;

@Riverpod(keepAlive: true)
class UpdateAutoCheckController extends _$UpdateAutoCheckController {
  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).getBool(updateAutoCheckKey) ?? true;

  Future<void> set({required bool enabled}) async {
    if (state == enabled) return;
    state = enabled;
    await ref
        .read(sharedPreferencesProvider)
        .persistBool(updateAutoCheckKey, enabled);
  }
}

/// Why the running release was withdrawn, null while it stands.
@Riverpod(keepAlive: true)
class RetractionController extends _$RetractionController {
  @override
  RetractionReason? build() {
    final stored = ref
        .watch(sharedPreferencesProvider)
        .getString(_updateRetractedKey);
    return switch (stored?.split(' ')) {
      [final version, final reason]
          when ReleaseVersion.parse(version) == _runningRelease =>
        RetractionReason.parse(reason),
      _ => null,
    };
  }

  Future<void> learn(UpdateRelease latest) async {
    final reason = latest.retracted[_runningRelease];
    if (reason == state) return;
    state = reason;
    final preferences = ref.read(sharedPreferencesProvider);
    if (reason == null) {
      await preferences.forget(_updateRetractedKey);
    } else {
      await preferences.persistString(
        _updateRetractedKey,
        '$_runningRelease ${reason.name}',
      );
    }
  }
}

ReleaseVersion get _runningRelease =>
    ReleaseVersion.parse(appRelease) ?? const ReleaseVersion(0, 0, 0, 0);

sealed class UpdateState {
  const UpdateState();

  /// The release a found update, its download or a failed install carry.
  UpdateRelease? get offered => switch (this) {
    UpdateAvailable(:final release) => release,
    UpdateInstalling(:final release) => release,
    UpdateFailed(release: final release?) => release,
    _ => null,
  };
}

final class UpdateIdle extends UpdateState {
  const UpdateIdle();
}

final class UpdateChecking extends UpdateState {
  const UpdateChecking();
}

/// A newer release is found, and the installer cannot tell yet whether it fits
/// this machine.
final class UpdateAwaiting extends UpdateState {
  const UpdateAwaiting();
}

final class UpdateCurrent extends UpdateState {
  const UpdateCurrent();
}

@immutable
final class UpdateAvailable extends UpdateState {
  const UpdateAvailable(this.release);

  final UpdateRelease release;
}

@immutable
final class UpdateInstalling extends UpdateState {
  const UpdateInstalling(this.release, {this.received = 0, this.total = 0});

  final UpdateRelease release;
  final int received;
  final int total;
}

/// On Windows the installer closes the window, the service raises the new one.
@immutable
final class UpdateHandedOver extends UpdateState {
  const UpdateHandedOver(this.release);

  final UpdateRelease release;
}

@immutable
final class UpdateFailed extends UpdateState {
  const UpdateFailed(this.failure, {this.release});

  final AppFailure failure;

  /// So trying again needs no second look for it.
  final UpdateRelease? release;
}

@Riverpod(keepAlive: true)
class UpdateController extends _$UpdateController {
  Timer? _timer;

  /// A look under way, which a release waiting for the installer is not.
  bool _looking = false;

  /// The newest release found, until the installer can tell of it.
  UpdateRelease? _awaiting;
  StreamSubscription<void>? _learning;

  Map<ReleaseVersion, RetractionReason> _withdrawn = const {};

  @override
  UpdateState build() {
    ref.onDispose(() {
      _timer?.cancel();
      unawaited(_learning?.cancel());
    });
    return const UpdateIdle();
  }

  /// Called once, from the root. Null when there is nothing to say, else the
  /// release promised last time and whether it is the one running.
  ({ReleaseVersion promised, bool arrived})? start() {
    final every = ref.read(updateCheckTickIntervalProvider);
    _timer?.cancel();
    _timer = every == null
        ? null
        : Timer.periodic(every, (_) => unawaited(_checkIfDue()));
    unawaited(_checkIfDue());
    return _settlePending();
  }

  /// The withdrawal is looked for even with the switch off and with no
  /// installer: the switch silences offers, not warnings.
  Future<void> _checkIfDue() async {
    if (ref.read(updateSourceProvider) == null) return;
    final checkedAt = ref
        .read(sharedPreferencesProvider)
        .getInt(updateCheckedAtKey);
    final due =
        checkedAt == null ||
        DateTime.now().difference(
              DateTime.fromMillisecondsSinceEpoch(checkedAt),
            ) >=
            _updateCheckEvery;
    if (!due) return;
    if (ref.read(updatesSupportedProvider) &&
        ref.read(updateAutoCheckControllerProvider)) {
      await check();
    } else {
      await _latest();
    }
  }

  Future<void> check() async {
    final installer = ref.read(updateInstallerProvider);
    if (ref.read(updateSourceProvider) == null || installer == null) return;
    if (_looking || state is UpdateInstalling) return;
    _looking = true;
    final awaited = _awaiting;
    final offered = state.offered;
    _stopWaiting();
    state = const UpdateChecking();
    try {
      final found = await _latest();
      if (found == null) return;
      state = switch (found) {
        // A release found by an earlier look outlives a failed one.
        Failure() when awaited != null => _judged(awaited, installer),
        Failure(:final failure) => UpdateFailed(
          failure,
          release: _unlessWithdrawn(offered),
        ),
        Success(value: final release?)
            when release.version.isNewerThan(_running) =>
          _judged(release, installer),
        Success() => const UpdateCurrent(),
      };
    } finally {
      _looking = false;
    }
  }

  void _stopWaiting() {
    unawaited(_learning?.cancel());
    _learning = null;
    _awaiting = null;
  }

  /// The latest release past the stale check, with what it says of this one
  /// learned. Null once the controller is gone.
  Future<Result<UpdateRelease?>?> _latest() async {
    final source = ref.read(updateSourceProvider);
    if (source == null) return null;
    final found = await source.latest();
    if (!ref.mounted) return null;
    final preferences = ref.read(sharedPreferencesProvider);
    await preferences.persistInt(
      updateCheckedAtKey,
      DateTime.now().millisecondsSinceEpoch,
    );
    if (!ref.mounted) return null;
    if (found case Success(value: final release?)) {
      final seen = preferences.getInt(_updateSignedSeenKey);
      final signed = release.signed.millisecondsSinceEpoch;
      if (seen != null && signed < seen) {
        return const Result.failure(UpdateFailure(UpdateFailureReason.stale));
      }
      if (seen == null || signed > seen) {
        await preferences.persistInt(_updateSignedSeenKey, signed);
        if (!ref.mounted) return null;
      }
      _withdraw(release.retracted);
      await ref.read(retractionControllerProvider.notifier).learn(release);
      if (!ref.mounted) return null;
    }
    return found;
  }

  /// Takes back a release found earlier. The one found by this look is not
  /// offered instead, since the look may be a silent one.
  void _withdraw(Map<ReleaseVersion, RetractionReason> retracted) {
    _withdrawn = retracted;
    if (_awaiting case final awaited? when _unlessWithdrawn(awaited) == null) {
      _stopWaiting();
      if (state is UpdateAwaiting) state = const UpdateIdle();
    }
    final current = state;
    if (current is UpdateInstalling) return;
    if (current.offered case final offered?
        when _unlessWithdrawn(offered) == null) {
      state = const UpdateIdle();
    }
  }

  UpdateRelease? _unlessWithdrawn(UpdateRelease? release) =>
      _withdrawn.containsKey(release?.version) ? null : release;

  /// A release found before [installer] can tell waits until it can.
  UpdateState _judged(UpdateRelease release, UpdateInstaller installer) {
    _stopWaiting();
    if (_unlessWithdrawn(release) == null) return const UpdateCurrent();
    switch (installer.offers(release)) {
      case true:
        return UpdateAvailable(release);
      case false:
        return const UpdateCurrent();
      case null:
        _awaiting = release;
        _learning = installer.learned.listen((_) {
          if (installer.offers(release) != null) {
            state = _judged(release, installer);
          }
        });
        return const UpdateAwaiting();
    }
  }

  Future<void> install() async {
    final release = switch (state) {
      UpdateAvailable(:final release) => release,
      UpdateFailed(release: final release?) => release,
      _ => null,
    };
    final installer = ref.read(updateInstallerProvider);
    if (release == null || installer == null) return;

    state = UpdateInstalling(release);
    await _remember(release.version);
    if (!ref.mounted) return;
    if (_unlessWithdrawn(release) == null) {
      await _forget();
      if (ref.mounted) state = const UpdateIdle();
      return;
    }
    final result = await installer.install(
      release,
      onProgress: (received, total) {
        if (ref.mounted) {
          state = UpdateInstalling(release, received: received, total: total);
        }
      },
    );
    if (!ref.mounted) return;
    switch (result) {
      case Success():
        state = UpdateHandedOver(release);
      case Failure(:final failure):
        await _forget();
        state = UpdateFailed(failure, release: _unlessWithdrawn(release));
    }
  }

  ReleaseVersion get _running => _runningRelease;

  ({ReleaseVersion promised, bool arrived})? _settlePending() {
    final stored = ref
        .read(sharedPreferencesProvider)
        .getString(updatePendingKey);
    if (stored == null) return null;
    unawaited(_forget());
    final promised = ReleaseVersion.parse(stored);
    if (promised == null) return null;
    final arrived = !promised.isNewerThan(_running);
    if (arrived) unawaited(ref.read(updateInstallerProvider)?.arrived());
    return (promised: promised, arrived: arrived);
  }

  Future<void> _remember(ReleaseVersion version) async {
    await ref
        .read(sharedPreferencesProvider)
        .persistString(updatePendingKey, version.toString());
  }

  Future<void> _forget() async {
    await ref.read(sharedPreferencesProvider).forget(updatePendingKey);
  }
}
