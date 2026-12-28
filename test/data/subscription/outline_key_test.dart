import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/subscription/outline_key.dart';

const String _shared = '''
transport:
  \$type: tcpudp
  tcp:
    <<: &shared
      \$type: shadowsocks
      endpoint: ss.example.com:4321
      cipher: chacha20-ietf-poly1305
      secret: SECRET
  udp: *shared
''';

OutlineKey? _key(String yaml) => readOutlineKey(readYamlDocument(yaml) ?? {});

String _link(String host, int port) => shadowsocksLink(
  host: host,
  port: port,
  method: 'chacha20-ietf-poly1305',
  password: 'SECRET',
);

void main() {
  group('an Outline access key', () {
    test('anchors and merge keys make one server for TCP and UDP', () {
      expect(
        _key(_shared),
        isA<OutlineServer>().having(
          (key) => key.link,
          'link',
          _link('ss.example.com', 4321),
        ),
      );
    });

    test('first-supported takes the plain endpoint after a websocket', () {
      final key = _key('''
transport:
  \$type: tcpudp
  tcp:
    \$type: shadowsocks
    endpoint:
      \$type: first-supported
      options:
        - \$type: websocket
          url: wss://example.com/SECRET_PATH/tcp
        - "[2001:db8::7]:443"
    cipher: chacha20-ietf-poly1305
    secret: SECRET
''');

      expect(
        key,
        isA<OutlineServer>().having(
          (key) => key.link,
          'link',
          _link('2001:db8::7', 443),
        ),
      );
    });

    test('what XRay cannot carry is named, never read half', () {
      expect(
        _key(_shared.replaceFirst('  udp: *shared', '    prefix: "POST "')),
        isA<OutlineUnsupported>().having(
          (key) => key.failure,
          'why',
          const ConfigFailure(
            ConfigFailureReason.unsupportedXrayFeature,
            detail: 'prefix',
          ),
        ),
      );
      expect(
        _key('''
transport:
  \$type: tcpudp
  tcp:
    \$type: shadowsocks
    endpoint: {\$type: websocket, url: "wss://example.com/tcp"}
    cipher: chacha20-ietf-poly1305
    secret: SECRET
'''),
        isA<OutlineUnsupported>().having(
          (key) => key.failure,
          'why',
          const ConfigFailure(
            ConfigFailureReason.unsupportedXrayFeature,
            detail: 'websocket',
          ),
        ),
      );
      expect(
        _key(
          _shared.replaceFirst(
            '  udp: *shared',
            '  udp:\n    <<: *shared\n    endpoint: ss.example.com:53',
          ),
        ),
        isA<OutlineUnsupported>().having(
          (key) => key.failure,
          'why',
          const ConfigFailure(
            ConfigFailureReason.unsupportedXrayFeature,
            detail: 'transport.udp',
          ),
        ),
      );
    });

    test('an error is the provider\'s message and its details', () {
      expect(
        _key('''
error:
  message: Quota exceeded
  details: Used 100GB out of 100GB
'''),
        isA<OutlineRefusal>()
            .having((key) => key.message, 'message', 'Quota exceeded')
            .having((key) => key.details, 'details', 'Used 100GB out of 100GB'),
      );
    });

    test('the legacy object reads alike in YAML and JSON', () {
      expect(
        _key('''
server: ss.example.com
server_port: 4321
method: chacha20-ietf-poly1305
password: SECRET
'''),
        isA<OutlineServer>().having(
          (key) => key.link,
          'link',
          _link('ss.example.com', 4321),
        ),
      );
      expect(readOutlineKey({'outbounds': <Object?>[]}), isNull);
    });

    test('text that is not one YAML mapping is nothing', () {
      expect(readYamlDocument('- a\n- b'), isNull);
      expect(readYamlDocument('key: [unclosed'), isNull);
    });
  });
}
