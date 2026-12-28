import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/settings/settings_profiles_codec.dart';
import 'package:verqis_client/data/settings/settings_profiles_repository.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/session_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

import '../storage/in_memory_secure_store.dart';

void main() {
  group('the profiles on disk', () {
    test('survive a round trip with their sections and assignments', () {
      const profiles = SettingsProfiles(
        profiles: [
          SettingsProfile(
            id: 'p1',
            name: 'Work',
            icon: FlagIcon('de'),
            rules: SessionRules(
              rulesEnabled: true,
              defaultDirection: RuleDirection.bypass,
            ),
            apps: SessionApps(appPackages: ['org.mozilla.firefox']),
            dns: SessionDns(primaryDns: '10.0.0.53', tunnelOnlyDns: true),
            network: SessionNetwork(ipv6: Ipv6Mode.bypass, mtu: 1280),
          ),
          SettingsProfile(id: 'p2', name: 'Home'),
        ],
        servers: {'s1': 'p1'},
        groups: {'g1': 'p2'},
      );

      final read = decodeSettingsProfiles(encodeSettingsProfiles(profiles));
      final work = read.byId('p1');

      expect(read.profiles.map((profile) => profile.name), ['Work', 'Home']);
      expect(work?.icon?.storedValue, const FlagIcon('de').storedValue);
      expect(work?.rules?.defaultDirection, RuleDirection.bypass);
      expect(work?.apps?.appPackages, ['org.mozilla.firefox']);
      expect(work?.dns?.tunnelOnlyDns, isTrue);
      expect(work?.network?.ipv6, Ipv6Mode.bypass);
      expect(work?.network?.mtu, 1280);
      expect(read.byId('p2')?.owns(ProfileSection.rules), isFalse);
      expect(read.servers, {'s1': 'p1'});
      expect(read.groups, {'g1': 'p2'});
    });

    test('an empty document is no profiles, not an error', () {
      final read = decodeSettingsProfiles(const {});

      expect(read.profiles, isEmpty);
      expect(read.servers, isEmpty);
    });

    test('a profile without an id or a repeated one is dropped', () {
      final read = decodeSettingsProfiles(const {
        'profiles': [
          {'name': 'Nameless id'},
          {'id': 'p1', 'name': 'First'},
          {'id': 'p1', 'name': 'Second'},
        ],
      });

      expect(read.profiles.single.name, 'First');
    });

    test('an MTU out of range reads as the protocol\'s own', () {
      final read = decodeSettingsProfiles(const {
        'profiles': [
          {
            'id': 'p1',
            'name': 'Work',
            'network': {'ipv6': 'bypass', 'mtu': 20},
          },
        ],
      });

      expect(read.byId('p1')?.network?.mtu, isNull);
    });

    test('an edit starts from what is stored now', () async {
      final repository = SettingsProfilesRepository(InMemorySecureStore());

      await repository.update(
        (profiles) => const SettingsProfiles(
          profiles: [SettingsProfile(id: 'p1', name: 'Work')],
        ),
      );
      final updated = await repository.update(
        (profiles) => SettingsProfiles(
          profiles: profiles.profiles,
          servers: const {'s1': 'p1'},
        ),
      );

      expect(updated, isA<Success<SettingsProfiles>>());
      final loaded = await repository.load();
      expect(switch (loaded) {
        Success(:final value) => value.forServer('s1')?.name,
        Failure() => null,
      }, 'Work');
    });
  });
}
