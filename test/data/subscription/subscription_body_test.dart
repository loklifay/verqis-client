import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/subscription/subscription_body.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/subscription.dart';

import '../config/config_fixtures.dart';

const String _vless =
    'vless://4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31@de.example.org:443'
    '?security=tls&sni=de.example.org#%F0%9F%87%A9%F0%9F%87%AA%20Frankfurt';
const String _trojan =
    'trojan://secret@nl.example.org:443?security=tls#Amsterdam';

String _base64(String text) => base64.encode(utf8.encode(text));

/// The entry Remnawave writes where it serves no server.
String _placeholder(String words) =>
    'vless://00000000-0000-0000-0000-000000000000@0.0.0.0:1'
    '?encryption=none&type=tcp&security=none#${Uri.encodeComponent(words)}';

Map<String, Object?> _pool({
  Map<String, Object?>? routing,
}) => <String, Object?>{
  'remarks': 'Pool',
  'inbounds': <Object?>[
    <String, Object?>{'protocol': 'socks', 'port': 10808},
  ],
  'outbounds': <Object?>[
    for (final (tag, host) in [('a', 'a.example'), ('b', 'b.example')])
      <String, Object?>{
        'tag': tag,
        'protocol': 'trojan',
        'settings': <String, Object?>{
          'servers': <Object?>[
            <String, Object?>{'address': host, 'port': 443, 'password': 'x'},
          ],
        },
      },
    <String, Object?>{'tag': 'direct', 'protocol': 'freedom'},
  ],
  'routing': ?routing,
};

List<String> _names(ParsedSubscription parsed) => [
  for (final server in parsed.servers) server.server.name,
];

