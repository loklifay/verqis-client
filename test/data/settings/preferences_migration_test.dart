import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/preferences_migration.dart';
import 'package:verqis_client/data/traffic/dpi_presets.dart';
import 'package:verqis_client/data/traffic/dpi_strategy_codec.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';

void main() {
  final Map<int, PreferencesStep> steps = <int, PreferencesStep>{
    1: (entries) => entries['app.renamed'] = entries.remove('app.old'),
    2: (entries) => entries['app.mtu'] = (entries['app.mtu'] as int?) ?? 1280,
  };

  group('migrating the settings', () {
    test('a document from before the version gets one and nothing else', () {
      final entries = <String, Object?>{'app.mtu': 1420};

      expect(migratePreferences(entries), isTrue);

      expect(entries, <String, Object?>{
        'app.mtu': 1420,
        storageVersionKey: preferencesVersion,
      });
    });

    test('every step from the stored version runs, in order', () {
      final entries = <String, Object?>{'app.old': true, storageVersionKey: 1};

      migratePreferences(entries, target: 3, steps: steps);

      expect(entries, <String, Object?>{
        'app.renamed': true,
        'app.mtu': 1280,
        storageVersionKey: 3,
      });
    });

    test('a step below the stored version does not run again', () {
      final entries = <String, Object?>{'app.old': true, storageVersionKey: 2};

      migratePreferences(entries, target: 3, steps: steps);

      expect(entries['app.old'], isTrue);
      expect(entries['app.mtu'], 1280);
    });

    test('a second run changes nothing', () {
      final entries = <String, Object?>{'app.old': true};
      migratePreferences(entries, target: 3, steps: steps);
      final once = Map<String, Object?>.of(entries);

      expect(migratePreferences(entries, target: 3, steps: steps), isFalse);
      expect(entries, once);
    });

    test('the window rectangle in logical pixels is dropped', () {
      final entries = <String, Object?>{
        'desktop.windowBounds': '10,10,1100,720',
        'desktop.windowMaximized': true,
        storageVersionKey: 1,
      };

      migratePreferences(entries);

      expect(entries, <String, Object?>{
        'desktop.windowMaximized': true,
        storageVersionKey: preferencesVersion,
      });
    });

    test('a decoy preset chosen before it changed follows it', () {
      DpiStrategy eightHops(DpiStrategy strategy) => strategy.copyWith(
        tls: strategy.tls.copyWith(fakeHops: 8),
        http: strategy.http.copyWith(fakeHops: 8),
        datagram: strategy.datagram?.copyWith(hops: 8),
      );
      final fixedHops = eightHops(DpiPreset.fake.strategy);
      final refusingNothing = fixedHops.copyWith(blockQuic: false);
      final whitelisted = refusingNothing.copyWith(
        tls: refusingNothing.tls.copyWith(fakeName: whitelistedFakeName),
        http: refusingNothing.http.copyWith(fakeName: whitelistedFakeName),
      );
      for (final (former, version, preset) in [
        (whitelisted, 2, DpiPreset.fake),
        (refusingNothing, 3, DpiPreset.fake),
        (fixedHops, 4, DpiPreset.fake),
        (eightHops(DpiPreset.everything.strategy), 4, DpiPreset.everything),
      ]) {
        final entries = <String, Object?>{
          dpiStrategyKey: jsonEncode(encodeDpiStrategy(former)),
          storageVersionKey: version,
        };

        migratePreferences(entries);

        expect(
          decodeDpiStrategy(
            jsonDecode(entries[dpiStrategyKey]! as String)
                as Map<String, Object?>,
          ),
          preset.strategy,
          reason: '${preset.name} stored at version $version',
        );
      }
    });

    test('a set of its own is not taken for the decoy preset', () {
      final own = jsonEncode(
        encodeDpiStrategy(
          const DpiStrategy(
            tls: DpiStream(
              split: ['-1'],
              fake: true,
              fakeHops: 4,
              fakeName: whitelistedFakeName,
            ),
          ),
        ),
      );
      final entries = <String, Object?>{
        dpiStrategyKey: own,
        storageVersionKey: 2,
      };

      migratePreferences(entries);

      expect(entries[dpiStrategyKey], own);
    });

    test('a document from a newer build is left as it is', () {
      final entries = <String, Object?>{
        'app.unknown': 'kept',
        storageVersionKey: preferencesVersion + 1,
      };

      expect(migratePreferences(entries), isFalse);

      expect(entries, <String, Object?>{
        'app.unknown': 'kept',
        storageVersionKey: preferencesVersion + 1,
      });
    });

    test('every version this build passes through has its step', () {
      expect(preferencesSteps.keys.toSet(), <int>{
        for (var version = 1; version < preferencesVersion; version++) version,
      });
    });
  });
}
