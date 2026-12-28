import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/data/share/lan_key_receiver.dart';
import 'package:flutter_test/flutter_test.dart';

const LanPage _page = LanPage(
  html:
      '<title>Send to Verqis</title>'
      '<script nonce="${LanPage.nonceMark}"></script>',
  sent: 'Sent',
  rejected: 'Not a key',
  unreachable: 'Receiving has closed',
);

void main() {
  group('the addresses offered to a phone', () {
    ({String adapter, InternetAddress address}) at(
      String adapter,
      String address,
    ) => (adapter: adapter, address: InternetAddress(address));

    test('are the private ones, a home router first', () {
      expect(
        lanAddressesOf([
          at('eth0', '10.0.0.7'),
          at('wlan0', '192.168.1.20'),
          at('docker0', '172.17.0.1'),
        ]).map((address) => address.address),
        ['192.168.1.20', '10.0.0.7', '172.17.0.1'],
      );
    });

    test('start with the network the machine goes out by', () {
      expect(
        lanAddressesOf([
          at('vEthernet (Default Switch)', '192.168.48.1'),
          at('Local Area Connection* 10', '192.168.137.1'),
          at('Wi-Fi', '192.168.0.159'),
        ], underneath: '192.168.0.0/24').map((address) => address.address),
        ['192.168.0.159', '192.168.48.1', '192.168.137.1'],
      );
    });

    test('leave out tunnels, public addresses and the operator', () {
      expect(
        lanAddressesOf([
          at('tun0', '10.8.1.2'),
          at('Verqis', '10.8.1.3'),
          at('VerqisXRay', '172.19.0.1'),
          at('rmnet0', '100.64.3.4'),
          at('eth1', '203.0.113.9'),
          at('lo', '127.0.0.1'),
        ]),
        isEmpty,
      );
    });
  });

  group('the receiver', () {
    late LanKeyInbox inbox;
    late List<String> offered;
    late bool accepts;
    late Completer<void> released;
    late HttpClient client;

    setUp(() async {
      offered = [];
      accepts = true;
      released = Completer<void>()..complete();
      client = HttpClient();
      inbox = await LanKeyReceiver.open(
        address: InternetAddress.loopbackIPv4,
        page: _page,
        onKey: (text) async {
          offered.add(text);
          await released.future;
          return accepts;
        },
      );
    });

    tearDown(() async {
      client.close(force: true);
      await inbox.close();
    });

    Future<({int status, String body})> send(
      String method,
      Uri uri, [
      List<int>? body,
    ]) async {
      final request = await client.openUrl(method, uri);
      if (body != null) request.add(body);
      final response = await request.close();
      return (
        status: response.statusCode,
        body: await response.transform(utf8.decoder).join(),
      );
    }

    Future<Socket> startPost(int length, List<int> part) async {
      final socket = await Socket.connect(inbox.link.host, inbox.link.port);
      socket
        ..add(
          ascii.encode(
            'POST ${inbox.link.path} HTTP/1.1\r\n'
            'Host: ${inbox.link.authority}\r\n'
            'Content-Length: $length\r\n\r\n',
          ),
        )
        ..add(part);
      await socket.flush();
      return socket;
    }

    test('serves the page only under its token', () async {
      final page = await send('GET', inbox.link);
      expect(page.status, HttpStatus.ok);
      expect(page.body, contains('Send to Verqis'));
      expect(page.body, isNot(contains(LanPage.nonceMark)));

      final guessed = await send('GET', inbox.link.replace(path: '/guess'));
      expect(guessed.status, HttpStatus.notFound);
    });

    test('takes one key and stops listening', () async {
      final answer = await send('POST', inbox.link, utf8.encode('vpn://key'));

      expect(answer, (status: HttpStatus.ok, body: 'Sent'));
      expect(offered, ['vpn://key']);
      await expectLater(send('GET', inbox.link), throwsA(isA<IOException>()));
    });

    test('keeps listening past something that is not a key', () async {
      accepts = false;
      final refused = await send('POST', inbox.link, utf8.encode('hello'));
      expect(refused, (
        status: HttpStatus.unprocessableEntity,
        body: 'Not a key',
      ));

      accepts = true;
      final taken = await send('POST', inbox.link, utf8.encode('vpn://key'));
      expect(taken.status, HttpStatus.ok);
      expect(offered, ['hello', 'vpn://key']);
    });

    test('takes a key after a send cut off midway', () async {
      final cut = await startPost(100, utf8.encode('vpn://'));
      await cut.close();
      await cut.drain<void>();

      final taken = await send('POST', inbox.link, utf8.encode('vpn://key'));
      expect(taken, (status: HttpStatus.ok, body: 'Sent'));
      expect(offered, ['vpn://key']);
    });

    test('stops listening after a key even when the phone is gone', () async {
      released = Completer<void>();
      final key = utf8.encode('vpn://key');
      final gone = await startPost(key.length, key);
      while (offered.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      gone.destroy();
      released.complete();

      expect(offered, ['vpn://key']);
      await expectLater(send('GET', inbox.link), throwsA(isA<IOException>()));
    });

    test('reads nothing past the size of a config', () async {
      final answer = await send(
        'POST',
        inbox.link,
        List<int>.filled(300 * 1024, 0x61),
      );

      expect(answer.status, HttpStatus.requestEntityTooLarge);
      expect(offered, isEmpty);
    });
  });
}
