import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Hand both to every test that builds its container through them, by the call
/// that does.
const Map<String, String> _helpers = {
  'machineContainer(': 'test/features/servers/machine_container.dart',
  'ControlRoutesFixture.create(':
      'test/features/traffic/control_routes_fixture.dart',
};

bool _takesBoth(String source) =>
    source.contains('TestStores(') && source.contains('TestService(');

void main() {
  test(
    'every test of the whole app takes the in-memory stores and service',
    () {
      for (final helper in _helpers.values) {
        expect(
          _takesBoth(File(helper).readAsStringSync()),
          isTrue,
          reason: helper,
        );
      }

      final missing = [
        for (final file in Directory('test').listSync(recursive: true))
          if (file is File && file.path.endsWith('.dart'))
            if (file.readAsStringSync() case final source
                when source.contains('VerqisApp(') &&
                    !_takesBoth(source) &&
                    !_helpers.keys.any(source.contains))
              file.path,
      ];

      expect(missing, isEmpty);
    },
  );
}
