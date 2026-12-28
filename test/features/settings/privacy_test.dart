import 'dart:async';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/proxy_providers.dart';
import 'package:verqis_client/shared/widgets/app_pressable.dart';
import 'package:verqis_client/shared/widgets/private_text.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import 'look_screen.dart';

const String _address = '203.0.113.10';

final class _FakeSystemChannel extends SystemChannelDefaults {
  bool? secure;

  /// What the window answers to the screenshot ban.
  bool takesSecure = true;
  bool mockLocations = false;
  int developerSettingsOpened = 0;

  @override
  Future<bool> mockLocationAllowed() async => mockLocations;

  @override
  Future<bool> openDeveloperSettings() async {
    developerSettingsOpened++;
    return true;
  }

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<bool> setSecureScreen({required bool enabled}) async {
    if (!takesSecure) return false;
    secure = enabled;
    return true;
  }

  @override
  Future<bool> secureScreenSupported() async => true;
}

void main() {
  late ProviderContainer container;

  Future<ProviderContainer> build() async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    return ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    container = await build();
  });

  tearDown(() => container.dispose());

  group('settings', () {
    test('the mode is off, and the choice of what it covers is remembered', () {
      final privacy = container.read(privacyControllerProvider);

      expect(privacy.enabled, isFalse);
      expect(privacy.categories, PrivacySettings.defaultCategories);
      expect(privacy.hides(PrivacyCategory.addresses), isFalse);
    });

    test('server names are not covered by default, access names are', () {
      final privacy = container.read(privacyControllerProvider);

      expect(privacy.categories.contains(PrivacyCategory.names), isFalse);
      expect(privacy.categories.contains(PrivacyCategory.accessNames), isTrue);
      expect(privacy.categories.contains(PrivacyCategory.deviceNames), isTrue);
    });

    test('group and subscription names are not covered by default', () {
      final privacy = container.read(privacyControllerProvider);

      expect(privacy.categories.contains(PrivacyCategory.groupNames), isFalse);
      expect(
        privacy.categories.contains(PrivacyCategory.subscriptionNames),
        isFalse,
      );
    });

    test('what it covers survives a restart, and so does the mode', () async {
      final controller = container.read(privacyControllerProvider.notifier);
      await controller.setEnabled(enabled: true);
      await controller.setCategory(PrivacyCategory.names, hidden: true);
      await controller.setCategory(PrivacyCategory.links, hidden: false);
      container.dispose();

      container = await build();
      final privacy = container.read(privacyControllerProvider);

      expect(privacy.enabled, isTrue);
      expect(privacy.hides(PrivacyCategory.names), isTrue);
      expect(privacy.hides(PrivacyCategory.links), isFalse);
      expect(privacy.hides(PrivacyCategory.addresses), isTrue);
    });

    test(
      'a category added after the choice was stored takes its default',
      () async {
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.withData({
              privacyEnabledKey: true,
              privacyCategoriesKey: <String>['addresses', 'secrets', 'links'],
            });
        container.dispose();
        container = await build();

        final privacy = container.read(privacyControllerProvider);

        expect(privacy.hides(PrivacyCategory.logs), isTrue);
        expect(privacy.hides(PrivacyCategory.rules), isTrue);
        expect(privacy.hides(PrivacyCategory.accessNames), isTrue);
        expect(privacy.hides(PrivacyCategory.deviceNames), isTrue);
        expect(privacy.hides(PrivacyCategory.names), isFalse);
      },
    );

    test('a category switched off after that stays off', () async {
      final controller = container.read(privacyControllerProvider.notifier);
      await controller.setEnabled(enabled: true);
      await controller.setCategory(PrivacyCategory.logs, hidden: false);
      container.dispose();

      container = await build();

      expect(
        container.read(privacyControllerProvider).hides(PrivacyCategory.logs),
        isFalse,
      );
    });

    group('the own set', () {
      const own = {
        PrivacyCategory.names,
        PrivacyCategory.groupNames,
        PrivacyCategory.logs,
      };

      test('outlives two presets and a restart', () async {
        final controller = container.read(privacyControllerProvider.notifier);
        await controller.setCategories(own);
        await controller.setCategories(PrivacyPreset.stream.categories);
        await controller.setCategories(PrivacyPreset.support.categories);
        container.dispose();

        container = await build();
        expect(container.read(privacyControllerProvider).own, own);
        await container.read(privacyControllerProvider.notifier).returnOwn();

        expect(container.read(privacyControllerProvider).categories, own);
      });

      test('chosen before it was remembered is taken at a preset', () async {
        await container
            .read(privacyControllerProvider.notifier)
            .setCategories(PrivacyPreset.support.categories);

        expect(
          container.read(privacyControllerProvider).own,
          PrivacySettings.defaultCategories,
        );
      });

      test('takes the default of a category added since, and keeps it once '
          'the known ones are written again', () async {
        SharedPreferencesAsyncPlatform.instance =
            InMemorySharedPreferencesAsync.withData({
              privacyCategoriesKey: <String>['addresses', 'secrets', 'links'],
              privacyOwnCategoriesKey: <String>['names'],
              privacyKnownCategoriesKey: [
                for (final category in PrivacyCategory.values)
                  if (category != PrivacyCategory.logs) category.name,
              ],
            });
        container.dispose();
        container = await build();
        await container
            .read(privacyControllerProvider.notifier)
            .setEnabled(enabled: true);
        container.dispose();

        container = await build();

        expect(container.read(privacyControllerProvider).own, {
          PrivacyCategory.names,
          PrivacyCategory.logs,
        });
      });
    });

    test('turning the mode off covers nothing, but forgets nothing', () async {
      final controller = container.read(privacyControllerProvider.notifier);
      await controller.setEnabled(enabled: true);
      await controller.setEnabled(enabled: false);

      final privacy = container.read(privacyControllerProvider);
      expect(privacy.hides(PrivacyCategory.secrets), isFalse);
      expect(privacy.categories.contains(PrivacyCategory.secrets), isTrue);
    });
  });

  group('the ban on screenshots', () {
    late _FakeSystemChannel system;

    Future<ProviderContainer> buildSecure() async {
      final preferences = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: appPreferenceKeys,
        ),
      );
      return ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          systemChannelProvider.overrideWithValue(system),
        ],
      );
    }

    setUp(() async {
      system = _FakeSystemChannel();
      container.dispose();
      container = await buildSecure();
    });

    test('it is off until it is asked for, and the window is told', () async {
      expect(container.read(secureScreenControllerProvider), isFalse);

      await container
          .read(secureScreenControllerProvider.notifier)
          .setEnabled(enabled: true);

      expect(system.secure, isTrue);
    });

    test(
      'a window that refused says so, and the next launch tries again',
      () async {
        system.takesSecure = false;
        await container
            .read(secureScreenControllerProvider.notifier)
            .setEnabled(enabled: true);

        expect(container.read(secureScreenControllerProvider), isTrue);
        expect(container.read(secureScreenRefusedProvider), isTrue);
        container.dispose();

        system = _FakeSystemChannel();
        container = await buildSecure();
        await container.read(secureScreenControllerProvider.notifier).apply();

        expect(system.secure, isTrue);
        expect(container.read(secureScreenRefusedProvider), isFalse);
      },
    );

    test('a launch tells the new window what was decided before', () async {
      await container
          .read(secureScreenControllerProvider.notifier)
          .setEnabled(enabled: true);
      container.dispose();

      system = _FakeSystemChannel();
      container = await buildSecure();
      expect(system.secure, isNull);

      await container.read(secureScreenControllerProvider.notifier).apply();

      expect(container.read(secureScreenControllerProvider), isTrue);
      expect(system.secure, isTrue);
    });
  });

  group('the notification on the lock screen', () {
    test('it is off until it is asked for, and it is remembered', () async {
      expect(container.read(lockScreenNotificationControllerProvider), isFalse);

      await container
          .read(lockScreenNotificationControllerProvider.notifier)
          .setHidden(hidden: true);

      expect(container.read(lockScreenNotificationControllerProvider), isTrue);
      expect(
        container
            .read(sharedPreferencesProvider)
            .getBool(lockScreenNotificationKey),
        isTrue,
      );
    });

    test('the streamer mode does not carry it', () async {
      await container
          .read(lockScreenNotificationControllerProvider.notifier)
          .setHidden(hidden: true);

      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: false);

      expect(container.read(lockScreenNotificationControllerProvider), isTrue);
    });
  });

  group('the server name outside the app', () {
    late FakeTunnelChannel channel;

    Future<ProviderContainer> hiding() async {
      channel = FakeTunnelChannel();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(
            await SharedPreferencesWithCache.create(
              cacheOptions: const SharedPreferencesWithCacheOptions(
                allowList: appPreferenceKeys,
              ),
            ),
          ),
          tunnelNotificationSupportedProvider.overrideWithValue(true),
          tunnelChannelProvider.overrideWithValue(channel),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(channel.dispose);
      await container
          .read(privacyControllerProvider.notifier)
          .setCategory(PrivacyCategory.notification, hidden: true);
      return container;
    }

    test('is handed to the platform at the start and with every switch of the '
        'streamer mode', () async {
      final container = await hiding();
      final privacy = container.read(privacyControllerProvider.notifier);
      container.listen(serverNameHidingProvider, (_, _) {});
      await pumpEventQueue();
      expect(channel.serverNameHides, [false]);

      await privacy.setEnabled(enabled: true);
      await pumpEventQueue();
      await privacy.setEnabled(enabled: false);
      await pumpEventQueue();

      expect(channel.serverNameHides, [false, true, false]);
    });

    test(
      'waits for the answer before the next word, which is the newest',
      () async {
        final container = await hiding();
        final privacy = container.read(privacyControllerProvider.notifier);
        channel.serverNameHeld = Completer<void>();
        container.listen(serverNameHidingProvider, (_, _) {});
        await pumpEventQueue();

        await privacy.setEnabled(enabled: true);
        await pumpEventQueue();
        expect(channel.serverNameHides, [false]);

        channel.serverNameHeld?.complete();
        await pumpEventQueue();
        expect(channel.serverNameHides, [false, true]);
      },
    );
  });

  group('the location of the server', () {
    test('it is off until it is asked for, and it is remembered', () async {
      expect(container.read(locationOverrideControllerProvider), isFalse);

      await container
          .read(locationOverrideControllerProvider.notifier)
          .setEnabled(enabled: true);

      expect(container.read(locationOverrideControllerProvider), isTrue);
      expect(
        container.read(sharedPreferencesProvider).getBool(locationOverrideKey),
        isTrue,
      );
    });

    Future<ProviderContainer> buildStatus({
      bool allowed = true,
      ProxyProfile proxy = ProxyProfile.disabled,
    }) async {
      final preferences = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: appPreferenceKeys,
        ),
      );
      return ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          ...TestStores().overrides,
          mockLocationAllowedProvider.overrideWith((ref) async => allowed),
          activeProxyProfileProvider.overrideWithValue(proxy),
        ],
      );
    }

    Future<LocationOverrideStatus> statusWith(
      ProviderContainer status, {
      ChosenIcon? icon,
    }) async {
      addTearDown(status.dispose);
      status.listen(locationOverrideStatusProvider, (_, _) {});
      await status.read(mockLocationAllowedProvider.future);
      await status.read(serversControllerProvider.future);
      await status
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: 'a',
              json: amneziaServerJson(),
            ).copyWith(icon: icon),
          );
      return status.read(locationOverrideStatusProvider);
    }

    test('a server with a flag is put at its capital', () async {
      final status = await buildStatus();

      expect(
        await statusWith(status, icon: const FlagIcon('de')),
        LocationOverrideStatus.ready,
      );
    });

    test('a server without one is said to have no country', () async {
      final status = await buildStatus();

      expect(await statusWith(status), LocationOverrideStatus.noCountry);
    });

    test('a proxy port is said to move no location', () async {
      final status = await buildStatus(
        proxy: const ProxyProfile(
          mode: ProxyMode.loopback,
          port: 1081,
          user: 'someone',
          password: 'secret',
        ),
      );

      expect(await statusWith(status), LocationOverrideStatus.viaProxy);
    });

    test('an app not chosen for mock locations hears that first', () async {
      final status = await buildStatus(allowed: false);

      expect(await statusWith(status), LocationOverrideStatus.notChosen);
    });

    testWidgets('the screen sends a device that has not chosen it to choose', (
      tester,
    ) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final system = _FakeSystemChannel();
      final channel = FakeTunnelChannel();
      addTearDown(channel.dispose);
      final preferences = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: appPreferenceKeys,
        ),
      );
      final screen = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          systemChannelProvider.overrideWithValue(system),
          ...TestService(channel: channel).overrides,
          ...TestStores().overrides,
          locationOverrideSupportedProvider.overrideWithValue(true),
        ],
      );
      addTearDown(screen.dispose);
      await screen
          .read(locationOverrideControllerProvider.notifier)
          .setEnabled(enabled: true);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 2400);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        UncontrolledProviderScope(container: screen, child: const VerqisApp()),
      );
      await tester.pumpAndSettle();
      screen.read(routerProvider).go(AppRoutes.privacy);
      await tester.pumpAndSettle();

      expect(find.text('Not chosen for mock locations'), findsOneWidget);

      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();

      expect(system.developerSettingsOpened, 1);
    });
  });

  group('the screen', () {
    Future<ProviderContainer> open(WidgetTester tester) => pumpScreen(
      tester,
      AppRoutes.privacy,
      window: const Size(1200, 2400),
      overrides: [
        systemChannelProvider.overrideWithValue(_FakeSystemChannel()),
      ],
    );

    Future<void> enable(WidgetTester tester, ProviderContainer screen) async {
      await screen
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await tester.pumpAndSettle();
    }

    Finder line(String category) => find.ancestor(
      of: find.text(category),
      matching: find.byType(AppPressable),
    );

    testWidgets('the presets and the sample fold away while the mode is off', (
      tester,
    ) async {
      final screen = await open(tester);

      expect(
        find.text('Covers what should not end up in a recording'),
        findsOneWidget,
      );
      expect(find.text('For support'), findsNothing);
      expect(find.text('Addresses and ports'), findsNothing);

      await enable(tester, screen);

      expect(find.text('Hiding 7 of 11'), findsOneWidget);
      expect(find.text('For support'), findsOneWidget);
      expect(find.text('Addresses and ports'), findsOneWidget);
    });

    testWidgets('a preset covers its categories', (tester) async {
      final screen = await open(tester);
      await enable(tester, screen);

      await tester.tap(find.text('For support'));
      await tester.pumpAndSettle();

      expect(
        screen.read(privacyControllerProvider).categories,
        PrivacyPreset.support.categories,
      );
      expect(find.text('Hiding 3 of 11'), findsOneWidget);
    });

    testWidgets('custom starts from what the preset covered', (tester) async {
      final screen = await open(tester);
      await screen
          .read(privacyControllerProvider.notifier)
          .setCategories(PrivacyPreset.stream.categories);
      await enable(tester, screen);

      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();

      expect(
        find.text('Your own set: press a line to hide or show it'),
        findsOneWidget,
      );
      expect(
        screen.read(privacyControllerProvider).categories,
        PrivacyPreset.stream.categories,
      );
    });

    testWidgets('the own set is offered back while a preset stands in for it', (
      tester,
    ) async {
      final screen = await open(tester);
      await enable(tester, screen);
      await tester.tap(line('Group names'));
      await tester.pumpAndSettle();
      final own = screen.read(privacyControllerProvider).categories;
      expect(find.text('Bring back your own set'), findsNothing);

      await tester.tap(find.text('For support'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bring back your own set'));
      await tester.pumpAndSettle();

      expect(screen.read(privacyControllerProvider).categories, own);
      expect(find.text('Bring back your own set'), findsNothing);
      expect(
        find.text('Your own set: press a line to hide or show it'),
        findsOneWidget,
      );
    });

    testWidgets('pressing a line of the sample hides or shows its category', (
      tester,
    ) async {
      final screen = await open(tester);
      await enable(tester, screen);
      expect(find.text('Work'), findsOneWidget, reason: 'a group name');

      await tester.tap(line('Group names'));
      await tester.pumpAndSettle();

      expect(
        screen
            .read(privacyControllerProvider)
            .hides(PrivacyCategory.groupNames),
        isTrue,
      );
      expect(find.text('Work'), findsNothing);
      expect(find.text(PrivateText.dotsFor('Work')), findsOneWidget);

      await tester.tap(line('Group names'));
      // Dots under the press wait out a double tap, which reveals them.
      await tester.pump(kDoubleTapTimeout);
      await tester.pumpAndSettle();

      expect(find.text('Work'), findsOneWidget);
    });

    testWidgets('a line that leaves a preset picks custom', (tester) async {
      final screen = await open(tester);
      await enable(tester, screen);
      await tester.tap(find.text('For support'));
      await tester.pumpAndSettle();

      await tester.tap(line('Server names'));
      await tester.pumpAndSettle();

      expect(
        find.text('Your own set: press a line to hide or show it'),
        findsOneWidget,
      );
      expect(find.text('Hiding 4 of 11'), findsOneWidget);
    });

    testWidgets('the sample is covered as the screens would be', (
      tester,
    ) async {
      final screen = await open(tester);
      await enable(tester, screen);

      expect(find.text('203.0.113.7:5182'), findsNothing);
      expect(
        find.text(PrivateText.dotsFor('203.0.113.7:5182')),
        findsOneWidget,
      );
    });

    testWidgets('holding a line of the sample reads it without switching it', (
      tester,
    ) async {
      final screen = await open(tester);
      await enable(tester, screen);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text(PrivateText.dotsFor('203.0.113.7:5182'))),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));
      expect(find.text('203.0.113.7:5182'), findsOneWidget);

      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.text('203.0.113.7:5182'), findsNothing);
      expect(
        screen.read(privacyControllerProvider).hides(PrivacyCategory.addresses),
        isTrue,
      );
    });

    testWidgets('a line of the sample is switched from the keyboard', (
      tester,
    ) async {
      final screen = await open(tester);
      await enable(tester, screen);

      Focus.of(tester.element(find.text('Group names'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(
        screen
            .read(privacyControllerProvider)
            .hides(PrivacyCategory.groupNames),
        isTrue,
      );
    });
  });

  group('covered text', () {
    Future<void> pumpText(WidgetTester tester) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: buildAppTheme(palette: AppColors.dark),
            home: const Scaffold(
              body: Center(
                child: PrivateText(
                  _address,
                  category: PrivacyCategory.addresses,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('a covered value is dots of its own length', (tester) async {
      await pumpText(tester);
      expect(find.text(_address), findsOneWidget);

      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await tester.pump();

      expect(find.text(_address), findsNothing);
      expect(find.text('•' * _address.length), findsOneWidget);
    });

    testWidgets('holding shows the value and letting go covers it', (
      tester,
    ) async {
      await pumpText(tester);
      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await tester.pump();

      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(PrivateText)),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));
      expect(find.text(_address), findsOneWidget);

      await gesture.up();
      await tester.pump();

      expect(find.text(_address), findsNothing);
    });
  });
}
