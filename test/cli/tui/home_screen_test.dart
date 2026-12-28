import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/tui/home_screen.dart';
import 'package:verqis_client/cli/tui/terminal.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';

import '../cli_fixture.dart';
import 'tui_harness.dart';

void main() {
  late TuiHarness harness;

  setUp(() => harness = TuiHarness());

  tearDown(() => harness.close());

  Future<void> openHome() => harness.open(TuiHomeScreen(harness.app));

  group('what the screen shows', () {
    test('the servers are listed with the active one marked', () async {
      await openHome();

      expect(harness.console.text, contains('● Home'));
      expect(harness.console.text, contains('  Office'));
      expect(
        harness.console.text,
        contains(harness.strings.homeStateDisconnected),
      );

      await harness.quit();
    });

    test('the streamer mode is read once for the whole list', () async {
      await harness.close();
      final preferences = CountedPreferences();
      harness = TuiHarness(preferences: preferences);
      final screen = TuiHomeScreen(harness.app);
      await harness.open(screen);
      preferences.reads = 0;

      expect(screen.rows.where((row) => row.selectable), hasLength(2));
      expect(preferences.reads, 1);

      await harness.quit();
    });

    test('a store that cannot be read is said so, not shown empty', () async {
      harness.fixture.serverStore.loadFailure = const StorageFailure(
        StorageFailureReason.unreadable,
      );
      await openHome();

      expect(
        harness.console.text,
        contains(harness.strings.serversStorageUnreadableTitle),
      );

      await harness.quit();
    });

    test('no servers at all is said so', () async {
      await harness.close();
      harness = TuiHarness(servers: const <String, Object?>{});
      await openHome();

      expect(harness.console.text, contains(harness.strings.serversEmptyTitle));

      await harness.quit();
    });

    test('a state the service pushes is drawn with its length', () async {
      await openHome();

      harness.fixture.service.notify(
        ServiceProtocol.notifyState,
        const <String, Object?>{
          'state': 'connected',
          'connectedForMillis': 61000,
        },
      );
      await harness.console.settle();

      expect(
        harness.console.text,
        contains(harness.strings.homeStateConnected),
      );
      expect(
        harness.console.text,
        contains('${harness.strings.homeSessionTotal}: 01:01'),
      );

      await harness.quit();
    });

    test('a session of another server is named in the state line', () async {
      await openHome();

      harness.fixture.service.notify(
        ServiceProtocol.notifyState,
        const <String, Object?>{
          'state': 'connected',
          'session': {'description': 'Test XRay', 'protocol': 'xray'},
        },
      );
      await harness.console.settle();

      expect(harness.console.text, contains('Test XRay'));

      await harness.quit();
    });

    test('an error the service pushes is said at the bottom', () async {
      await openHome();

      harness.fixture.service.notify(
        ServiceProtocol.notifyError,
        const <String, Object?>{},
      );
      await harness.console.settle();

      expect(harness.console.text, contains(harness.strings.homeStateError));

      await harness.quit();
    });
  });

  group('what the keys do', () {
    test('Enter raises the server under the cursor', () async {
      await openHome();

      await harness.console.key(TuiKey.enter);
      // The command crosses a real pipe, so wait until the service heard it.
      await harness.fixture.service.heard(ServiceProtocol.methodStart);
      harness.fixture.service.state = <String, Object?>{'state': 'connected'};
      harness.fixture.service.notify(
        ServiceProtocol.notifyState,
        harness.fixture.service.state,
      );
      await harness.console.settle();

      expect(harness.methods, contains(ServiceProtocol.methodStart));
      expect(
        harness.console.text,
        contains(harness.strings.homeStateConnected),
      );

      await harness.quit();
    });

    test('d takes the tunnel down', () async {
      harness.fixture.service.state = <String, Object?>{'state': 'connected'};
      await openHome();

      await harness.console.letter('d');
      await harness.fixture.service.heard(ServiceProtocol.methodStop);
      harness.fixture.service.notify(
        ServiceProtocol.notifyState,
        <String, Object?>{'state': 'disconnected'},
      );
      await pumpEventQueue();

      expect(harness.methods, contains(ServiceProtocol.methodStop));

      await harness.quit();
    });

    test('p asks how long and pauses for that long', () async {
      await openHome();

      await harness.console.letter('p');
      expect(
        harness.console.text,
        contains('${harness.strings.cliCommandPause}: ▏'),
      );
      await harness.console.type('30m');
      await harness.console.key(TuiKey.enter);

      await harness.fixture.service.heard(ServiceProtocol.methodPause);
      expect(harness.methods, contains(ServiceProtocol.methodPause));

      await harness.quit();
    });

    test('a length that is not one is said so and pauses nothing', () async {
      await openHome();

      await harness.console.letter('p');
      await harness.console.type('soon');
      await harness.console.key(TuiKey.enter);

      expect(
        harness.console.text,
        contains(harness.strings.cliBadDuration(value: 'soon')),
      );
      expect(harness.methods, isNot(contains(ServiceProtocol.methodPause)));

      await harness.quit();
    });

    test('r ends a pause', () async {
      harness.fixture.service.state = <String, Object?>{
        'state': 'disconnected',
        'pauseLeftMillis': const Duration(minutes: 30).inMilliseconds,
      };
      await openHome();

      await harness.console.letter('r');
      await harness.fixture.service.heard(ServiceProtocol.methodPauseResume);
      harness.fixture.service.notify(
        ServiceProtocol.notifyState,
        <String, Object?>{'state': 'connected'},
      );
      await pumpEventQueue();

      expect(harness.methods, contains(ServiceProtocol.methodPauseResume));

      await harness.quit();
    });

    test('s, t and l open the settings, the rules and the log', () async {
      await openHome();

      for (final (letter, title) in <(String, String)>[
        ('s', harness.strings.screenSettings),
        ('t', harness.strings.screenSiteSplit),
        ('l', harness.strings.screenLogging),
      ]) {
        await harness.console.letter(letter);
        expect(harness.console.screen.first, contains(title));
        await harness.console.key(TuiKey.left);
      }

      await harness.quit();
    });

    test('the right arrow opens the card of the server under it', () async {
      await openHome();

      await harness.console.key(TuiKey.down);
      await harness.console.key(TuiKey.right);

      expect(
        harness.console.screen.first,
        contains('${harness.strings.screenServerDetails} · Office'),
      );

      await harness.quit();
    });

    test('q closes the interface', () async {
      await openHome();

      await harness.console.letter('q');

      await expectLater(harness.running, completes);
    });
  });
}