void main() {
  group('the body', () {
    test('base64 lines become servers in the order given', () {
      final parsed = parseSubscription(_base64('$_vless\n$_trojan\n'));

      expect(_names(parsed), ['🇩🇪 Frankfurt', 'Amsterdam']);
      expect(parsed.skipped, isEmpty);
    });

    test('a large body read apart from the interface reads the same', () async {
      final body = [
        for (var index = 0; index < 200; index++)
          'trojan://secret@node$index.example.org:443?security=tls#Node%20$index',
        'socks://dXNlcjpwYXNz@203.0.113.9:1080#Proxy',
      ].join('\n');
      const headers = {'profile-title': 'Provider'};

      final apart = await parseSubscriptionApart(body, headers: headers);
      final here = parseSubscription(body, headers: headers);

      expect(_names(apart), _names(here));
      expect(apart.servers.map((node) => node.identity), [
        for (final node in here.servers) node.identity,
      ]);
      expect(apart.skipped.single.name, 'Proxy');
      expect(apart.meta.title, here.meta.title);
    });

    test('plain lines read the same', () {
      expect(_names(parseSubscription('$_trojan\n\n$_vless')), [
        'Amsterdam',
        '🇩🇪 Frankfurt',
      ]);
    });

    test('a scheme the core cannot carry is skipped and named', () {
      final parsed = parseSubscription(
        '$_trojan\nsocks://dXNlcjpwYXNz@203.0.113.9:1080#Proxy\n',
      );

      expect(_names(parsed), ['Amsterdam']);
      expect(parsed.skipped.single.name, 'Proxy');
    });

    test('a protocol no engine carries is skipped by its name', () {
      final parsed = parseSubscription(
        '$_trojan\n'
        'tuic://4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31:pass@203.0.113.9:443#Tokyo\n'
        'anytls://pass@203.0.113.10:443\n'
        'mierus://user:pass@203.0.113.11?port=6666&protocol=TCP&profile=Oslo\n'
        'mieru://CpYBCgdkZWZhdWx0\n',
      );

      expect(_names(parsed), ['Amsterdam']);
      expect(parsed.skipped, const [
        SkippedNode(
          name: 'Tokyo',
          failure: ConfigFailure(
            ConfigFailureReason.unsupportedProtocol,
            detail: 'tuic',
          ),
        ),
        SkippedNode(
          name: 'anytls',
          failure: ConfigFailure(
            ConfigFailureReason.unsupportedProtocol,
            detail: 'anytls',
          ),
        ),
        SkippedNode(
          name: 'mierus',
          failure: ConfigFailure(
            ConfigFailureReason.unsupportedProtocol,
            detail: 'mierus',
          ),
        ),
        SkippedNode(
          name: 'mieru',
          failure: ConfigFailure(
            ConfigFailureReason.unsupportedProtocol,
            detail: 'mieru',
          ),
        ),
      ]);
    });

    test('routing profiles and metadata lines are not servers', () {
      final parsed = parseSubscription(
        '#profile-title: Body title\n'
        'happ://routing/onadd/e30=\n'
        '$_trojan\n',
      );

      expect(_names(parsed), ['Amsterdam']);
      expect(parsed.skipped, isEmpty);
      expect(parsed.meta.title, 'Body title');
    });

    test('an AmneziaWG link carries its conf and its name', () {
      final link =
          'awg://${base64Url.encode(utf8.encode(awgConf)).replaceAll('=', '')}'
          '#Home%20AWG';

      final parsed = parseSubscription(link);

      expect(_names(parsed), ['Home AWG']);
      expect(
        parsed.servers.single.server.defaultContainer?.containerName,
        'amnezia-awg',
      );
    });

    test('a balanced document stays one server that picks among them', () {
      final document = _pool(
        routing: <String, Object?>{
          'balancers': <Object?>[
            <String, Object?>{
              'tag': 'pool',
              'selector': <Object?>['a', 'b'],
            },
          ],
          'rules': <Object?>[
            <String, Object?>{
              'domain': <Object?>['geosite:category-ru'],
              'outboundTag': 'direct',
            },
            <String, Object?>{'network': 'tcp,udp', 'balancerTag': 'pool'},
          ],
        },
      );

      final parsed = parseSubscription(jsonEncode([document]));

      expect(_names(parsed), ['Pool']);
      final server = parsed.servers.single.server;
      expect(server.hostName, 'a.example');
      final config = server.defaultContainer?.protocolConfig;
      final native = config is XrayProtocolConfig
          ? config.clientConfig?.nativeConfig
          : null;
      expect((jsonDecode(native ?? '{}') as Map<String, Object?>)['routing'], {
        'balancers': [
          {
            'tag': 'pool',
            'selector': ['a', 'b'],
          },
        ],
        'rules': [
          {'network': 'tcp,udp', 'balancerTag': 'pool'},
        ],
      });
    });

    test('a document that only lists servers is split into them', () {
      final parsed = parseSubscription(jsonEncode([_pool()]));

      expect(_names(parsed), ['Pool · a', 'Pool · b']);
      expect(
        [for (final server in parsed.servers) server.server.hostName],
        ['a.example', 'b.example'],
      );
    });

    test('a document of one server stays whole with its name', () {
      final parsed = parseSubscription(
        jsonEncode({...xrayDocument(), 'remarks': 'Whole'}),
      );

      expect(_names(parsed), ['Whole']);
    });

    test('SIP008 servers read as their ss:// links, usage included', () {
      final parsed = parseSubscription(
        jsonEncode({
          'version': 1,
          'servers': [
            {
              'id': '27b8a625-4f4b-4428-9f0f-8a2317db7c79',
              'remarks': 'Tokyo',
              'server': '198.51.100.7',
              'server_port': 8388,
              'password': 's3cret',
              'method': 'chacha20-ietf-poly1305',
            },
            {
              'remarks': 'Obfuscated',
              'server': '198.51.100.8',
              'server_port': 8388,
              'password': 's3cret',
              'method': 'aes-256-gcm',
              'plugin': 'v2ray-plugin',
            },
          ],
          'bytes_used': 300,
          'bytes_remaining': 700,
        }),
      );
      final link =
          'ss://${base64Url.encode(utf8.encode('chacha20-ietf-poly1305:s3cret')).replaceAll('=', '')}'
          '@198.51.100.7:8388';

      expect(_names(parsed), ['Tokyo']);
      expect(
        parsed.servers.single.identity,
        parseSubscription(link).servers.single.identity,
      );
      expect(
        parsed.skipped.single.failure,
        const ConfigFailure(
          ConfigFailureReason.shadowsocksPlugin,
          detail: 'v2ray-plugin',
        ),
      );
      expect(parsed.meta.usage?.used, 300);
      expect(parsed.meta.usage?.total, 1000);
    });

    test('an Outline dynamic key is one server, a prefixed one skipped', () {
      final key = {
        'server': '2001:db8::7',
        'server_port': 443,
        'password': 's3cret',
        'method': 'chacha20-ietf-poly1305',
      };

      final parsed = parseSubscription(jsonEncode(key));

      expect(parsed.servers.single.server.hostName, '2001:db8::7');
      expect(
        parseSubscription(jsonEncode({...key, 'prefix': '\u0016\u0003\u0001'}))
            .skipped
            .single,
        isA<SkippedNode>()
            .having((node) => node.name, 'name', '2001:db8::7')
            .having(
              (node) => node.failure,
              'failure',
              const ConfigFailure(
                ConfigFailureReason.unsupportedXrayFeature,
                detail: 'prefix',
              ),
            ),
      );
    });

    test('an Outline key in YAML is read past its comments', () {
      final parsed = parseSubscription(
        '# issued for one device\n'
        'transport:\n'
        '  \$type: tcpudp\n'
        '  tcp: &shared\n'
        '    \$type: shadowsocks\n'
        '    endpoint: 198.51.100.7:443\n'
        '    cipher: chacha20-ietf-poly1305\n'
        '    secret: s3cret\n'
        '  udp: *shared\n',
      );

      expect(parsed.servers.single.server.hostName, '198.51.100.7');
      expect(parsed.meta.refusal, isNull);
    });

    test('a refusal is no server and no skipped line', () {
      final parsed = parseSubscription(
        jsonEncode({
          'error': {'message': 'Quota exceeded'},
        }),
      );

      expect(parsed.servers, isEmpty);
      expect(parsed.skipped, isEmpty);
      expect(parsed.meta.refusal?.message, 'Quota exceeded');
    });

    test('a placeholder on the loopback is no server either', () {
      final pair = base64Url.encode(utf8.encode('aes-256-gcm:x'));
      final parsed = parseSubscription(
        'ss://$pair@127.0.0.1:1#Subscription%20expired\n'
        'ss://$pair@127.0.0.2:1#Renew%20it',
      );

      expect(parsed.servers, isEmpty);
      expect(parsed.meta.notice, 'Subscription expired\nRenew it');
    });

    test('a placeholder entry is no server and gives its name as words', () {
      final parsed = parseSubscription(
        _base64('${_placeholder('Подписка истекла')}\n$_trojan'),
      );
      final alone = parseSubscription(_placeholder('Подписка истекла'));
      final document = parseSubscription(
        jsonEncode([
          <String, Object?>{
            'remarks': 'Подписка истекла',
            'inbounds': <Object?>[
              <String, Object?>{'protocol': 'socks', 'port': 10808},
            ],
            'outbounds': <Object?>[
              <String, Object?>{
                'tag': 'proxy',
                'protocol': 'vless',
                'settings': <String, Object?>{
                  'vnext': <Object?>[
                    <String, Object?>{
                      'address': '0.0.0.0',
                      'port': 1,
                      'users': <Object?>[
                        <String, Object?>{
                          'id': '00000000-0000-0000-0000-000000000000',
                          'encryption': 'none',
                        },
                      ],
                    },
                  ],
                },
              },
            ],
          },
        ]),
      );

      expect(parsed.servers.map((entry) => entry.server.name), ['Amsterdam']);
      expect(parsed.skipped, isEmpty);
      expect(parsed.meta.notice, 'Подписка истекла');
      expect(document.servers, isEmpty);
      expect(document.meta.notice, 'Подписка истекла');
      expect(
        emptySubscription(alone),
        const SubscriptionFailure(
          SubscriptionFailureReason.provider,
          said: 'Подписка истекла',
        ),
      );
    });

    test('the same server twice keeps its first place', () {
      expect(parseSubscription('$_trojan\n$_trojan').servers, hasLength(1));
    });

    test('a renamed server keeps its identity, a changed one does not', () {
      final first = parseSubscription(_trojan).servers.single.identity;

      expect(
        parseSubscription(_trojan.replaceFirst('#Amsterdam', '#Elsewhere'))
            .servers
            .single
            .identity,
        first,
      );
      expect(
        parseSubscription(_trojan.replaceFirst('secret', 'rotated'))
            .servers
            .single
            .identity,
        isNot(first),
      );
    });
  });

  group('the headers', () {
    test('win over the body and decode base64 values', () {
      final parsed = parseSubscription(
        '#profile-title: From the body\n$_trojan',
        headers: {
          'profile-title': 'base64:${_base64('Провайдер')}',
          'profile-update-interval': '6',
          'announce': 'base64:${_base64('Обслуживание в полночь')}',
          'support-url': 'https://t.me/support',
          'profile-web-page-url': 'http://plain.example',
        },
      );

      expect(parsed.meta.title, 'Провайдер');
      expect(parsed.meta.updateHours, 6);
      expect(parsed.meta.announce, 'Обслуживание в полночь');
      expect(parsed.meta.supportUrl, 'https://t.me/support');
      expect(parsed.meta.webPageUrl, isNull, reason: 'https only');
    });

    test('a backup link is taken from either, https only', () {
      final fromHeader = parseSubscription(
        _trojan,
        headers: {
          'fallback-url': 'base64:${_base64('https://backup.example/s')}',
        },
      );
      final fromBody = parseSubscription(
        '#fallback-url: https://body.example/s\n$_trojan',
      );
      final plain = parseSubscription(
        _trojan,
        headers: {'fallback-url': 'http://plain.example/s'},
      );

      expect(fromHeader.meta.fallbackUrl, 'https://backup.example/s');
      expect(fromBody.meta.fallbackUrl, 'https://body.example/s');
      expect(plain.meta.fallbackUrl, isNull);
    });

    test('the announce link is taken from either, https only', () {
      final fromHeader = parseSubscription(
        _trojan,
        headers: {'announce-url': 'https://t.me/provider/42'},
      );
      final fromBody = parseSubscription(
        '#announce-url: https://body.example/news\n$_trojan',
      );
      final plain = parseSubscription(
        _trojan,
        headers: {'announce-url': 'http://plain.example/news'},
      );

      expect(fromHeader.meta.announceUrl, 'https://t.me/provider/42');
      expect(fromBody.meta.announceUrl, 'https://body.example/news');
      expect(plain.meta.announceUrl, isNull);
    });

    test('update-always asks for a fetch at every launch by true alone', () {
      final fromHeader = parseSubscription(
        _trojan,
        headers: {'update-always': ' TRUE '},
      );
      final fromBody = parseSubscription('#update-always: true\n$_trojan');
      final other = parseSubscription(_trojan, headers: {'update-always': '1'});

      expect(fromHeader.meta.refreshesOnLaunch, isTrue);
      expect(fromBody.meta.refreshesOnLaunch, isTrue);
      expect(other.meta.refreshesOnLaunch, isFalse);
      expect(parseSubscription(_trojan).meta.refreshesOnLaunch, isFalse);
    });

    test('a rule set is offered by its header or a Happ profile', () {
      final ours = parseSubscription(
        '$_trojan\nhapp://routing/add/e30=',
        headers: {'verqis-rules': 'https://rules.example/set.json'},
      );
      final happHeader = parseSubscription(
        _trojan,
        headers: {'routing': 'happ://routing/off'},
      );
      final happBody = parseSubscription('$_trojan\nhapp://routing/add/e30=');
      final plain = parseSubscription(
        _trojan,
        headers: {'verqis-rules': 'http://rules.example/set.json'},
      );

      expect(ours.meta.rulesUrl, 'https://rules.example/set.json');
      expect(happHeader.meta.happRouting, 'happ://routing/off');
      expect(happBody.meta.happRouting, 'happ://routing/add/e30=');
      expect(happBody.servers, hasLength(1));
      expect(plain.meta.rulesUrl, isNull);
    });

    test('the usage reads seconds and milliseconds alike', () {
      final seconds = parseSubscription(
        _trojan,
        headers: {
          'subscription-userinfo':
              'upload=100; download=200; total=1000; expire=1767225600',
        },
      ).meta.usage;
      final milliseconds = parseSubscription(
        _trojan,
        headers: {'subscription-userinfo': 'expire=1767225600000'},
      ).meta.usage;

      expect(seconds?.used, 300);
      expect(seconds?.total, 1000);
      expect(seconds?.expire, milliseconds?.expire);
      expect(seconds?.expire?.toUtc().year, 2026);
    });

    test('the next reset rides beside the usage and never alone', () {
      SubscriptionUsage? usageWith(Map<String, String> headers) =>
          parseSubscription(
            _trojan,
            headers: {'subscription-refill-date': '1767225600', ...headers},
          ).meta.usage;

      expect(
        usageWith({'subscription-userinfo': 'total=1000'})?.refill?.toUtc(),
        DateTime.utc(2026),
      );
      expect(usageWith(const {}), isNull);
      expect(
        usageWith(const {
          'subscription-userinfo': 'total=1000',
          'subscription-refill-date': 'monthly',
        })?.refill,
        isNull,
      );
    });

    test('the usage takes fractions and drops what no date holds', () {
      final usage = parseSubscription(
        _trojan,
        headers: {
          'subscription-userinfo':
              'upload=100.0; download=200.7; total=-5; '
              'expire=99999999999999999',
        },
      ).meta.usage;

      expect(usage?.upload, 100);
      expect(usage?.download, 200);
      expect(usage?.total, isNull);
      expect(usage?.expire, isNull);
    });

    test('a device limit reads from the panel\'s headers', () {
      SubscriptionFailure failureOf(
        Map<String, String> headers, {
        bool sentDeviceId = false,
      }) => emptySubscription(
        parseSubscription('', headers: headers),
        sentDeviceId: sentDeviceId,
      );

      expect(
        failureOf({
          'x-hwid-max-devices-reached': 'true',
          'x-hwid-limit': 'true',
        }),
        const SubscriptionFailure(SubscriptionFailureReason.deviceLimit),
      );
      expect(
        failureOf({'x-device-error': 'limit_reached', 'x-hwid-limit': 'true'}),
        const SubscriptionFailure(SubscriptionFailureReason.deviceLimit),
      );
      expect(
        failureOf({'x-hwid-not-supported': 'true', 'x-hwid-limit': 'true'}),
        const SubscriptionFailure(SubscriptionFailureReason.deviceIdRequired),
      );
      expect(
        failureOf({'x-hwid-limit': 'true'}, sentDeviceId: true),
        const SubscriptionFailure(SubscriptionFailureReason.deviceLimit),
      );
      expect(
        failureOf({'x-hwid-limit': 'true'}),
        const SubscriptionFailure(SubscriptionFailureReason.deviceIdRequired),
      );
      expect(
        failureOf({'x-hwid-active': 'true'}),
        const SubscriptionFailure(SubscriptionFailureReason.empty),
      );
    });

    test('a device limit takes the announce, then the placeholders', () {
      final announced = parseSubscription(
        _placeholder('Лимит устройств'),
        headers: {
          'x-hwid-max-devices-reached': 'true',
          'announce': 'base64:${_base64('Удалите устройство в боте')}',
        },
      );
      final placeholders = parseSubscription(
        _placeholder('Лимит устройств'),
        headers: {'x-hwid-max-devices-reached': 'true'},
      );

      expect(announced.servers, isEmpty);
      expect(
        emptySubscription(announced),
        const SubscriptionFailure(
          SubscriptionFailureReason.deviceLimit,
          said: 'Удалите устройство в боте',
        ),
      );
      expect(
        emptySubscription(placeholders),
        const SubscriptionFailure(
          SubscriptionFailureReason.deviceLimit,
          said: 'Лимит устройств',
        ),
      );
    });
  });
}
