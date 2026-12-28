import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/poll.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/domain/traffic/rule_source.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/list_upkeep.dart';
import 'package:verqis_client/features/traffic/telegram_community_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/storage/in_memory_secure_store.dart';

void main() {
  late ProviderContainer container;
  late List<Uri> listsAsked;
  late int telegramAsked;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    listsAsked = [];
    telegramAsked = 0;
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        settingsProfilesStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        listChecksStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        trafficPolicyStoreProvider.overrideWith(
          (ref) async => InMemorySecureStore(),
        ),
        ruleSourceFetchProvider.overrideWithValue((url) async {
          listsAsked.add(url);
          return (body: null, failure: RuleSourceFailure.unreachable);
        }),
        tunnelIsUpProvider.overrideWithValue(true),
        telegramCommunityFetchProvider.overrideWithValue(() async {
          telegramAsked++;
          return const ['one.example'];
        }),
      ],
    );
    await container
        .read(dpiTelegramCommunityControllerProvider.notifier)
        .set(enabled: true);
    await container.read(trafficPolicyControllerProvider.future);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .addRuleSource(
          name: 'Public',
          source: const RuleSource(
            url: 'https://example.org/list.txt',
            direction: RuleDirection.bypass,
          ),
        );
    listsAsked.clear();
  });

  tearDown(() => container.dispose());

  test('without a tick both lists are asked once at start', () async {
    container.read(listUpkeepProvider.notifier).start();

    expect(
      await pollUntil(
        const Duration(seconds: 5),
        const Duration(milliseconds: 5),
        () => listsAsked.isNotEmpty && telegramAsked > 0,
      ),
      isTrue,
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(listsAsked, hasLength(1));
    expect(telegramAsked, 1);
  });

  test('a list that does not arrive leaves the other to', () async {
    container.read(listUpkeepProvider.notifier).start();

    expect(
      await pollUntil(
        const Duration(seconds: 5),
        const Duration(milliseconds: 5),
        () =>
            container.read(telegramCommunityDomainsControllerProvider).length ==
            1,
      ),
      isTrue,
    );
    expect(listsAsked, hasLength(1));
  });
}
