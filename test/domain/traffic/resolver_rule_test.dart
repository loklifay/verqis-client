import 'package:verqis_client/domain/traffic/resolver_rule.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the address of a resolver', () {
    test('an address is taken in the form everything downstream wants', () {
      expect(resolverAddress(' 10.0.0.53 '), '10.0.0.53');
      expect(resolverAddress('2001:db8::53'), '2001:db8::53');
    });

    test('a name is not an address', () {
      expect(resolverAddress('dns.corp.example'), isNull);
      expect(resolverAddress(''), isNull);
    });

    test('an address with a port is not an address', () {
      expect(resolverAddress('10.0.0.53:5353'), isNull);
    });
  });

  group('a rule about which resolver answers', () {
    test('the name is normalized the way a traffic rule is', () {
      final rule = parseResolverRule(
        kind: RuleKind.zone,
        value: '  *.CORP.example.  ',
        resolver: '10.0.0.53',
      );

      expect(rule?.value, 'corp.example');
      expect(rule?.enabled, isTrue);
    });

    test(
      'a name in another script is stored as punycode and shown as typed',
      () {
        final rule = parseResolverRule(
          kind: RuleKind.zone,
          value: 'рф',
          resolver: '10.0.0.53',
        );

        expect(rule?.value, 'xn--p1ai');
        expect(rule?.displayValue, 'рф');
      },
    );

    test('the network itself is named by a word, not by an address', () {
      final rule = parseResolverRule(
        kind: RuleKind.zone,
        value: 'corp.example',
        resolver: networkResolver,
      );

      expect(rule?.asksNetwork, isTrue);
      expect(resolverAddress(networkResolver), isNull);
    });

    test('either half being wrong is no rule at all', () {
      expect(
        parseResolverRule(kind: RuleKind.zone, value: '', resolver: '1.1.1.1'),
        isNull,
      );
      expect(
        parseResolverRule(
          kind: RuleKind.zone,
          value: 'corp.example',
          resolver: 'dns.corp.example',
        ),
        isNull,
      );
    });

    test('only a name or a zone can carry one', () {
      for (final kind in [RuleKind.ip, RuleKind.geoip, RuleKind.geosite]) {
        expect(
          parseResolverRule(kind: kind, value: 'ru', resolver: '1.1.1.1'),
          isNull,
          reason: kind.name,
        );
      }
    });

    test('two rules about one name are one rule', () {
      const first = ResolverRule(
        kind: RuleKind.zone,
        value: 'corp.example',
        resolver: '10.0.0.53',
      );
      const second = ResolverRule(
        kind: RuleKind.zone,
        value: 'corp.example',
        resolver: '9.9.9.9',
      );
      const other = ResolverRule(
        kind: RuleKind.domain,
        value: 'corp.example',
        resolver: '10.0.0.53',
      );

      expect(first, second);
      expect(first, isNot(other));
    });
  });
}
