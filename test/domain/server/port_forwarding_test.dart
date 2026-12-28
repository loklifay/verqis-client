import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:flutter_test/flutter_test.dart';

ForwardingRule _rule(String ports, ForwardedProtocol protocol) =>
    ForwardingRule(
      id: 'rule',
      name: '',
      ports: parsePortList(ports).ranges,
      protocol: protocol,
      targetAddress: '10.8.1.2',
      createdAt: DateTime.utc(2026, 8, 29),
    );

void main() {
  group('reading a typed port list', () {
    test('a single port is a range of one', () {
      final parsed = parsePortList('51413');

      expect(parsed.isValid, isTrue);
      expect(parsed.ranges, [const PortRange.single(51413)]);
    });

    test('numbers and ranges mix, in any of the usual separators', () {
      expect(parsePortList('51413, 27015-27020  8080').ranges, [
        const PortRange.single(51413),
        const PortRange(27015, 27020),
        const PortRange.single(8080),
      ]);
    });

    test('nothing typed is nothing to open', () {
      expect(parsePortList('   ').problem, PortListProblem.empty);
    });

    test('a word is named back, not the whole line', () {
      final parsed = parsePortList('80, http');

      expect(parsed.problem, PortListProblem.notANumber);
      expect(parsed.detail, 'http');
    });

    test('zero and anything past the last port are refused', () {
      expect(parsePortList('0').problem, PortListProblem.outOfRange);
      expect(parsePortList('65536').problem, PortListProblem.outOfRange);
      expect(parsePortList('65535').isValid, isTrue);
    });

    test('a range that ends before it starts is refused', () {
      final parsed = parsePortList('300-200');

      expect(parsed.problem, PortListProblem.reversed);
      expect(parsed.detail, '300-200');
    });

    test('overlap is refused rather than quietly merged', () {
      final parsed = parsePortList('100-200, 150');

      expect(parsed.problem, PortListProblem.overlapping);
      expect(parsed.detail, '150');
    });

    test('what was read prints back the way it was typed', () {
      expect(
        formatPortList(parsePortList('51413,27015-27020').ranges),
        '51413, 27015-27020',
      );
    });
  });

  group('a range', () {
    test('knows what iptables wants of it', () {
      expect(const PortRange.single(80).rulePorts, '80');
      expect(const PortRange(27015, 27020).rulePorts, '27015:27020');
    });

    /// `iptables` refuses `a:b` in `--to-destination`, which spells a range `a-b`.
    test('spells the destination half with a dash', () {
      expect(const PortRange.single(80).destinationPorts, '80');
      expect(const PortRange(27015, 27020).destinationPorts, '27015-27020');
    });

    test('touching ends still overlap', () {
      expect(
        const PortRange(100, 200).overlaps(const PortRange(200, 300)),
        isTrue,
      );
      expect(
        const PortRange(100, 200).overlaps(const PortRange(201, 300)),
        isFalse,
      );
    });
  });

  group('two rules', () {
    test('the same ports on the same transport collide', () {
      expect(
        _rule(
          '80',
          ForwardedProtocol.tcp,
        ).overlaps(_rule('80', ForwardedProtocol.tcp)),
        isTrue,
      );
    });

    test('the same ports on different transports do not', () {
      expect(
        _rule(
          '80',
          ForwardedProtocol.tcp,
        ).overlaps(_rule('80', ForwardedProtocol.udp)),
        isFalse,
      );
    });

    test('both transports collide with either of them', () {
      expect(
        _rule(
          '80',
          ForwardedProtocol.both,
        ).overlaps(_rule('80', ForwardedProtocol.udp)),
        isTrue,
      );
    });

    test('how many ports a rule opens counts both transports', () {
      expect(_rule('27015-27020', ForwardedProtocol.both).portCount, 12);
      expect(_rule('27015-27020', ForwardedProtocol.tcp).portCount, 6);
    });
  });
}
