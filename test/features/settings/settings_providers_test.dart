import 'dart:async';
import 'dart:typed_data';

import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/logging/app_logger.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/settings/notification_parts.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/tunnel/fake_tunnel_channel.dart';

const AppLogger _logger = AppLogger('test');

final class _FakeSystemChannel extends SystemChannelDefaults {
  _FakeSystemChannel({required this.keepsLanguage});

  final bool keepsLanguage;
  String? kept;
  final List<String?> told = [];
  final List<bool> autoConnects = [];

  /// Thrown at the next autoconnect write instead of keeping it.
  AppFailure? autoConnectRefusal;

  /// Holds the write of an autoconnect until completed.
  Completer<void>? keepingAutoConnect;

  @override
  Future<bool> setAutoConnect({required bool enabled}) async {
    await keepingAutoConnect?.future;
    final refused = autoConnectRefusal;
    autoConnectRefusal = null;
    if (refused != null) throw refused;
    autoConnects.add(enabled);
    return true;
  }

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  /// Holds the answer about the kept language until completed.
  Completer<void>? answering;

  @override
  Future<({String? languageCode})?> appLanguage() async {
    final asked = kept;
    await answering?.future;
    return keepsLanguage ? (languageCode: asked) : null;
  }

  /// Holds the write of a language until completed.
  Completer<void>? taking;

  /// Thrown at the next write instead of keeping it.
  AppFailure? refusal;

  @override
  Future<bool> setAppLanguage(String? languageCode) async {
    told.add(languageCode);
    await taking?.future;
    final refused = refusal;
    if (refused != null) throw refused;
    if (keepsLanguage) kept = languageCode;
    return true;
  }
}

