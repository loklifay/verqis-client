import 'dart:io';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/features/settings/external_control_providers.dart';
import 'package:verqis_client/features/settings/external_control_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

/// Refuses every write while [refusing], as a full disk does.
final class _Preferences extends InMemorySharedPreferencesAsync {
  _Preferences() : super.empty();

  bool refusing = false;

  @override
  Future<bool> setBool(
    String key,
    bool value,
    SharedPreferencesOptions options,
  ) => refusing
      ? throw PlatformException(code: 'disk-full')
      : super.setBool(key, value, options);

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) => refusing
      ? throw PlatformException(code: 'disk-full')
      : super.setString(key, value, options);
}

final class _FakeSystemChannel extends SystemChannelDefaults {
  final List<({bool enabled, String secret})> told = [];

  /// How many writes to refuse before taking one.
  int refusals = 0;

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<bool> setExternalControl({
    required bool enabled,
    required String secret,
  }) async {
    if (refusals > 0) {
      refusals--;
      return false;
    }
    told.add((enabled: enabled, secret: secret));
    return true;
  }
}

void main() {
  late ProviderContainer container;
  late _FakeSystemChannel system;

  Future<ProviderContainer> build() async {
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
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    system = _FakeSystemChannel();
    container = await build();
  });

  tearDown(() => container.dispose());

  test('a fresh install accepts nothing and holds no secret', () {
    final settings = container.read(externalControlControllerProvider);

    expect(settings.enabled, isFalse);
    expect(settings.secret, isEmpty);
  });

  test('turning it on makes a secret and hands both to the platform', () async {
    await container
        .read(externalControlControllerProvider.notifier)
        .set(enabled: true);

    final settings = container.read(externalControlControllerProvider);
    expect(settings.enabled, isTrue);
    expect(settings.secret, hasLength(secretLength));
    expect(system.told.last.enabled, isTrue);
    expect(system.told.last.secret, settings.secret);
  });

  test('the secret survives being switched off and on', () async {
    final controller = container.read(
      externalControlControllerProvider.notifier,
    );
    await controller.set(enabled: true);
    final secret = container.read(externalControlControllerProvider).secret;

    await controller.set(enabled: false);
    await controller.set(enabled: true);

    expect(container.read(externalControlControllerProvider).secret, secret);
  });

  test('the switch and the secret survive a restart', () async {
    await container
        .read(externalControlControllerProvider.notifier)
        .set(enabled: true);
    final secret = container.read(externalControlControllerProvider).secret;
    container.dispose();

    container = await build();
    final settings = container.read(externalControlControllerProvider);
    expect(settings.enabled, isTrue);
    expect(settings.secret, secret);
  });

  test('a new secret replaces the old one and reaches the platform', () async {
    final controller = container.read(
      externalControlControllerProvider.notifier,
    );
    await controller.set(enabled: true);
    final first = container.read(externalControlControllerProvider).secret;

    await controller.regenerate();

    final second = container.read(externalControlControllerProvider).secret;
    expect(second, isNot(first));
    expect(second, hasLength(secretLength));
    expect(system.told.last.secret, second);
    expect(
      container.read(externalControlControllerProvider).enabled,
      isTrue,
      reason: 'a new secret is not a way of switching the feature off',
    );
  });

  test('a switch-off the platform refused stays on, here and after a '
      'restart, until it is taken', () async {
    final controller = container.read(
      externalControlControllerProvider.notifier,
    );
    await controller.set(enabled: true);
    final secret = container.read(externalControlControllerProvider).secret;
    system.refusals = 1;

    expect(await controller.set(enabled: false), isA<Failure<void>>());
    expect(container.read(externalControlControllerProvider).enabled, isTrue);
    container.dispose();
    container = await build();
    expect(container.read(externalControlControllerProvider).enabled, isTrue);

    expect(
      await container
          .read(externalControlControllerProvider.notifier)
          .set(enabled: false),
      isA<Success<void>>(),
    );
    expect(system.told.last, (enabled: false, secret: secret));
  });

  test('a change the preferences refused reaches nothing, so a restart '
      'pushes what the platform already holds', () async {
    final preferences = _Preferences();
    SharedPreferencesAsyncPlatform.instance = preferences;
    container.dispose();
    container = await build();
    final controller = container.read(
      externalControlControllerProvider.notifier,
    );
    await controller.set(enabled: true);
    final secret = container.read(externalControlControllerProvider).secret;
    preferences.refusing = true;

    expect(await controller.set(enabled: false), isA<Failure<void>>());
    expect(await controller.regenerate(), isA<Failure<void>>());
    expect(system.told.last, (enabled: true, secret: secret));

    preferences.refusing = false;
    container.dispose();
    container = await build();
    await container.read(externalControlControllerProvider.notifier).apply();
    expect(system.told.last, (enabled: true, secret: secret));
    expect(
      container.read(externalControlControllerProvider),
      ExternalControlSettings(enabled: true, secret: secret),
    );
  });

  test('a refused new secret leaves the old one in force', () async {
    final controller = container.read(
      externalControlControllerProvider.notifier,
    );
    await controller.set(enabled: true);
    final secret = container.read(externalControlControllerProvider).secret;
    system.refusals = 1;

    expect(await controller.regenerate(), isA<Failure<void>>());

    expect(container.read(externalControlControllerProvider).secret, secret);
    expect(system.told.last.secret, secret);
  });

  test('changes begun together reach the platform in order', () async {
    final controller = container.read(
      externalControlControllerProvider.notifier,
    );
    await controller.set(enabled: true);

    await Future.wait([
      controller.regenerate(),
      controller.set(enabled: false),
    ]);

    final settings = container.read(externalControlControllerProvider);
    expect(settings.enabled, isFalse);
    expect(system.told.last, (enabled: false, secret: settings.secret));
    expect(system.told[system.told.length - 2].secret, settings.secret);
  });

  test('the platform is told again at start', () async {
    await container
        .read(externalControlControllerProvider.notifier)
        .set(enabled: true);
    system.told.clear();

    await container.read(externalControlControllerProvider.notifier).apply();

    expect(system.told, hasLength(1));
    expect(system.told.single.enabled, isTrue);
  });

  test('two secrets in a row are not the same string', () {
    expect(newSecret(), isNot(newSecret()));
  });

  test('the command names the package Gradle builds', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();

    expect(gradle, contains('applicationId = "$androidApplicationId"'));
    expect(gradle, contains('applicationIdSuffix = "$androidDebugSuffix"'));
  });

  group('the screen', () {
    Future<ProviderContainer> app(WidgetTester tester) async {
      final preferences = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: appPreferenceKeys,
        ),
      );
      final channel = FakeTunnelChannel();
      addTearDown(channel.dispose);
      final screen = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          ...TestStores().overrides,
          ...TestService(channel: channel).overrides,
          systemChannelProvider.overrideWithValue(system),
        ],
      );
      addTearDown(screen.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 2000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(container: screen, child: const VerqisApp()),
      );
      await tester.pumpAndSettle();
      screen.read(routerProvider).go(AppRoutes.externalControl);
      await tester.pumpAndSettle();
      return screen;
    }

    testWidgets('the stage folds the secret away while commands are refused', (
      tester,
    ) async {
      final screen = await app(tester);

      expect(find.text('Commands are not accepted'), findsOneWidget);
      expect(find.text('Secret'), findsNothing);

      await tester.tap(find.text('Accept commands'));
      await tester.pumpAndSettle();

      expect(
        find.text('Commands with the secret are accepted'),
        findsOneWidget,
      );
      expect(
        find.text(screen.read(externalControlControllerProvider).secret),
        findsOneWidget,
      );
    });

    testWidgets('a new secret is made only once the button is held', (
      tester,
    ) async {
      final screen = await app(tester);
      await screen
          .read(externalControlControllerProvider.notifier)
          .set(enabled: true);
      await tester.pumpAndSettle();
      final before = screen.read(externalControlControllerProvider).secret;
      final regenerate = find.text('New secret');
      await tester.ensureVisible(regenerate);
      await tester.pumpAndSettle();

      await tester.tap(regenerate);
      await tester.pumpAndSettle();
      expect(screen.read(externalControlControllerProvider).secret, before);

      await tester.holdToConfirm(regenerate);
      await tester.pumpAndSettle();

      expect(
        screen.read(externalControlControllerProvider).secret,
        isNot(before),
      );
    });
  });
}
