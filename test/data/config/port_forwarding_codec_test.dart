import 'package:verqis_client/data/config/port_forwarding_codec.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:flutter_test/flutter_test.dart';

ForwardingRule _rule({String id = 'rule-1', String ports = '51413'}) =>
    ForwardingRule(
      id: id,
      name: 'Torrents',
      ports: parsePortList(ports).ranges,
      protocol: ForwardedProtocol.udp,
      targetAddress: '10.8.1.2',
      createdAt: DateTime.utc(2026, 8, 29, 12),
    );

void main() {
  group('the rules of a container', () {
    test('a rule comes back the way it went in', () {
      final rule = _rule(ports: '51413, 27015-27020');

      final decoded = decodeForwardingRules(encodeForwardingRules([rule]));

      expect(decoded, hasLength(1));
      expect(decoded.single.id, rule.id);
      expect(decoded.single.name, rule.name);
      expect(decoded.single.ports, rule.ports);
      expect(decoded.single.protocol, rule.protocol);
      expect(decoded.single.targetAddress, rule.targetAddress);
      expect(decoded.single.createdAt, rule.createdAt);
    });

    test('the ports are kept as the text they were typed as', () {
      final encoded = encodeForwardingRules([_rule(ports: '27015-27020')]);

      expect(
        (encoded[ForwardingKeys.rules]! as List).single,
        containsPair(ForwardingKeys.ports, '27015-27020'),
      );
    });

    test('an empty list is an empty list, not a missing key', () {
      expect(decodeForwardingRules(encodeForwardingRules(const [])), isEmpty);
    });

    test('settings that were never written read as no rules', () {
      expect(decodeForwardingRules(const {}), isEmpty);
    });

    test('a rule with no target is dropped rather than half built', () {
      final broken = <String, Object?>{
        ForwardingKeys.rules: [
          {
            ForwardingKeys.id: 'rule-1',
            ForwardingKeys.ports: '80',
            ForwardingKeys.protocol: 'tcp',
          },
        ],
      };

      expect(decodeForwardingRules(broken), isEmpty);
    });

    test('a rule whose ports cannot be read is dropped too', () {
      final broken = <String, Object?>{
        ForwardingKeys.rules: [
          {
            ForwardingKeys.id: 'rule-1',
            ForwardingKeys.ports: 'http',
            ForwardingKeys.target: '10.8.1.2',
          },
        ],
      };

      expect(decodeForwardingRules(broken), isEmpty);
    });

    test('a transport this build does not know falls back to both', () {
      final unknown = <String, Object?>{
        ForwardingKeys.rules: [
          {
            ForwardingKeys.id: 'rule-1',
            ForwardingKeys.ports: '80',
            ForwardingKeys.protocol: 'sctp',
            ForwardingKeys.target: '10.8.1.2',
          },
        ],
      };

      expect(
        decodeForwardingRules(unknown).single.protocol,
        ForwardedProtocol.both,
      );
    });
  });

  group('the pool and who may take from it', () {
    test('come back the way they went in', () {
      final forwarding = PortForwarding(
        rules: [_rule()],
        pool: parsePortList('20000-20999, 25565').ranges,
        grants: const {'10.8.1.5': 3, '10.8.1.6': unlimitedPorts},
      );

      final decoded = decodePortForwarding(encodePortForwarding(forwarding));

      expect(decoded.rules.single.id, 'rule-1');
      expect(decoded.pool, forwarding.pool);
      expect(decoded.grants, forwarding.grants);
    });

    test('settings written before the pool read as rules alone', () {
      final decoded = decodePortForwarding(encodeForwardingRules([_rule()]));

      expect(decoded.rules, hasLength(1));
      expect(decoded.pool, isEmpty);
      expect(decoded.grants, isEmpty);
    });

    test('a grant with a negative limit is dropped', () {
      final decoded = decodePortForwarding({
        ForwardingKeys.pool: '20000-20010',
        ForwardingKeys.grants: [
          {ForwardingKeys.address: '10.8.1.5', ForwardingKeys.limit: -1},
        ],
      });

      expect(decoded.grants, isEmpty);
    });

    test('revoking leaves the other grants as they were', () {
      const forwarding = PortForwarding(grants: {'10.8.1.5': 3, '10.8.1.6': 1});

      expect(forwarding.granting(['10.8.1.5'], null).grants, {'10.8.1.6': 1});
      expect(forwarding.granting(['10.8.1.6'], 5).grants, {
        '10.8.1.5': 3,
        '10.8.1.6': 5,
      });
    });
  });
}
