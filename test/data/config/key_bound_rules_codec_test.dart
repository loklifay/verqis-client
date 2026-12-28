import 'package:verqis_client/data/config/key_bound_rules_codec.dart';
import 'package:verqis_client/domain/traffic/key_bound_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('writing a set of rules down', () {
    test('a rule keeps its kind, its value and where it points', () {
      final written = encodeKeyBoundRules(
        KeyBoundRules(
          issuedBy: 'Office',
          rules: [
            const TrafficRule(
              kind: RuleKind.zone,
              value: 'ru',
              direction: RuleDirection.bypass,
            ),
          ],
        ),
      );

      expect(decodeKeyBoundRules(written).issuedBy, 'Office');
      final rule = decodeKeyBoundRules(written).rules.single;
      expect(rule.kind, RuleKind.zone);
      expect(rule.value, 'ru');
      expect(rule.direction, RuleDirection.bypass);
    });

    test('the applications carry the mode they are read in', () {
      final written = encodeKeyBoundRules(
        const KeyBoundRules(
          apps: ['com.example'],
          appsMode: AppsMode.onlyListed,
        ),
      );

      final read = decodeKeyBoundRules(written);
      expect(read.apps, ['com.example']);
      expect(read.appsMode, AppsMode.onlyListed);
    });

    test('an empty set writes nothing at all', () {
      expect(encodeKeyBoundRules(KeyBoundRules.empty), isEmpty);
    });
  });

  group('reading a set written elsewhere', () {
    test('an absent object is an empty set', () {
      expect(decodeKeyBoundRules(const {}).isEmpty, isTrue);
    });

    test('a value is canonicalized the way a typed one is', () {
      final read = decodeKeyBoundRules(const {
        'rules': [
          {'kind': 'zone', 'value': '*.Example.RU', 'direction': 'bypass'},
          {'kind': 'ip', 'value': '192.168.1.5/16', 'direction': 'bypass'},
        ],
      });

      expect(read.rules.first.value, 'example.ru');
      expect(read.rules.last.value, '192.168.0.0/16');
    });

    test('a row that is not a rule is dropped, not the whole set', () {
      final read = decodeKeyBoundRules(const {
        'rules': [
          {'kind': 'nonsense', 'value': 'ru', 'direction': 'bypass'},
          {'kind': 'zone', 'value': '', 'direction': 'bypass'},
          {'kind': 'zone', 'value': 'ru', 'direction': 'bypass'},
        ],
      });

      expect(read.rules.single.value, 'ru');
    });

    test('a direction this build does not know reads as the tunnel', () {
      final read = decodeKeyBoundRules(const {
        'rules': [
          {'kind': 'zone', 'value': 'ru', 'direction': 'somethingNewer'},
        ],
      });

      expect(read.rules.single.direction, RuleDirection.tunnel);
    });
  });
}
