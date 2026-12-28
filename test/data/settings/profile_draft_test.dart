import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/settings/profile_draft.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/session_policy.dart';

void main() {
  const stored = SettingsProfile(
    id: 'p1',
    name: 'Work',
    dns: SessionDns(primaryDns: '198.51.100.53'),
    network: SessionNetwork(mtu: 1280),
  );
  final edited = ProfileDraft.of(
    stored,
  ).revised(stored.copyWith(dns: const SessionDns(primaryDns: '192.0.2.53')));

  test('a section put back as it was is no edit', () {
    final back = edited.revised(
      stored.copyWith(dns: const SessionDns(primaryDns: '198.51.100.53')),
    );

    expect(edited.touched, {ProfileSection.dns});
    expect(back.isEmpty, isTrue);
  });

  test('a section made its own or given back is an edit', () {
    final draft = ProfileDraft.of(stored).revised(
      const SettingsProfile(id: 'p1', name: 'Work', rules: SessionRules()),
    );

    expect(draft.touched, {
      ProfileSection.rules,
      ProfileSection.dns,
      ProfileSection.network,
    });
  });

  test('what the draft does not edit follows the stored profile', () {
    final later = stored.copyWith(
      name: 'Office',
      network: const SessionNetwork(mtu: 1400),
    );

    final draft = edited.over(later);

    expect(draft.edited.name, 'Office');
    expect(draft.edited.network?.mtu, 1400);
    expect(draft.edited.dns?.primaryDns, '192.0.2.53');
    expect(draft.conflictsWith(later), isEmpty);
  });

  test('a section stored meanwhile as it was edited is no edit left', () {
    final later = stored.copyWith(
      dns: const SessionDns(primaryDns: '192.0.2.53'),
    );

    expect(edited.over(later).isEmpty, isTrue);
  });

  group('a section edited here and stored by somebody else', () {
    final later = stored.copyWith(
      dns: const SessionDns(primaryDns: '203.0.113.53'),
    );
    final draft = edited.over(later);

    test('is a conflict, and its edit stays', () {
      expect(draft.conflictsWith(later), {ProfileSection.dns});
      expect(draft.edited.dns?.primaryDns, '192.0.2.53');
    });

    test("settled for the draft's, replaces the stored one", () {
      final settled = draft.settled(ProfileSection.dns, later, keepDraft: true);

      expect(settled.conflictsWith(later), isEmpty);
      expect(settled.touched, {ProfileSection.dns});
      expect(settled.edited.dns?.primaryDns, '192.0.2.53');
    });

    test('settled for the stored one, leaves the draft', () {
      final settled = draft.settled(
        ProfileSection.dns,
        later,
        keepDraft: false,
      );

      expect(settled.isEmpty, isTrue);
      expect(settled.edited.dns?.primaryDns, '203.0.113.53');
    });
  });
}
