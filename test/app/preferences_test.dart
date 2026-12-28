import 'dart:io';

import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/data/desktop/windows_autostart.dart';
import 'package:verqis_client/data/install/install_record.dart';
import 'package:verqis_client/features/home/connection_fallback_providers.dart';
import 'package:verqis_client/features/ports/port_mapper_providers.dart';
import 'package:verqis_client/features/settings/external_control_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/dpi_auto_providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// A key missing from the allowlist makes the cache throw on its first read.
  test('every key the settings name is one the cache lets through', () {
    final source = File('lib/data/settings/preference_keys.dart')
        .readAsStringSync();
    final keys = <String>[
      for (final match in RegExp(
        r"const String \w+ = '([^']+)';",
      ).allMatches(source))
        ?match.group(1),
    ];

    expect(keys, isNotEmpty);
    expect(keys.where((key) => !appPreferenceKeys.contains(key)), isEmpty);
  });

  test('a reset of the settings leaves what was learned and measured', () {
    expect(resettablePreferenceKeys.difference(appPreferenceKeys), isEmpty);
    expect(resettablePreferenceKeys, containsAll(settingsPreferenceKeys));
    for (final kept in [
      installRecordKey,
      autostartSeedKey,
      ...connectionPreferenceKeys,
      ...externalControlPreferenceKeys,
      ...dpiAutoPreferenceKeys,
      ...sessionPortPreferenceKeys,
    ]) {
      expect(resettablePreferenceKeys, isNot(contains(kept)), reason: kept);
    }
  });
}
