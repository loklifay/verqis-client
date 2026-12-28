import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/app_group_reach.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';

void main() {
  SettingsProfile only(String id, List<String> packages) => SettingsProfile(
    id: id,
    name: id,
    apps: SessionApps(
      appsEnabled: true,
      appsMode: AppsMode.onlyListed,
      appPackages: packages,
    ),
  );

  AppGroupReach reachOf(
    List<SettingsProfile> profiles, {
    bool enabled = true,
    List<String> blocked = const [],
    bool onDesktop = false,
  }) => appGroupReach(
    'g',
    policy: TrafficPolicy(
      appsEnabled: true,
      appPackages: const ['mail'],
      blockedAppPackages: blocked,
      appGroups: [AppGroup(id: 'g', name: 'Work', enabled: enabled)],
      appGroupOf: const {'mail': 'g', 'chat': 'g', 'bank': 'g'},
    ),
    profiles: profiles,
    onDesktop: onDesktop,
  );

  test('names every list of its own that holds an app of the group', () {
    final reach = reachOf(
      [
        only('holds', const ['chat', 'maps']),
        only('apart', const ['maps']),
        const SettingsProfile(id: 'inherits', name: 'inherits'),
      ],
      blocked: const ['bank'],
    );

    expect(reach.holding.lists, {null, 'holds'});
    expect(reach.holding.blocked, isTrue);
    expect(reach.count, 3);
    expect(reach.emptied, isEmpty);
  });

  test('an «only these» list left with nobody to act on is told apart', () {
    final profiles = [
      only('emptied', const ['chat']),
      only('kept', const ['chat', 'maps']),
      only('blocked', const ['chat', 'bank']),
    ];

    expect(reachOf(profiles, blocked: const ['bank']).emptied, {
      'emptied',
      'blocked',
    });
    expect(
      reachOf(profiles, enabled: false).emptied,
      isEmpty,
      reason: 'a list of a group switched off did not act before',
    );
  });

  test('the lists of the other platform are not told of', () {
    final reach = reachOf([
      only('holds', const ['chat']),
    ], onDesktop: true);

    expect(reach.count, 0);
  });
}
