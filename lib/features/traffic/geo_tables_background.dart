import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/theme_providers.dart';
import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/geo/geo_download.dart';
import '../../data/geo/geo_providers.dart';
import '../../data/settings/preference_writes.dart';
import '../../domain/network/trusted_network.dart';
import '../networks/trusted_networks_providers.dart';
import 'geo_tables_providers.dart';

part 'geo_tables_background.g.dart';

const AppLogger _logger = AppLogger('geo');

/// Both sources publish about weekly, and each new pair costs 24 MB.
const Duration _geoBackgroundEvery = Duration(days: 7);

/// Also the least spacing between attempts, so returning to the app again and
/// again does not ask the network each time.
const Duration geoBackgroundTick = Duration(hours: 1);

/// Null where nothing ticks, so a widget test holds no hourly timer.
@Riverpod(keepAlive: true)
Duration? geoBackgroundTickInterval(Ref ref) => null;

/// [installedAt] is set only by an update made in this run, never read back.
typedef GeoBackgroundState = ({
  DateTime? checkedAt,
  DateTime? attemptedAt,
  GeoTablesFailureReason? failure,
  DateTime? installedAt,
});

/// Updates installed tables while the application runs: on start, on return to
/// the screen and on a tick. A sleeping phone is not woken for it.
@Riverpod(keepAlive: true)
class GeoTablesBackground extends _$GeoTablesBackground {
  Timer? _timer;
  bool _checking = false;

  @override
  GeoBackgroundState build() {
    ref.onDispose(() => _timer?.cancel());
    final preferences = ref.watch(sharedPreferencesProvider);
    DateTime? stamp(String key) => switch (preferences.getInt(key)) {
      final int milliseconds => DateTime.fromMillisecondsSinceEpoch(
        milliseconds,
      ),
      null => null,
    };
    final failure = preferences.getString(geoBackgroundFailureKey);
    return (
      checkedAt: stamp(geoBackgroundCheckedKey),
      attemptedAt: stamp(geoBackgroundAttemptedKey),
      failure: GeoTablesFailureReason.values.asNameMap()[failure],
      installedAt: null,
    );
  }

  /// Called once, from the composition root.
  void start() {
    final every = ref.read(geoBackgroundTickIntervalProvider);
    _timer?.cancel();
    _timer = every == null
        ? null
        : Timer.periodic(every, (_) => unawaited(checkIfDue()));
    unawaited(checkIfDue());
  }

  Future<void> checkIfDue() async {
    if (_checking || !ref.read(geoBackgroundUpdateProvider)) return;
    _checking = true;
    try {
      await _checkIfDue();
    } finally {
      _checking = false;
    }
  }

  Future<void> _checkIfDue() async {
    final installed = await ref.read(installedGeoTablesProvider.future);
    if (installed == null || !ref.mounted) return;
    final now = DateTime.now();
    final checked = switch (state.checkedAt) {
      final at? when at.isAfter(installed.downloadedAt) => at,
      _ => installed.downloadedAt,
    };
    if (now.difference(checked) < _geoBackgroundEvery) return;
    if (state.attemptedAt case final at?
        when now.difference(at) < geoBackgroundTick) {
      return;
    }
    final network = await freshNetwork(ref);
    if (!ref.mounted || _costs(network)) return;
    if (ref.read(geoTablesControllerProvider).step != GeoTablesStep.idle) {
      return;
    }

    _logger.info('Asking whether the tables have a newer release');
    final latest = await ref.read(geoTablesDownloaderProvider).latest();
    if (!ref.mounted) return;
    final GeoReleaseTags releases;
    switch (latest) {
      case Failure(:final failure):
        await _record(now, failure);
        return;
      case Success(:final value):
        releases = value;
    }
    final current =
        releases.geoip == installed.geoipRelease &&
        releases.geosite == installed.geositeRelease;
    if (current && ref.read(geoCountriesAwaitedProvider).isEmpty) {
      _logger.info('The tables are the latest release');
      await _record(now, null);
      return;
    }

    final controller = ref.read(geoTablesControllerProvider.notifier);
    if (ref.read(geoTablesControllerProvider).step != GeoTablesStep.idle) {
      return;
    }
    final failure = await controller.update(releases: releases, quiet: true);
    if (!ref.mounted) return;
    await _record(now, failure, installed: failure == null);
  }

  /// A failure of the network is tried again on a later tick, a set refused
  /// for what it holds only with the next release.
  Future<void> _record(
    DateTime at,
    AppFailure? failure, {
    bool installed = false,
  }) async {
    final reason = switch (failure) {
      GeoTablesFailure(:final reason) => reason,
      null => null,
      _ => GeoTablesFailureReason.unreachable,
    };
    if (failure != null) {
      _logger.failure('The tables were not updated in the background', failure);
    } else if (installed) {
      _logger.info('The tables were updated in the background');
    }
    final settled = reason == null || !_transient(reason);
    state = (
      checkedAt: settled ? at : state.checkedAt,
      attemptedAt: at,
      failure: reason,
      installedAt: installed ? at : state.installedAt,
    );
    final preferences = ref.read(sharedPreferencesProvider);
    await preferences.persistInt(
      geoBackgroundAttemptedKey,
      at.millisecondsSinceEpoch,
    );
    if (settled) {
      await preferences.persistInt(
        geoBackgroundCheckedKey,
        at.millisecondsSinceEpoch,
      );
    }
    if (reason == null) {
      await preferences.forget(geoBackgroundFailureKey);
    } else {
      await preferences.persistString(geoBackgroundFailureKey, reason.name);
    }
  }

  static bool _costs(ObservedNetwork? network) =>
      network != null &&
      (network.metered ||
          network.fingerprint.transport == NetworkTransport.cellular);

  static bool _transient(GeoTablesFailureReason reason) => switch (reason) {
    GeoTablesFailureReason.unreachable ||
    GeoTablesFailureReason.refused ||
    GeoTablesFailureReason.storageFailed ||
    GeoTablesFailureReason.serviceRefused => true,
    GeoTablesFailureReason.tooLarge ||
    GeoTablesFailureReason.digestMismatch ||
    GeoTablesFailureReason.malformed ||
    GeoTablesFailureReason.setsMissing => false,
  };
}
