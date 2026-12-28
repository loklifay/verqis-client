import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/domain/settings/notification_parts.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'look_screen.dart';

void main() {
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<void> tapText(WidgetTester tester, String text) async {
    final found = find.text(text);
    await tester.ensureVisible(found);
    await tester.pumpAndSettle();
    await tester.tap(found);
    await tester.pumpAndSettle();
  }

  testWidgets('a part switched off is written, and the interval goes with '
      'the ping', (tester) async {
    final container = await pumpScreen(tester, AppRoutes.tunnelNotification);
    final preferences = container.read(sharedPreferencesProvider);
    expect(find.text(l10n.notificationPingInterval), findsOneWidget);
    expect(find.text(l10n.notificationPingIntervalValue(5)), findsOneWidget);

    await tapText(tester, l10n.notificationPing);
    await tapText(tester, l10n.notificationServerName);

    expect(find.text(l10n.notificationPingInterval), findsNothing);
    expect(
      container.read(notificationPartsControllerProvider),
      const NotificationParts(ping: false, serverName: false),
    );
    expect(preferences.getBool(notificationPingKey), isFalse);
    expect(preferences.getBool(notificationServerNameKey), isFalse);
    expect(preferences.getBool(notificationSpeedKey), isNull);
  });

  testWidgets('the interval is written when the thumb is let go', (
    tester,
  ) async {
    final container = await pumpScreen(tester, AppRoutes.tunnelNotification);
    final preferences = container.read(sharedPreferencesProvider);
    final slider = find.byType(Slider);
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();

    await tester.drag(slider, const Offset(1000, 0));
    await tester.pumpAndSettle();

    expect(find.text(l10n.notificationPingIntervalValue(60)), findsOneWidget);
    expect(preferences.getInt(notificationPingSecondsKey), 60);
  });

  testWidgets('the status bar is asked for and written as a part', (
    tester,
  ) async {
    final container = await pumpScreen(tester, AppRoutes.tunnelNotification);
    final preferences = container.read(sharedPreferencesProvider);

    await tapText(tester, l10n.notificationLiveUpdate);

    expect(
      container.read(notificationPartsControllerProvider).liveUpdate,
      isTrue,
    );
    expect(preferences.getBool(notificationLiveUpdateKey), isTrue);
  });

  testWidgets('a quiet notification greys the status bar out and says why', (
    tester,
  ) async {
    final container = await pumpScreen(tester, AppRoutes.tunnelNotification);
    await tapText(tester, l10n.notificationLiveUpdate);

    await tapText(tester, l10n.settingsApplicationQuietNotification);
    await tapText(tester, l10n.notificationLiveUpdate);

    expect(find.text(l10n.notificationLiveUpdateQuiet), findsOneWidget);
    expect(
      container.read(notificationPartsControllerProvider).liveUpdate,
      isTrue,
      reason: 'the choice waits for the quiet one to be switched off',
    );
  });

  testWidgets('a system without Live Updates greys the status bar out and '
      'says what it needs', (tester) async {
    final container = await pumpScreen(
      tester,
      AppRoutes.tunnelNotification,
      overrides: [
        notificationLiveUpdateSupportedProvider.overrideWith(
          (ref) async => false,
        ),
      ],
    );

    await tapText(tester, l10n.notificationLiveUpdate);

    expect(find.text(l10n.notificationLiveUpdateUnsupported), findsOneWidget);
    expect(find.text(l10n.notificationLiveUpdateMessage), findsNothing);
    expect(
      container.read(notificationPartsControllerProvider).liveUpdate,
      isFalse,
    );
  });
}
