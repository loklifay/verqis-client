import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/install/telegram_proxy_check.dart';
import 'package:verqis_client/domain/service/service_container.dart';

import '../ssh/fake_ssh_session.dart';

/// Real shape of an MTProxy on 8443 (0x20FB) with one device holding two
/// connections, addresses swapped for TEST-NET. Its own dials go to 8888.
const String _mtProxy = '''
running true
socket   sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
socket    0: 00000000:20FB 00000000:0000 0A 00000000:00000000 00:00000000 00000000     0        0 4071855 1 0000000000000000 100 0 0 10 0
socket    1: 020011AC:C9B6 AE046C5B:22B8 01 00000000:00000000 02:000A7A0B 00000000     0        0 4071861 2 0000000000000000 20 4 30 10 -1
socket    2: 020011AC:20FB 010200C0:7D1F 01 00000000:00000000 00:00000000 00000000     0        0 4073012 1 0000000000000000 20 4 30 10 -1
socket    3: 020011AC:20FB 010200C0:7D20 01 00000000:00000000 00:00000000 00000000     0        0 4073013 1 0000000000000000 20 4 30 10 -1
socket   sl  local_address                         remote_address                        st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode
fetched 1792191757
dc 3 open
dc 1 open
dc 5 closed
dc 4 open
dc 2 open
''';

void main() {
  group('what the server answered', () {
    final check = telegramProxyCheckOf(_mtProxy, port: 8443);

    test('the proxy is up and listens on its port', () {
      expect(check.running, isTrue);
      expect(check.listening, isTrue);
    });

    test('two connections from one address are one address', () {
      expect(check.clientAddresses, 1);
    });

    test('the proxy dialling Telegram is not a client', () {
      expect(telegramProxyCheckOf(_mtProxy, port: 0x22B8).clientAddresses, 0);
    });

    test('each data centre answers once, in order', () {
      expect(check.dataCenters.map((center) => center.number), [1, 2, 3, 4, 5]);
      expect(check.dataCentersOpen, 4);
      expect(check.dataCenters.last.open, isFalse);
    });

    test('the address list carries the time it was written', () {
      expect(
        check.addressListFetched,
        DateTime.fromMillisecondsSinceEpoch(1792191757 * 1000),
      );
    });
  });

  group('what the server could not answer', () {
    test('a stopped container is all there is to say', () {
      final check = telegramProxyCheckOf('running false\n', port: 443);

      expect(check.running, isFalse);
      expect(check.listening, isFalse);
      expect(check.dataCenters, isEmpty);
    });

    test('a host without bash leaves Telegram unchecked', () {
      final check = telegramProxyCheckOf(
        'running true\ndc unchecked\n',
        port: 443,
      );

      expect(check.dataCentersChecked, isFalse);
    });

    test('an IPv4 client of a dual-stack socket counts as itself', () {
      final check = telegramProxyCheckOf(
        'running true\n'
        'socket 0: 00000000000000000000000000000000:01BB '
        '00000000000000000000000000000000:0000 0A\n'
        'socket 1: 0000000000000000FFFF0000020011AC:01BB '
        '0000000000000000FFFF0000010200C0:7D1F 01\n'
        'socket 2: 020011AC:01BB 010200C0:7D20 01\n',
        port: 443,
      );

      expect(check.listening, isTrue);
      expect(check.clientAddresses, 1);
    });
  });

  group('the command', () {
    test('MTProxy is knocked at the middle proxies it was handed', () {
      final command = telegramProxyCheckCommand(
        ServiceContainer.mtProxy,
        middleProxy: false,
      );

      expect(command, contains('cat /data/proxy-multi.conf'));
      expect(command, contains("stat -c 'fetched %Y'"));
    });

    test('Telemt with middle proxies asks Telegram for the same list', () {
      final command = telegramProxyCheckCommand(
        ServiceContainer.telemt,
        middleProxy: true,
      );

      expect(command, contains('core.telegram.org/getProxyConfig'));
      expect(command, isNot(contains('fetched')));
    });

    test('Telemt without them is knocked at the data centres on 443', () {
      final command = telegramProxyCheckCommand(
        ServiceContainer.telemt,
        middleProxy: false,
      );

      expect(command, contains("'proxy_for 2 149.154.167.51:443;'"));
      expect(command, isNot(contains('getProxyConfig')));
    });

    test('one SSH round trip reads it all', () async {
      final session = FakeSshSession()
        ..answer('docker inspect', stdout: _mtProxy);

      final check = await checkTelegramProxy(
        session,
        ServiceContainer.mtProxy,
        port: 8443,
        middleProxy: true,
      );

      expect(session.commands, hasLength(1));
      expect(check.clientAddresses, 1);
    });
  });
}
