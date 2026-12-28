import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/config/knock_codec.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/domain/server/knock.dart';

import 'config_fixtures.dart';

Map<String, Object?> _entry({
  String endpoint = '198.51.100.9:1234',
  String protocol = 'udp',
  String payload = '<b 0xdeadbeef>',
  String? expected,
  int? timeout,
}) => <String, Object?>{
  'endpoint': endpoint,
  'protocol': protocol,
  'payload': payload,
  'expected_response': ?expected,
  'timeout_ms': ?timeout,
};

void main() {
  group('reading a knock', () {
    test('an entry carries its endpoint, transport and payload', () {
      final knock = decodeKnock(<String, Object?>{
        'send_payload': <Object?>[
          _entry(expected: '<b 0xc0ffee>', timeout: 900),
        ],
      });

      expect(knock.entries, hasLength(1));
      expect(knock.entries.single.host, '198.51.100.9');
      expect(knock.entries.single.port, 1234);
      expect(knock.entries.single.transport, KnockTransport.udp);
      expect(knock.entries.single.payload, '<b 0xdeadbeef>');
      expect(knock.entries.single.expectedResponse, '<b 0xc0ffee>');
      expect(knock.entries.single.timeout, const Duration(milliseconds: 900));
    });

    test('an entry that cannot be read whole is dropped', () {
      final knock = decodeKnock(<String, Object?>{
        'send_payload': <Object?>[
          _entry(payload: 'hello'),
          _entry(protocol: 'sctp'),
          _entry(endpoint: '198.51.100.9'),
          _entry(endpoint: '198.51.100.9:0'),
          _entry(expected: 'not tags either'),
          _entry(),
        ],
      });

      expect(knock.entries, hasLength(1));
    });

    test('an IPv6 literal is read out of its brackets', () {
      final knock = decodeKnock(<String, Object?>{
        'send_payload': <Object?>[_entry(endpoint: '[2001:db8::1]:51820')],
      });

      expect(knock.entries.single.host, '2001:db8::1');
      expect(knock.entries.single.port, 51820);
    });

    test('nothing is allowed until somebody says so', () {
      final asked = decodeKnock(<String, Object?>{
        'send_payload': <Object?>[_entry()],
      });
      final agreed = decodeKnock(<String, Object?>{
        'send_payload': <Object?>[_entry()],
        'knockAllowed': true,
      });

      expect(asked.allowed, isFalse);
      expect(asked.acts, isFalse);
      expect(agreed.acts, isTrue);
    });

    test('an agreement about entries that are gone is not an agreement', () {
      final knock = decodeKnock(<String, Object?>{'knockAllowed': true});

      expect(knock.isEmpty, isTrue);
      expect(knock.allowed, isFalse);
    });

    test('the same address twice is named once', () {
      final knock = decodeKnock(<String, Object?>{
        'send_payload': <Object?>[
          _entry(),
          _entry(payload: '<r 8>'),
          _entry(endpoint: '198.51.100.9:4321'),
        ],
      });

      expect(knock.endpoints, ['198.51.100.9:1234', '198.51.100.9:4321']);
    });
  });

  group('writing a knock', () {
    test('the entries survive a round trip and the agreement does not', () {
      final server = decodeServer(
        id: 'a',
        json: <String, Object?>{
          ...amneziaServerJson(),
          'send_payload': <Object?>[_entry(expected: '<b 0xc0ffee>')],
          'knockAllowed': true,
        },
      );

      final exported = encodeServer(server);
      final stored = encodeServer(server, includeLocalState: true);

      expect(decodeKnock(exported).entries, server.knock.entries);
      expect(
        exported.containsKey('knockAllowed'),
        isFalse,
        reason: 'an agreement is not part of the offer being passed on',
      );
      expect(decodeKnock(stored).allowed, isTrue);
    });

    test('a server that asks for nothing writes no key', () {
      final server = decodeServer(id: 'a', json: amneziaServerJson());

      expect(encodeServer(server).containsKey('send_payload'), isFalse);
    });
  });

  group('an endpoint', () {
    test('is a host and a port, or it is nothing', () {
      expect(parseKnockEndpoint('example.org:80'), (
        host: 'example.org',
        port: 80,
      ));
      expect(parseKnockEndpoint('[::1]:53'), (host: '::1', port: 53));
      expect(parseKnockEndpoint('example.org'), isNull);
      expect(parseKnockEndpoint('example.org:'), isNull);
      expect(parseKnockEndpoint(':80'), isNull);
      expect(parseKnockEndpoint('example.org:70000'), isNull);
      expect(parseKnockEndpoint('[::1:53'), isNull);
    });
  });
}
