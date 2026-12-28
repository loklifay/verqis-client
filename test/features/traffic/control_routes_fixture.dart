import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/settings_profiles_codec.dart';
import 'package:verqis_client/data/traffic/control_routes.dart';
import 'package:verqis_client/data/traffic/list_checks_repository.dart';
import 'package:verqis_client/data/traffic/rule_list_format.dart';
import 'package:verqis_client/data/traffic/source_lists.dart';
import 'package:verqis_client/data/traffic/traffic_policy_codec.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/held_update.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/traffic/control_routes_providers.dart';
import 'package:verqis_client/features/traffic/list_checks_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const String portal = 'portal.example.org';

/// Two control names, of which a held update of [list] turns [portal] under the
/// profile «Work» alone.
final class ControlRoutesFixture {
  ControlRoutesFixture._(this.channel, this.policyStore, this.container);

  static const String groupId = 'public';
  static const String work = 'work';

  static final RuleGroup list = RuleGroup(
    id: groupId,
    name: 'Shared list',
    source: RuleSource(
      url: 'https://lists.example/names.txt',
      direction: RuleDirection.bypass,
      updatedAt: DateTime.now().subtract(const Duration(days: 4)),
    ),
  );

  static Future<ControlRoutesFixture> create({
    bool profiles = true,
    bool held = true,
    int moreProfiles = 0,
  }) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    await preferences.setBool(profilesEnabledKey, profiles);

    final standard = TrafficPolicy(
      rulesEnabled: true,
      groups: [list],
      rules: const [
        TrafficRule(
          kind: RuleKind.domain,
          value: 'bank.example',
          direction: RuleDirection.bypass,
        ),
      ],
      favorites: const ['bank.example'],
      controlRoutes: const {'bank.example': RuleDirection.bypass},
    );
    final own = TrafficPolicy(
      rulesEnabled: true,
      defaultDirection: RuleDirection.bypass,
      groups: [list],
      rules: const [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'example.org',
          direction: RuleDirection.tunnel,
        ),
      ],
      favorites: const [portal],
      controlRoutes: const {portal: RuleDirection.tunnel},
    );
    final policyStore = InMemorySecureStore(
      entries: {PolicyKeys.policy: encodeTrafficPolicy(standard)},
    );
    final lists = splitSourceRules(const [
      TrafficRule(
        kind: RuleKind.domain,
        value: portal,
        direction: RuleDirection.bypass,
      ),
      TrafficRule(
        kind: RuleKind.zone,
        value: 'other.example',
        direction: RuleDirection.bypass,
      ),
    ], RuleDirection.bypass);
    final set = ruleListSetOf(lists);
    final checksStore = InMemorySecureStore();
    if (held) {
      final now = DateTime.now();
      await ListChecksRepository(checksStore).save({
        groupId: ListCheck(
          checkedAt: now,
          held: HeldUpdate(
            set: set,
            digest: set.digest,
            since: now.subtract(const Duration(days: 2)),
            fetchedAt: now.subtract(const Duration(days: 1)),
          ),
        ),
      });
    }
    final indexes = {
      for (final (direction: _, :write) in lists.lists)
        write.description.digest: ?parseRuleList(write.file),
    };

    final channel = FakeTunnelChannel();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(
          trafficPolicy: policyStore,
          settingsProfiles: InMemorySecureStore(
            entries: storedProfilesDocument(
              SettingsProfiles(
                profiles: [
                  SettingsProfile(
                    id: work,
                    name: 'Work',
                    rules: own.session.rules,
                  ),
                  for (var index = 0; index < moreProfiles; index++)
                    SettingsProfile(
                      id: 'more$index',
                      name: 'Profile $index',
                      rules: standard.session.rules,
                    ),
                ],
              ),
            ),
          ),
          listChecks: checksStore,
        ).overrides,
        onDesktopHostProvider.overrideWithValue(false),
        nameRoutingProvider.overrideWithValue(true),
        controlReviewerProvider.overrideWithValue(
          (policies, {current = const [], arriving = const []}) async =>
              reviewControlRoutes(
                policies,
                (digest) => indexes[digest],
                current: current,
                arriving: arriving,
              ),
        ),
      ],
    );
    return ControlRoutesFixture._(channel, policyStore, container);
  }

  final FakeTunnelChannel channel;
  final InMemorySecureStore policyStore;
  final ProviderContainer container;

  TrafficPolicy get policy =>
      container.read(trafficPolicyControllerProvider).value ??
      TrafficPolicy.empty;

  ListCheck? get check =>
      container.read(listChecksControllerProvider).value?[groupId];

  Future<void> dispose() async {
    container.dispose();
    await channel.dispose();
  }
}
