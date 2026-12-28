import 'package:verqis_client/domain/traffic/key_bound_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/domain/traffic/traffic_selector.dart';
import 'package:flutter_test/flutter_test.dart';

TrafficRule _rule(
  String value, {
  RuleDirection direction = RuleDirection.tunnel,
  RuleKind kind = RuleKind.zone,
}) => TrafficRule(kind: kind, value: value, direction: direction);

RuleDirection? _directionOf(TrafficPolicy policy, String value) {
  for (final rule in policy.activeRules) {
    if (rule.value == value) return rule.direction;
  }
  return null;
}

void main() {
  group('rules of a key over the rules of a device', () {
    test('a rule about the same thing wins for the key', () {
      final device = TrafficPolicy(rulesEnabled: true, rules: [_rule('ru')]);
      final key = KeyBoundRules(
        rules: [_rule('ru', direction: RuleDirection.bypass)],
      );

      expect(
        _directionOf(withKeyBoundRules(device, key, onDesktop: false), 'ru'),
        RuleDirection.bypass,
      );
    });

    test('one kind does not override another of the same value', () {
      final device = TrafficPolicy(
        rulesEnabled: true,
        rules: [_rule('example.ru', kind: RuleKind.domain)],
      );
      final key = KeyBoundRules(
        rules: [_rule('example.ru', direction: RuleDirection.bypass)],
      );

      final merged = withKeyBoundRules(device, key, onDesktop: false);
      expect(merged.rules, hasLength(2));
      expect(
        merged.rules.map((rule) => rule.kind),
        containsAll(<RuleKind>[RuleKind.zone, RuleKind.domain]),
      );
    });

    test('the rules of the device it says nothing about are kept', () {
      final device = TrafficPolicy(
        rulesEnabled: true,
        rules: [
          _rule('ru'),
          _rule('example.com', kind: RuleKind.domain),
        ],
      );
      final key = KeyBoundRules(
        rules: [_rule('ru', direction: RuleDirection.bypass)],
      );

      expect(
        withKeyBoundRules(
          device,
          key,
          onDesktop: false,
        ).rules.map((rule) => rule.value),
        containsAll(<String>['ru', 'example.com']),
      );
    });

    test('the master switch of the device does not silence them', () {
      final key = KeyBoundRules(
        rules: [_rule('ru', direction: RuleDirection.bypass)],
      );

      final merged = withKeyBoundRules(
        TrafficPolicy.empty,
        key,
        onDesktop: false,
      );
      expect(merged.rulesEnabled, isTrue);
      expect(_directionOf(merged, 'ru'), RuleDirection.bypass);
    });

    test('the default direction stays with the device', () {
      final device = TrafficPolicy(
        rulesEnabled: true,
        defaultDirection: RuleDirection.bypass,
      );
      final key = KeyBoundRules(rules: [_rule('ru')]);

      expect(
        withKeyBoundRules(device, key, onDesktop: false).defaultDirection,
        RuleDirection.bypass,
      );
    });

    test('rules of the device switched off stay off beside them', () {
      final device = TrafficPolicy(
        defaultDirection: RuleDirection.bypass,
        rules: [_rule('com', direction: RuleDirection.bypass)],
        selectors: const [TrafficSelector(id: 's', name: 'Office')],
      );
      final key = KeyBoundRules(rules: [_rule('ru')]);

      final merged = withKeyBoundRules(device, key, onDesktop: false);

      expect(merged.rulesInForce.map((rule) => rule.value), ['ru']);
      expect(merged.defaultInForce, RuleDirection.tunnel);
      expect(merged.selectors, isEmpty);
    });

    test('an empty set changes nothing at all', () {
      final device = TrafficPolicy(rulesEnabled: true, appsEnabled: true);

      expect(
        withKeyBoundRules(device, KeyBoundRules.empty, onDesktop: false),
        same(device),
      );
    });

    test('dropping the key leaves the device policy as it was', () {
      final device = TrafficPolicy(rulesEnabled: true, rules: [_rule('ru')]);
      final key = KeyBoundRules(
        rules: [_rule('ru', direction: RuleDirection.bypass)],
        apps: const ['com.example'],
      );

      withKeyBoundRules(device, key, onDesktop: false);

      expect(device.rules.single.direction, RuleDirection.tunnel);
      expect(device.appPackages, isEmpty);
    });
  });

  group('applications of a key', () {
    test('join the list of the device when the modes agree', () {
      final device = TrafficPolicy(
        appsEnabled: true,
        appPackages: ['com.device'],
      );
      const key = KeyBoundRules(apps: ['com.key']);

      final merged = withKeyBoundRules(device, key, onDesktop: false);
      expect(merged.appPackages, ['com.key', 'com.device']);
      expect(merged.appsMode, AppsMode.allExceptListed);
      expect(keyOverridesApps(device, key), isFalse);
    });

    /// `VpnService` splits one way at a time, so the key's mode wins.
    test('take the list of the device away when the modes disagree', () {
      final device = TrafficPolicy(
        appsEnabled: true,
        appsMode: AppsMode.onlyListed,
        appPackages: ['com.device'],
      );
      const key = KeyBoundRules(apps: ['com.key']);

      final merged = withKeyBoundRules(device, key, onDesktop: false);
      expect(merged.appPackages, ['com.key']);
      expect(merged.appsMode, AppsMode.allExceptListed);
      expect(keyOverridesApps(device, key), isTrue);
    });

    test('a key app is not held back by a device group that is off', () {
      final device = TrafficPolicy(
        appsEnabled: true,
        appPackages: ['com.key', 'com.device'],
        appGroups: [AppGroup(id: 'a1', name: 'Off', enabled: false)],
        appGroupOf: {'com.key': 'a1', 'com.device': 'a1'},
      );
      const key = KeyBoundRules(apps: ['com.key']);

      final merged = withKeyBoundRules(device, key, onDesktop: false);
      expect(merged.activeAppPackages, ['com.key']);
    });

    test('act while the device has chosen no applications at all', () {
      const key = KeyBoundRules(
        apps: ['com.key'],
        appsMode: AppsMode.onlyListed,
      );

      final merged = withKeyBoundRules(
        TrafficPolicy.empty,
        key,
        onDesktop: false,
      );
      expect(merged.appsEnabled, isTrue);
      expect(merged.appsMode, AppsMode.onlyListed);
      expect(merged.appPackages, ['com.key']);
    });

    test('leave the programs of the desktop alone', () {
      final device = TrafficPolicy(
        appsEnabled: true,
        appPaths: [r'C:\Program Files\App\app.exe'],
      );
      const key = KeyBoundRules(apps: ['com.key']);

      final merged = withKeyBoundRules(device, key, onDesktop: true);
      expect(merged.appsFor(onDesktop: true), device.appPaths);
    });

    test('do not turn the program list of a desktop round', () {
      const program = r'C:\Program Files\App\app.exe';
      final device = TrafficPolicy(appsEnabled: true, appPaths: [program]);
      const key = KeyBoundRules(
        apps: ['com.key'],
        appsMode: AppsMode.onlyListed,
      );

      final merged = withKeyBoundRules(device, key, onDesktop: true);

      expect(merged.appsMode, AppsMode.allExceptListed);
      expect(merged.sendsAppThroughTunnel(program, onDesktop: true), isFalse);
      expect(
        withKeyBoundRules(
          device.copyWith(appsEnabled: false),
          key,
          onDesktop: true,
        ).appsEnabled,
        isFalse,
      );
    });

    test('a group the device switched off stays off beside a key', () {
      final device = TrafficPolicy(
        appsEnabled: true,
        appPaths: ['app.exe'],
        blockedAppPaths: ['game.exe'],
        blockedAppPackages: ['com.game'],
        appGroups: [AppGroup(id: 'a1', name: 'Off', enabled: false)],
        appGroupOf: {'app.exe': 'a1', 'game.exe': 'a1', 'com.game': 'a1'},
      );
      final key = KeyBoundRules(rules: [_rule('ru')], apps: const ['com.key']);

      final desktop = withKeyBoundRules(device, key, onDesktop: true);
      final phone = withKeyBoundRules(device, key, onDesktop: false);

      expect(desktop.appsFor(onDesktop: true), isEmpty);
      expect(desktop.blockedAppsFor(onDesktop: true), isEmpty);
      expect(phone.blockedAppsFor(onDesktop: false), isEmpty);
    });
  });

  group('writing a set', () {
    test('a rule about the same thing replaces the one before it', () {
      const set = KeyBoundRules(issuedBy: 'Office');
      final written = set
          .withRule(_rule('ru'))
          .withRule(_rule('ru', direction: RuleDirection.bypass));

      expect(written.rules.single.direction, RuleDirection.bypass);
      expect(written.issuedBy, 'Office');
    });

    test('removing the last rule empties the set', () {
      final set = const KeyBoundRules().withRule(_rule('ru'));

      expect(set.withoutRule(_rule('ru')).isEmpty, isTrue);
    });
  });
}
