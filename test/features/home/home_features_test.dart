import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/home/home_features.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';

import '../../data/storage/test_stores.dart';

void main() {
  late SharedPreferencesWithCache preferences;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
  });

  bool? splits(TrafficPolicy policy) {
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestStores().overrides,
        activeTrafficPolicyProvider.overrideWithValue(policy),
        onDesktopHostProvider.overrideWithValue(true),
      ],
    );
    addTearDown(container.dispose);
    return container
        .read(homeFeaturesProvider)
        .singleWhere((state) => state.feature == HomeFeature.splitTunneling)
        .on;
  }

  test('an «only these» list of nobody is not lit as split tunnelling', () {
    TrafficPolicy only(List<String> paths) => TrafficPolicy(
      appsEnabled: true,
      appsMode: AppsMode.onlyListed,
      appPaths: paths,
    );

    expect(splits(only(const [r'C:\mail.exe'])), isTrue);
    expect(splits(only(const [])), isFalse);
  });
}
