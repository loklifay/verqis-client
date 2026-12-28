import 'package:verqis_client/data/install/host_ports.dart';
import 'package:verqis_client/data/install/iptables_rules.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

const String _container = 'amnezia-awg2';

/// Somebody else's rule, of the kind that has to be read and left alone.
const String _foreignRule =
    '-A PREROUTING -i eth0 -p tcp -m tcp --dport 8080 '
    '-j DNAT --to-destination 172.17.0.9:8080';

String _ourRule({
  String tag = forwardingRuleTag,
  String container = _container,
  String suffix = 'rule-1',
  String ports = '51413',
}) =>
    '-A PREROUTING -p tcp --dport $ports -m comment --comment '
    '"$tag:$container:$suffix" -j DNAT --to-destination 172.17.0.2:$ports';

void main() {
  late FakeSshSession session;

  void answerMachine({String listening = '', String natRules = ''}) {
    session
      ..answer('lsof -i -P -n', stdout: listening)
      ..answer('iptables -t nat -S PREROUTING', stdout: natRules);
  }

  setUp(() {
    session = FakeSshSession();
  });

  group('reading what already listens', () {
    test('the lsof table gives the port and who holds it', () {
      const output = '''
COMMAND   PID USER   FD TYPE DEVICE SIZE/OFF NODE NAME
sshd      701 root    3u IPv4  17284      0t0  TCP *:22 (LISTEN)
awg      1204 root    5u IPv4  19011      0t0  UDP *:51820
''';

      final busy = parseBusyPorts(output);

      expect(busy[22], 'sshd');
      expect(busy[51820], 'awg');
    });

    test('the ss table gives the same answer in its own shape', () {
      const output =
          'tcp LISTEN 0 128 0.0.0.0:8080 0.0.0.0:* '
          'users:(("nginx",pid=812,fd=6))';

      expect(parseBusyPorts(output)[8080], 'nginx');
    });

    test('a transport named keeps the other one out, in both shapes', () {
      const output = '''
COMMAND   PID USER   FD TYPE DEVICE SIZE/OFF NODE NAME
sshd      701 root    3u IPv4  17284      0t0  TCP *:22 (LISTEN)
awg      1204 root    5u IPv4  19011      0t0  UDP *:51820
tcp LISTEN 0 128 0.0.0.0:8080 0.0.0.0:* users:(("nginx",pid=812,fd=6))
udp UNCONN 0 0 0.0.0.0:53 0.0.0.0:* users:(("dnsmasq",pid=90,fd=4))
''';

      expect(parseBusyPorts(output, transport: 'udp').keys, [51820, 53]);
      expect(parseBusyPorts(output, transport: 'tcp').keys, [22, 8080]);
    });

    test('a connected socket holds its own port, not the peer one', () {
      const output = '''
COMMAND   PID USER   FD TYPE DEVICE SIZE/OFF NODE NAME
xray     2210 root    9u IPv4  20417      0t0  UDP 172.29.172.2:51234->142.250.1.1:443
''';

      expect(parseBusyPorts(output).keys, [51234]);
    });

    test('a port nothing holds is simply absent', () {
      expect(parseBusyPorts(''), isEmpty);
    });

    test('the FreeBSD sockstat table gives the port and who holds it', () {
      const output = '''
USER     COMMAND    PID   FD  PROTO  LOCAL ADDRESS         FOREIGN ADDRESS
root     sshd       812   4   tcp4   *:22                  *:*
root     sshd       812   5   tcp6   *:22                  *:*
root     ntpd       700   20  udp4   *:123                 *:*
?        ?          ?     ?   udp4   *:51820               *:*
''';

      final busy = parseSockstat(output);

      expect(busy[22], 'sshd');
      expect(busy[51820], '?');
      expect(parseSockstat(output, transport: 'udp').keys, [123, 51820]);
      expect(parseSockstat(output, transport: 'tcp').keys, [22]);
    });

    test('a FreeBSD host is asked with sockstat', () async {
      final session = FakeSshSession()
        ..system = HostSystem.freeBsd
        ..answer(
          'sockstat',
          stdout: '?        ?          ?     ?   udp4   *:51820    *:*\n',
        );

      final busy = await busyPortsOn(session, transport: 'udp');

      expect(busy.keys, [51820]);
      expect(session.commands.single, isNot(contains('lsof')));
    });
  });

  group('the rules that are not ours', () {
    test('a hand-made forwarding is read back with its parts', () {
      final foreign = parseForeignForwards('$_foreignRule\n');

      expect(foreign, hasLength(1));
      expect(foreign.single.ports, '8080');
      expect(foreign.single.transport, 'tcp');
      expect(foreign.single.target, '172.17.0.9:8080');
    });

    test('a rule of ours is not counted as anybody else, in either order', () {
      expect(
        parseForeignForwards('${_ourRule()}\n$_foreignRule\n'),
        hasLength(1),
      );
    });

    test('a band of entrance ports is ours as well, not a stranger', () {
      final rule = _ourRule(tag: portRangeRuleTag, suffix: '');

      expect(parseForeignForwards('$rule\n'), isEmpty);
    });

    test('a chain with no forwarding at all is an empty list', () {
      expect(parseForeignForwards('-A PREROUTING -j DOCKER\n'), isEmpty);
    });

    test('the machine is asked, and only asked', () async {
      answerMachine(natRules: '$_foreignRule\n');

      final foreign = await readForeignForwards(session);

      expect(foreign, hasLength(1));
      expect(
        session.commands.every((command) => command.contains('-S PREROUTING')),
        isTrue,
      );
    });
  });

  group('what already holds a port', () {
    const String ownTag = '$forwardingRuleTag:$_container:';

    test('nothing holds a free port', () async {
      answerMachine();

      final conflict = await portConflictOn(
        session,
        [const PortRange.single(51413)],
        ownTags: const [ownTag],
      );

      expect(conflict, isNull);
    });

    test('a listener is named, and so is what it is', () async {
      answerMachine(
        listening: 'sshd 701 root 3u IPv4 17284 0t0 TCP *:22 (LISTEN)\n',
      );

      final conflict = await portConflictOn(
        session,
        [const PortRange(20, 25)],
        ownTags: const [ownTag],
      );

      expect(conflict, '22 (sshd)');
    });

    test('a forwarding that listens nowhere is found too', () async {
      answerMachine(natRules: '$_foreignRule\n');

      final conflict = await portConflictOn(
        session,
        [const PortRange.single(8080)],
        ownTags: const [ownTag],
      );

      expect(conflict, '8080 (172.17.0.9:8080)');
    });

    test('a rule of this patch on this container is not a conflict', () async {
      answerMachine(natRules: '${_ourRule()}\n');

      final conflict = await portConflictOn(
        session,
        [const PortRange.single(51413)],
        ownTags: const [ownTag],
      );

      expect(conflict, isNull);
    });

    // Whichever `DNAT` sits earlier wins.
    test('the same port claimed by our other container is taken', () async {
      answerMachine(natRules: '${_ourRule(container: 'verqis-awg-alt')}\n');

      final conflict = await portConflictOn(
        session,
        [const PortRange.single(51413)],
        ownTags: const [ownTag],
      );

      expect(conflict, '51413 (172.17.0.2:51413)');
    });

    test('a range is compared as a range, not port by port', () async {
      answerMachine(
        natRules:
            '-A PREROUTING -p udp --dport 27015:27020 '
            '-j DNAT --to-destination 172.17.0.9:27015\n',
      );

      final conflict = await portConflictOn(
        session,
        [const PortRange(27018, 27030)],
        ownTags: const [ownTag],
      );

      expect(conflict, '27015-27020 (172.17.0.9:27015)');
    });
  });
}