void main() {
  late FakeTunnelChannel channel;
  late _FakeSystemChannel system;
  late ProviderContainer container;

  Future<ProviderContainer> build() async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    return ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        tunnelChannelProvider.overrideWithValue(channel),
        systemChannelProvider.overrideWithValue(system),
      ],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    AppLogger.minimumLevel = LogLevel.debug;
    channel = FakeTunnelChannel();
    system = _FakeSystemChannel(keepsLanguage: false);
    container = await build();
  });

  tearDown(() async {
    AppLogger.enabled = false;
    container.dispose();
    await channel.dispose();
  });

  group('logging', () {
    test(
      'is not kept until it is switched on, and stops when it is off',
      () async {
        expect(container.read(loggingEnabledControllerProvider), isFalse);

        _logger.warning('before');
        expect(
          AppLogger.recent,
          isEmpty,
          reason: 'a fresh install wrote a log',
        );

        await container
            .read(loggingEnabledControllerProvider.notifier)
            .set(enabled: true);
        _logger.warning('while on');
        expect(AppLogger.recent, isNotEmpty);

        await container
            .read(loggingEnabledControllerProvider.notifier)
            .set(enabled: false);

        expect(AppLogger.recent, isEmpty, reason: 'what was written stays');
        _logger.warning('after');
        expect(AppLogger.recent, isEmpty, reason: 'the switch is not honoured');
      },
    );

    test('the switch reaches the tunnel as well as the app', () async {
      await container
          .read(loggingEnabledControllerProvider.notifier)
          .set(enabled: false);

      expect(channel.savingLogs, isFalse);
    });

    test('the choice survives a restart', () async {
      await container
          .read(loggingEnabledControllerProvider.notifier)
          .set(enabled: false);
      container.dispose();

      container = await build();

      expect(container.read(loggingEnabledControllerProvider), isFalse);
      expect(AppLogger.enabled, isFalse);
    });

    Future<void> keptSince(Duration ago) async {
      final preferences = container.read(sharedPreferencesProvider);
      await preferences.setBool(loggingEnabledKey, true);
      await preferences.setString(
        loggingSinceKey,
        DateTime.now().subtract(ago).toIso8601String(),
      );
      container.dispose();
      container = await build();
    }

    test('the lifetime is two weeks until another is chosen, and that one '
        'survives a restart', () async {
      expect(
        container.read(loggingLifetimeControllerProvider),
        LoggingLifetime.twoWeeks,
      );

      await container
          .read(loggingLifetimeControllerProvider.notifier)
          .set(LoggingLifetime.day);
      container.dispose();
      container = await build();

      expect(
        container.read(loggingLifetimeControllerProvider),
        LoggingLifetime.day,
      );
    });

    test(
      'a lifetime changed while the log is on counts from the change',
      () async {
        await keptSince(const Duration(days: 10));
        final before = DateTime.now();

        await container
            .read(loggingLifetimeControllerProvider.notifier)
            .set(LoggingLifetime.week);

        final until = container.read(loggingUntilProvider);
        expect(until, isNotNull);
        expect(
          until?.isBefore(before.add(const Duration(days: 7))),
          isFalse,
          reason: 'the week was counted from the day the log was switched on',
        );
        expect(channel.savingLogs, isTrue);
        expect(channel.savingLogsUntil, until);
      },
    );

    test('a lifetime changed while the log is off starts nothing', () async {
      await container
          .read(loggingLifetimeControllerProvider.notifier)
          .set(LoggingLifetime.hour);

      expect(container.read(loggingEnabledControllerProvider), isFalse);
      expect(container.read(loggingSinceProvider), isNull);
      expect(channel.savingLogs, isFalse);
    });

    test('a log past the lifetime chosen is dropped up to its end', () async {
      await container
          .read(loggingLifetimeControllerProvider.notifier)
          .set(LoggingLifetime.day);
      await keptSince(const Duration(days: 2));
      final until = container.read(loggingUntilProvider);

      await container
          .read(loggingEnabledControllerProvider.notifier)
          .expireIfStale();

      expect(container.read(loggingEnabledControllerProvider), isFalse);
      expect(channel.logsExpired, [until]);
      expect(channel.logsCleared, 0);
    });

    test('a log the platform would not drop is still switched off', () async {
      await keptSince(const Duration(days: 20));
      channel.clearFailure = const TunnelFailure(
        TunnelFailureReason.serviceUnavailable,
      );

      await container
          .read(loggingEnabledControllerProvider.notifier)
          .expireIfStale();

      expect(container.read(loggingEnabledControllerProvider), isFalse);
    });

    test(
      'a log with no end date is never dropped and tells no deadline',
      () async {
        await container
            .read(loggingLifetimeControllerProvider.notifier)
            .set(LoggingLifetime.unlimited);
        await keptSince(const Duration(days: 400));

        await container
            .read(loggingEnabledControllerProvider.notifier)
            .expireIfStale();

        expect(container.read(loggingEnabledControllerProvider), isTrue);
        expect(container.read(loggingUntilProvider), isNull);
        expect(channel.logsCleared, 0);
        expect(channel.savingLogs, isTrue);
        expect(channel.savingLogsUntil, isNull);
        expect(AppLogger.enabledUntil, isNull);
      },
    );

    test('the size limit reaches the tunnel with the switch, and its change '
        'on its own', () async {
      await container
          .read(loggingEnabledControllerProvider.notifier)
          .set(enabled: true);
      expect(channel.savingLogsLimit, LogSizeLimit.standard.bytes);

      await container
          .read(logSizeLimitControllerProvider.notifier)
          .set(LogSizeLimit.halfMegabyte);

      expect(channel.savingLogs, isTrue);
      expect(channel.savingLogsLimit, 512 * 1024);
    });
  });

  group('autoconnect', () {
    test('is off until it is asked for, and then remembered', () async {
      expect(container.read(autoConnectControllerProvider), isFalse);

      await container
          .read(autoConnectControllerProvider.notifier)
          .set(enabled: true);
      container.dispose();

      container = await build();
      expect(container.read(autoConnectControllerProvider), isTrue);
    });

    test('every change reaches the platform', () async {
      final controller = container.read(autoConnectControllerProvider.notifier);

      await controller.set(enabled: true);
      await controller.set(enabled: false);

      expect(system.autoConnects, [true, false]);
    });

    test('the platform is told again at start, after a refusal too', () async {
      system.autoConnectRefusal = const PlatformFailure(
        PlatformFailureReason.callFailed,
      );
      await container
          .read(autoConnectControllerProvider.notifier)
          .set(enabled: true);
      expect(system.autoConnects, isEmpty);
      expect(container.read(autoConnectControllerProvider), isTrue);
      container.dispose();

      container = await build();
      await container.read(autoConnectControllerProvider.notifier).apply();

      expect(system.autoConnects, [true]);
    });

    test('a refusal stands until the platform takes the choice', () async {
      final controller = container.read(autoConnectControllerProvider.notifier);
      system.autoConnectRefusal = const PlatformFailure(
        PlatformFailureReason.callFailed,
      );

      await controller.set(enabled: true);
      expect(container.read(autoConnectRefusedProvider), isTrue);

      await controller.apply();
      expect(system.autoConnects, [true]);
      expect(container.read(autoConnectRefusedProvider), isFalse);
    });

    test('a slow start never tells an older choice after a newer', () async {
      final controller = container.read(autoConnectControllerProvider.notifier);
      final held = system.keepingAutoConnect = Completer();

      final started = controller.apply();
      await pumpEventQueue();
      system.keepingAutoConnect = null;
      final chosen = controller.set(enabled: true);
      await pumpEventQueue();
      expect(system.autoConnects, isEmpty);

      held.complete();
      await Future.wait([started, chosen]);
      expect(system.autoConnects, [false, true]);
    });
  });

  group('notification parts', () {
    test('are the defaults until changed, and then remembered', () async {
      expect(
        container.read(notificationPartsControllerProvider),
        const NotificationParts(),
      );

      await container
          .read(notificationPartsControllerProvider.notifier)
          .set(const NotificationParts(speed: false, pingSeconds: 45));
      container.dispose();

      container = await build();
      expect(
        container.read(notificationPartsControllerProvider),
        const NotificationParts(speed: false, pingSeconds: 45),
      );
    });

    test('keep the ping interval within its bounds', () {
      const parts = NotificationParts();

      expect(parts.copyWith(pingSeconds: 1).pingSeconds, 5);
      expect(parts.copyWith(pingSeconds: 600).pingSeconds, 60);
    });
  });

  group('language', () {
    test('follows the system until one is chosen', () async {
      expect(container.read(languageControllerProvider), AppLanguage.system);
      expect(AppLanguage.system.locale, isNull);

      await container
          .read(languageControllerProvider.notifier)
          .select(AppLanguage.russian);
      container.dispose();

      container = await build();
      expect(container.read(languageControllerProvider), AppLanguage.russian);
      expect(
        container.read(languageControllerProvider).locale?.languageCode,
        'ru',
      );
    });

    test(
      'a choice is handed to the platform for what it draws itself',
      () async {
        await container
            .read(languageControllerProvider.notifier)
            .select(AppLanguage.german);

        expect(system.told, ['de']);
      },
    );

    /// Below Android 13 the platform keeps no per-application language.
    test('where the system keeps none, the start hands it ours', () async {
      await container
          .read(languageControllerProvider.notifier)
          .select(AppLanguage.japanese);
      system.told.clear();

      await container.read(languageControllerProvider.notifier).apply();

      expect(system.told, ['ja']);
      expect(container.read(languageControllerProvider), AppLanguage.japanese);
    });

    test(
      'where the system keeps one, what it keeps wins and is kept',
      () async {
        system = _FakeSystemChannel(keepsLanguage: true)..kept = 'uk';
        container.dispose();
        container = await build();
        await container.read(languageControllerProvider.notifier).apply();

        expect(
          container.read(languageControllerProvider),
          AppLanguage.ukrainian,
        );
        expect(system.told, isEmpty);
        container.dispose();

        container = await build();
        expect(
          container.read(languageControllerProvider),
          AppLanguage.ukrainian,
        );
      },
    );

    test(
      'a choice made while the system answers outlives its answer',
      () async {
        system = _FakeSystemChannel(keepsLanguage: true)
          ..kept = 'uk'
          ..answering = Completer<void>();
        container.dispose();
        container = await build();
        final controller = container.read(languageControllerProvider.notifier);

        final applied = controller.apply();
        await controller.select(AppLanguage.german);
        system.answering?.complete();
        await applied;

        expect(container.read(languageControllerProvider), AppLanguage.german);
        expect(system.kept, 'de');
        container.dispose();

        container = await build();
        expect(container.read(languageControllerProvider), AppLanguage.german);
      },
    );

    test(
      'a choice still on its way to the platform outlives its old answer',
      () async {
        system = _FakeSystemChannel(keepsLanguage: true)
          ..kept = 'uk'
          ..taking = Completer<void>();
        container.dispose();
        container = await build();
        final controller = container.read(languageControllerProvider.notifier);

        final selected = controller.select(AppLanguage.german);
        await Future<void>.delayed(Duration.zero);
        final applied = controller.apply();
        system.taking?.complete();
        await Future.wait([selected, applied]);

        expect(container.read(languageControllerProvider), AppLanguage.german);
        expect(system.kept, 'de');
      },
    );

    test('a choice the platform refused can be made again', () async {
      system = _FakeSystemChannel(keepsLanguage: true)
        ..kept = 'uk'
        ..refusal = const PlatformFailure(PlatformFailureReason.callFailed);
      container.dispose();
      container = await build();
      final controller = container.read(languageControllerProvider.notifier);
      await controller.select(AppLanguage.german);

      system.refusal = null;
      await controller.select(AppLanguage.german);

      expect(system.told, ['de', 'de']);
      expect(system.kept, 'de');
    });

    test('a refused choice is handed over again after a restart, not taken '
        'back', () async {
      system = _FakeSystemChannel(keepsLanguage: true)
        ..kept = 'uk'
        ..refusal = const PlatformFailure(PlatformFailureReason.callFailed);
      container.dispose();
      container = await build();
      await container
          .read(languageControllerProvider.notifier)
          .select(AppLanguage.german);
      container.dispose();

      system.refusal = null;
      container = await build();
      await container.read(languageControllerProvider.notifier).apply();

      expect(container.read(languageControllerProvider), AppLanguage.german);
      expect(system.kept, 'de');
      container.dispose();

      system.kept = 'uk';
      container = await build();
      await container.read(languageControllerProvider.notifier).apply();
      expect(
        container.read(languageControllerProvider),
        AppLanguage.ukrainian,
        reason: 'once taken, a choice made in the system wins again',
      );
    });

    test('a refused choice is handed over again, not taken back', () async {
      system = _FakeSystemChannel(keepsLanguage: true)
        ..kept = 'uk'
        ..refusal = const PlatformFailure(PlatformFailureReason.callFailed);
      container.dispose();
      container = await build();
      final controller = container.read(languageControllerProvider.notifier);
      await controller.select(AppLanguage.german);

      system.refusal = null;
      await controller.apply();

      expect(container.read(languageControllerProvider), AppLanguage.german);
      expect(system.kept, 'de');
    });

    test(
      'the device language chosen in the system settings is followed',
      () async {
        await container
            .read(languageControllerProvider.notifier)
            .select(AppLanguage.french);
        system = _FakeSystemChannel(keepsLanguage: true);
        container.dispose();
        container = await build();

        await container.read(languageControllerProvider.notifier).apply();

        expect(container.read(languageControllerProvider), AppLanguage.system);
      },
    );
  });
}
