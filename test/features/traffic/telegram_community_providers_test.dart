import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/traffic/telegram_check.dart';
import 'package:verqis_client/data/traffic/telegram_community.dart';
import 'package:verqis_client/domain/traffic/telegram_endpoints.dart';
import 'package:verqis_client/domain/traffic/telegram_relay.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/telegram_community_providers.dart';
import 'package:verqis_client/features/traffic/telegram_relay_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late SharedPreferencesWithCache preferences;
  late int asked;
  late List<String>? answer;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    asked = 0;
    answer = const ['one.example', 'two.example', 'three.example'];
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        telegramCommunityFetchProvider.overrideWithValue(() async {
          asked++;
          return answer;
        }),
      ],
    );
  });

  tearDown(() => container.dispose());

  Future<void> refresh() => container
      .read(telegramCommunityDomainsControllerProvider.notifier)
      .refreshIfDue();

  Future<void> turnOn() => container
      .read(dpiTelegramCommunityControllerProvider.notifier)
      .set(enabled: true);

  test('a device that never turned the list on never asks for it', () async {
    await refresh();

    expect(asked, 0);
    expect(container.read(telegramEndpointsProvider), TelegramEndpoints.none);
  });

  test('turned on, the built-in list applies until a fetched one', () async {
    await container.read(dpiTelegramFrontingControllerProvider.notifier).set(
      const ['Own.Example '],
    );
    await container.read(dpiTelegramWorkersControllerProvider.notifier).set(
      const ['relay.someone.workers.dev'],
    );
    await turnOn();

    expect(
      container.read(telegramEndpointsProvider),
      TelegramEndpoints(
        fronting: const ['own.example'],
        workers: const ['relay.someone.workers.dev'],
        community: bundledTelegramCommunity,
      ),
    );

    await refresh();

    expect(asked, 1);
    expect(container.read(telegramEndpointsProvider).community, [
      'one.example',
      'two.example',
      'three.example',
    ]);
    expect(preferences.getStringList(dpiTelegramCommunityDomainsKey), [
      'one.example',
      'two.example',
      'three.example',
    ]);
  });

  test('once a day, and a failure is asked again on the next tick', () async {
    await turnOn();
    answer = null;

    await refresh();
    await refresh();

    expect(asked, 2);
    expect(
      container.read(telegramCommunityDomainsControllerProvider),
      bundledTelegramCommunity,
    );

    answer = const ['one.example', 'two.example', 'three.example'];
    await refresh();
    await refresh();

    expect(asked, 3);
  });

  test('the check asks with the endpoints given to everything else', () async {
    const given = TelegramEndpoints(
      fronting: ['own.example'],
      workers: [],
      community: [],
    );
    final check = _RecordingTelegramCheck();
    final checking = ProviderContainer(
      overrides: [
        telegramEndpointsProvider.overrideWithValue(given),
        telegramCheckProvider.overrideWithValue(check),
      ],
    );
    addTearDown(checking.dispose);
    checking.listen(telegramCheckControllerProvider, (_, _) {});

    await checking.read(telegramCheckControllerProvider.notifier).run();

    expect(check.asked, [given]);
  });

  test(
    'turned off while a fetch is on its way, the list is left out',
    () async {
      await turnOn();
      container.listen(telegramEndpointsProvider, (_, _) {});
      final refreshing = refresh();
      await container
          .read(dpiTelegramCommunityControllerProvider.notifier)
          .set(enabled: false);

      await refreshing;

      expect(asked, 1);
      expect(container.read(telegramEndpointsProvider), TelegramEndpoints.none);
    },
  );
}

final class _RecordingTelegramCheck implements TelegramCheck {
  final List<TelegramEndpoints> asked = [];

  @override
  Future<Result<TelegramCheckOutcome>> check(
    TelegramEndpoints endpoints,
  ) async {
    asked.add(endpoints);
    return const Result.success(TelegramCheckOutcome([]));
  }
}
