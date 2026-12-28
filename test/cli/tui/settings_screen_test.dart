import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/tui/settings_screen.dart';
import 'package:verqis_client/cli/tui/terminal.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/preference_reader.dart';
import 'package:verqis_client/data/settings/session_preferences.dart';
import 'package:verqis_client/domain/connection/dual_path_mode.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';

import 'tui_harness.dart';

void main() {
  late TuiHarness harness;

  setUp(() => harness = TuiHarness());

  tearDown(() => harness.close());

  PreferenceReader stored() =>
      MapPreferences(harness.fixture.workspace.preferences.read());

  Future<void> openSettings() => harness.open(TuiSettingsScreen(harness.app));

  Future<void> down(int rows) async {
    for (var row = 0; row < rows; row += 1) {
      await harness.console.key(TuiKey.down);
    }
  }

  group('the MTU', () {
    test('a size within bounds is written where the window reads it', () async {
      await openSettings();

      await harness.console.key(TuiKey.enter);
      await harness.console.type('1280');
      await harness.console.key(TuiKey.enter);

      expect(storedMtu(stored()), 1280);
      expect(
        harness.console.text,
        contains(harness.strings.connectionMtuSaved),
      );
      await harness.fixture.service.heard(ServiceProtocol.methodReload);
      expect(harness.methods, contains(ServiceProtocol.methodReload));

      await harness.quit();
    });

    test('a size out of bounds is refused with the bounds', () async {
      await openSettings();

      await harness.console.key(TuiKey.enter);
      await harness.console.type('100');
      await harness.console.key(TuiKey.enter);

      expect(storedMtu(stored()), isNull);
      expect(harness.console.text, contains('576–1500'));

      await harness.quit();
    });

    test('an empty answer clears a size that was set', () async {
      harness.fixture.workspace.preferences.update(
        (entries) => entries[mtuKey] = 1400,
      );
      await openSettings();

      await harness.console.key(TuiKey.enter);
      expect(
        harness.console.text,
        contains('${harness.strings.connectionMtuHeader}: 1400▏'),
      );
      for (var character = 0; character < 4; character += 1) {
        await harness.console.key(TuiKey.backspace);
      }
      await harness.console.key(TuiKey.enter);

      expect(storedMtu(stored()), isNull);
      expect(
        harness.console.text,
        contains(harness.strings.connectionMtuCleared),
      );

      await harness.quit();
    });
  });

  group('the strict kill switch beside the local network bypass', () {
    Future<KillSwitchMode> killSwitch() async =>
        switch (await harness.fixture.workspace.traffic.load()) {
          Success(:final value) => value.killSwitch,
          Failure() => TrafficPolicy.empty.killSwitch,
        };

    Future<void> holding(
      KillSwitchMode mode, {
      required bool localNetwork,
    }) async {
      await harness.fixture.workspace.traffic.update(
        (policy) => policy.copyWith(killSwitch: mode),
      );
      harness.fixture.workspace.preferences.update(
        (entries) => entries[localNetworkKey] = localNetwork,
      );
    }

    test(
      'the strict mode, once agreed, turns the bypass off with it',
      () async {
        await holding(KillSwitchMode.soft, localNetwork: true);
        await openSettings();

        await down(7);
        await harness.console.key(TuiKey.enter);
        expect(
          harness.console.text,
          contains(harness.strings.killSwitchStrictDropsLocalNetworkTitle),
        );
        await harness.console.type('y');
        await harness.console.key(TuiKey.enter);

        expect(await killSwitch(), KillSwitchMode.strict);
        expect(storedLocalNetworkBypass(stored()), isFalse);
        await harness.fixture.service.heard(ServiceProtocol.methodReload);

        await harness.quit();
      },
    );

    test('the strict mode, declined, changes neither', () async {
      await holding(KillSwitchMode.soft, localNetwork: true);
      await openSettings();

      await down(7);
      await harness.console.key(TuiKey.enter);
      await harness.console.type('n');
      await harness.console.key(TuiKey.enter);

      expect(await killSwitch(), KillSwitchMode.soft);
      expect(storedLocalNetworkBypass(stored()), isTrue);

      await harness.quit();
    });

    test('the bypass, once agreed, softens the strict mode', () async {
      await holding(KillSwitchMode.strict, localNetwork: false);
      await openSettings();

      await down(2);
      await harness.console.key(TuiKey.enter);
      expect(
        harness.console.text,
        contains(harness.strings.trustedNetworksSoftensKillSwitchTitle),
      );
      await harness.console.type('y');
      await harness.console.key(TuiKey.enter);

      expect(await killSwitch(), KillSwitchMode.soft);
      expect(storedLocalNetworkBypass(stored()), isTrue);

      await harness.quit();
    });

    test('a softer mode the store refused leaves the bypass off', () async {
      await holding(KillSwitchMode.strict, localNetwork: false);
      harness.fixture.trafficStore.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );
      await openSettings();

      await down(2);
      await harness.console.key(TuiKey.enter);
      await harness.console.type('y');
      await harness.console.key(TuiKey.enter);

      expect(await killSwitch(), KillSwitchMode.strict);
      expect(storedLocalNetworkBypass(stored()), isFalse);
      expect(
        harness.console.text,
        contains(harness.strings.failureStorageWriteFailed),
      );

      await harness.quit();
    });
  });

  group('the switches and the choices', () {
    test('Enter moves each one on', () async {
      final ipv6 = storedIpv6Mode(stored());
      final localNetwork = storedLocalNetworkBypass(stored());
      final reconnect = storedReconnect(stored());
      final waitForNetwork = storedWaitForNetwork(stored());
      final dualPath = storedDualPath(stored());
      final bypassEverything = storedBypassEverything(stored());
      await openSettings();

      for (var row = 1; row <= 6; row += 1) {
        await down(1);
        await harness.console.key(TuiKey.enter);
      }

      expect(
        storedIpv6Mode(stored()),
        Ipv6Mode.values[(ipv6.index + 1) % Ipv6Mode.values.length],
      );
      expect(storedLocalNetworkBypass(stored()), !localNetwork);
      expect(storedReconnect(stored()), !reconnect);
      expect(storedWaitForNetwork(stored()), !waitForNetwork);
      expect(
        storedDualPath(stored()),
        DualPathMode.values[(dualPath.index + 1) % DualPathMode.values.length],
      );
      expect(storedDpiBypassEnabled(stored()), isTrue);
      await down(1);
      await harness.console.key(TuiKey.enter);
      expect(storedBypassEverything(stored()), !bypassEverything);

      await harness.quit();
    });

    test('a choice comes back round to where it started', () async {
      final ipv6 = storedIpv6Mode(stored());
      await openSettings();

      await down(1);
      for (var press = 0; press < Ipv6Mode.values.length; press += 1) {
        await harness.console.key(TuiKey.enter);
      }

      expect(storedIpv6Mode(stored()), ipv6);

      await harness.quit();
    });

    test('the kill switch is written into the policy', () async {
      await openSettings();

      await down(7);
      await harness.console.key(TuiKey.enter);

      final policy = switch (await harness.fixture.workspace.traffic.load()) {
        Success(:final value) => value,
        Failure() => TrafficPolicy.empty,
      };
      final before = TrafficPolicy.empty.killSwitch;
      expect(
        policy.killSwitch,
        KillSwitchMode.values[(before.index + 1) %
            KillSwitchMode.values.length],
      );

      await harness.quit();
    });

    test('a kill switch that was not written is not shown as set', () async {
      harness.fixture.trafficStore.saveFailure = const StorageFailure(
        StorageFailureReason.writeFailed,
      );
      await openSettings();

      await down(7);
      await harness.console.key(TuiKey.enter);

      final policy = switch (await harness.fixture.workspace.traffic.load()) {
        Success(:final value) => value,
        Failure() => TrafficPolicy.empty,
      };
      expect(policy.killSwitch, TrafficPolicy.empty.killSwitch);
      expect(
        harness.console.text,
        contains(harness.strings.failureStorageWriteFailed),
      );
      expect(harness.methods, isNot(contains(ServiceProtocol.methodReload)));

      await harness.quit();
    });

    test('the network\'s DNS is written into the policy', () async {
      await openSettings();

      await down(8);
      await harness.console.key(TuiKey.enter);

      final policy = switch (await harness.fixture.workspace.traffic.load()) {
        Success(:final value) => value,
        Failure() => TrafficPolicy.empty,
      };
      expect(policy.systemDns, isTrue);
      await harness.fixture.service.heard(ServiceProtocol.methodReload);
      expect(harness.methods, contains(ServiceProtocol.methodReload));

      await harness.quit();
    });
  });
}
