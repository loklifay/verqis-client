import 'dart:convert';

import '../../core/logging/app_logger.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../traffic/dpi_presets.dart';
import '../traffic/dpi_strategy_codec.dart';
import 'preference_keys.dart';

const AppLogger _logger = AppLogger('settings');

const String storageVersionKey = 'storage.version';

typedef PreferencesStep = void Function(Map<String, Object?> entries);

const int preferencesVersion = 5;

/// Keyed by the starting version. 0 (no [storageVersionKey]) becomes 1 as is.
const Map<int, PreferencesStep> preferencesSteps = <int, PreferencesStep>{
  1: _dropLogicalWindowBounds,
  2: _followTheDomesticDecoyPreset,
  3: _followTheDecoyPresetRefusingQuic,
  4: _followTheDecoyPresetsEstimatingHops,
};

/// Logical bounds cannot be converted without knowing their monitor.
void _dropLogicalWindowBounds(Map<String, Object?> entries) =>
    entries.remove('desktop.windowBounds');

/// The decoy preset as stored before it took a domestic name and refused QUIC,
/// so a stored copy of it still matches the preset and not a custom set.
const DpiStrategy _whitelistedDecoyPreset = DpiStrategy(
  tls: DpiStream(
    split: ['-1'],
    fake: true,
    fakeHops: 8,
    fakeName: whitelistedFakeName,
  ),
  http: DpiStream(
    split: ['-1'],
    fake: true,
    fakeHops: 8,
    fakeName: whitelistedFakeName,
  ),
  datagram: DpiFake(repeats: 5, hops: 8),
);

const DpiStrategy _quicDecoyPreset = DpiStrategy(
  tls: DpiStream(
    split: ['-1'],
    fake: true,
    fakeHops: 8,
    fakeName: domesticFakeName,
  ),
  http: DpiStream(
    split: ['-1'],
    fake: true,
    fakeHops: 8,
    fakeName: domesticFakeName,
  ),
  datagram: DpiFake(repeats: 5, hops: 8),
);

/// The decoy presets before their limit was left to the engine, which on a
/// desktop estimates it from the server's answer.
const DpiStrategy _fixedHopsDecoyPreset = DpiStrategy(
  tls: DpiStream(
    split: ['-1'],
    fake: true,
    fakeHops: 8,
    fakeName: domesticFakeName,
  ),
  http: DpiStream(
    split: ['-1'],
    fake: true,
    fakeHops: 8,
    fakeName: domesticFakeName,
  ),
  datagram: DpiFake(repeats: 5, hops: 8),
  blockQuic: true,
);

const DpiStrategy _fixedHopsEverythingPreset = DpiStrategy(
  tls: DpiStream(
    split: ['-1'],
    fake: true,
    fakeHops: 8,
    fakeName: whitelistedFakeName,
    fakeRandomize: true,
  ),
  http: DpiStream(
    split: ['-1'],
    fake: true,
    fakeHops: 8,
    fakeName: whitelistedFakeName,
  ),
  datagram: DpiFake(repeats: 5, hops: 8),
  blockQuic: true,
);

void _followTheDomesticDecoyPreset(Map<String, Object?> entries) =>
    _followThePreset(entries, _whitelistedDecoyPreset, DpiPreset.fake);

void _followTheDecoyPresetRefusingQuic(Map<String, Object?> entries) =>
    _followThePreset(entries, _quicDecoyPreset, DpiPreset.fake);

void _followTheDecoyPresetsEstimatingHops(Map<String, Object?> entries) {
  _followThePreset(entries, _fixedHopsDecoyPreset, DpiPreset.fake);
  _followThePreset(entries, _fixedHopsEverythingPreset, DpiPreset.everything);
}

void _followThePreset(
  Map<String, Object?> entries,
  DpiStrategy former,
  DpiPreset preset,
) {
  if (entries[dpiStrategyKey] case final String stored) {
    try {
      if (jsonDecode(stored) case final Map<String, Object?> document
          when decodeDpiStrategy(document) == former) {
        entries[dpiStrategyKey] = jsonEncode(
          encodeDpiStrategy(preset.strategy),
        );
      }
    } on FormatException catch (error, stackTrace) {
      _logger.warning(
        'The stored bypass strategy is unreadable',
        error,
        stackTrace,
      );
    }
  }
}

/// In place, false when nothing changed. A newer document is left untouched.
bool migratePreferences(
  Map<String, Object?> entries, {
  int target = preferencesVersion,
  Map<int, PreferencesStep> steps = preferencesSteps,
}) {
  final from = switch (entries[storageVersionKey]) {
    final int version => version,
    _ => 0,
  };
  if (from == target) return false;
  if (from > target) {
    _logger.warning(
      'The settings were written by a newer build: version $from, '
      'this one reads $target',
    );
    return false;
  }

  final stopwatch = Stopwatch()..start();
  var applied = 0;
  for (var version = from; version < target; version++) {
    final step = steps[version];
    if (step == null) continue;
    step(entries);
    applied++;
  }
  entries[storageVersionKey] = target;
  _logger.info(
    'Settings moved from version $from to $target: '
    '$applied steps in ${stopwatch.elapsedMilliseconds} ms',
  );
  return true;
}
