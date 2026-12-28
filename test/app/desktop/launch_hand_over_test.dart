import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/app/desktop/launch_hand_over.dart';
import 'package:verqis_client/data/desktop/single_instance.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/preference_reader.dart';
import 'package:verqis_client/l10n/app_localizations.dart';

import 'fake_desktop.dart';

Future<PreferenceReader> Function() _stored(String? language) =>
    () async => MapPreferences({languageKey: language});

InstanceClaim _stillTaken() => const InstanceLockTaken();

void main() {
  test('a link the running copy did not take is said lost', () async {
    final window = FakeDesktopWindow()..runningCopy = false;
    addTearDown(window.dispose);

    await leaveForRunningCopy(
      window,
      link: 'vpn://AAAA',
      preferences: _stored('russian'),
      claimAgain: _stillTaken,
    );

    final strings = lookupAppLocalizations(const Locale('ru'));
    expect(window.alerts, [
      (title: strings.appTitle, message: strings.launchLinkNotHandedOver),
    ]);
  });

  test('without a language chosen the system one speaks', () async {
    final window = FakeDesktopWindow()..runningCopy = false;
    addTearDown(window.dispose);

    await leaveForRunningCopy(
      window,
      link: 'vpn://AAAA',
      preferences: _stored(null),
      system: const [Locale('de', 'AT')],
      claimAgain: _stillTaken,
    );

    expect(
      window.alerts.single.message,
      lookupAppLocalizations(const Locale('de')).launchLinkNotHandedOver,
    );
  });

  test('a start taken, or one with no link, leaves without a word', () async {
    final taken = FakeDesktopWindow();
    final plain = FakeDesktopWindow()..runningCopy = false;
    addTearDown(taken.dispose);
    addTearDown(plain.dispose);

    await leaveForRunningCopy(
      taken,
      link: 'vpn://AAAA',
      preferences: _stored(null),
      claimAgain: _stillTaken,
    );
    await leaveForRunningCopy(
      plain,
      preferences: _stored(null),
      claimAgain: _stillTaken,
    );

    expect(taken.forwarded, ['vpn://AAAA']);
    expect(taken.alerts, isEmpty);
    expect(plain.alerts, isEmpty);
  });

  test('a copy that outlived the one it handed over to starts in its '
      'place, and one taken leaves', () async {
    final gone = FakeDesktopWindow()..runningCopy = false;
    final running = FakeDesktopWindow();
    addTearDown(gone.dispose);
    addTearDown(running.dispose);
    var claims = 0;
    InstanceClaim freed() {
      claims++;
      return const InstanceLockHeld();
    }

    expect(
      await leaveForRunningCopy(
        gone,
        link: 'vpn://AAAA',
        preferences: _stored(null),
        claimAgain: freed,
      ),
      isFalse,
    );
    expect(gone.alerts, isEmpty);
    expect(
      await leaveForRunningCopy(
        running,
        link: 'vpn://AAAA',
        preferences: _stored(null),
        claimAgain: freed,
      ),
      isTrue,
    );
    expect(claims, 1);
  });

  test('a copy that could not open its lock says so and asks nobody', () async {
    final window = FakeDesktopWindow()..runningCopy = false;
    addTearDown(window.dispose);

    await refuseWithoutLock(window, code: 'OS 3', preferences: _stored(null));

    expect(window.forwarded, isEmpty);
    expect(window.alerts.single.message, contains('OS 3'));
  });
}
