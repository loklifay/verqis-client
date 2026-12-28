import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/connection/ipv6_mode.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/session_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

const SettingsProfile _work = SettingsProfile(id: 'p1', name: 'Work');
const SettingsProfile _home = SettingsProfile(id: 'p2', name: 'Home');

void main() {
  group('which profile a server runs under', () {
    const profiles = SettingsProfiles(
      profiles: [_work, _home],
      servers: {'s1': 'p1'},
      groups: {'g1': 'p2'},
    );

    test('its own profile outranks its group\'s', () {
      expect(profiles.forServer('s1', groupId: 'g1')?.id, 'p1');
    });

    test('a server without one takes its group\'s', () {
      expect(profiles.forServer('s2', groupId: 'g1')?.id, 'p2');
    });

    test('neither means the standard settings', () {
      expect(profiles.forServer('s2'), isNull);
    });

    test('a profile that is gone gives way to the group\'s', () {
      const orphaned = SettingsProfiles(
        profiles: [_home],
        servers: {'s1': 'p1'},
        groups: {'g1': 'p2'},
      );

      expect(orphaned.forServer('s1', groupId: 'g1')?.id, 'p2');
    });
  });

  group('the sections of a profile', () {
    const standard = SessionPolicy(
      rules: SessionRules(rulesEnabled: true),
      dns: SessionDns(primaryDns: '1.1.1.1'),
    );

    test('an inherited section follows the standard settings', () {
      const profile = SettingsProfile(
        id: 'p1',
        name: 'Work',
        dns: SessionDns(primaryDns: '10.0.0.53'),
      );

      final session = profile.over(standard);

      expect(session.rules.rulesEnabled, isTrue);
      expect(session.dns.primaryDns, '10.0.0.53');
    });

    test('a section made its own starts as a copy of the standard one', () {
      final owned = _work.withSection(
        ProfileSection.rules,
        own: true,
        standard: standard,
        standardNetwork: const SessionNetwork(),
      );

      expect(owned.owns(ProfileSection.rules), isTrue);
      expect(owned.rules?.rulesEnabled, isTrue);
      expect(owned.owns(ProfileSection.dns), isFalse);
    });

    test('a section already owned keeps its values when made own again', () {
      const profile = SettingsProfile(
        id: 'p1',
        name: 'Work',
        rules: SessionRules(defaultDirection: RuleDirection.bypass),
      );

      final again = profile.withSection(
        ProfileSection.rules,
        own: true,
        standard: standard,
        standardNetwork: const SessionNetwork(),
      );

      expect(again.rules?.defaultDirection, RuleDirection.bypass);
    });

    test('a section given back is inherited again', () {
      const profile = SettingsProfile(
        id: 'p1',
        name: 'Work',
        network: SessionNetwork(ipv6: Ipv6Mode.bypass, mtu: 1280),
      );

      final back = profile.withSection(
        ProfileSection.network,
        own: false,
        standard: standard,
        standardNetwork: const SessionNetwork(),
      );

      expect(back.owns(ProfileSection.network), isFalse);
      expect(back.overNetwork(const SessionNetwork(mtu: 1420)).mtu, 1420);
    });
  });
}
