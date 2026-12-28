import 'dart:convert';

import 'package:verqis_client/data/config/xray_links.dart';
import 'package:flutter_test/flutter_test.dart';

/// Share links carry base64 in three dialects, and the tests do the same.
String _base64Url(String text) =>
    base64Url.encode(utf8.encode(text)).replaceAll('=', '');

String _base64(String text) => base64.encode(utf8.encode(text));

XrayLink _parsed(String link) {
  final parsed = parseXrayLink(link);
  if (parsed == null) fail('the link did not parse: $link');
  return parsed;
}

Map<String, Object?> _outbound(XrayLink link) =>
    (link.document['outbounds']! as List).first as Map<String, Object?>;

Map<String, Object?> _stream(XrayLink link) =>
    _outbound(link)['streamSettings']! as Map<String, Object?>;

Map<String, Object?> _settings(XrayLink link) =>
    _outbound(link)['settings']! as Map<String, Object?>;

void main() {
  group('vless', () {
    const link =
        'vless://4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31@vpn.example.org:443'
        '?type=tcp&security=reality&flow=xtls-rprx-vision&fp=chrome'
        '&pbk=HgFeDcBa987654321&sid=a1b2c3d4e5f60718'
        '&sni=www.googletagmanager.com&spx=%2F#Berlin';

    test('the server, the user and the flow land where xray reads them', () {
      final parsed = _parsed(link);
      final settings = _settings(parsed);

      expect(_outbound(parsed)['protocol'], 'vless');
      expect(settings['address'], 'vpn.example.org');
      expect(settings['port'], 443);
      expect(settings['id'], '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31');
      expect(settings['encryption'], 'none');
      expect(settings['flow'], 'xtls-rprx-vision');
      expect(parsed.hostName, 'vpn.example.org');
      expect(parsed.name, 'Berlin');
      expect(parsed.isShadowSocks, isFalse);
    });

    test('reality parameters keep their own names', () {
      final stream = _stream(_parsed(link));
      final reality = stream['realitySettings']! as Map<String, Object?>;

      expect(stream['security'], 'reality');
      expect(reality['serverName'], 'www.googletagmanager.com');
      expect(reality['fingerprint'], 'chrome');
      expect(reality['publicKey'], 'HgFeDcBa987654321');
      expect(reality['shortId'], 'a1b2c3d4e5f60718');
      expect(reality['spiderX'], '/');
    });

    test('the ML-DSA-65 key rides as pqv', () {
      final reality =
          _stream(
                _parsed(link.replaceFirst('#', '&pqv=bWxkc2E2NS12ZXJpZnk#')),
              )['realitySettings']!
              as Map<String, Object?>;

      expect(reality['mldsa65Verify'], 'bWxkc2E2NS12ZXJpZnk');
      expect(
        (_stream(_parsed(link))['realitySettings']! as Map<String, Object?>)
            .containsKey('mldsa65Verify'),
        isFalse,
      );
    });

    test('tcp is the default and stays unwritten', () {
      expect(_stream(_parsed(link)).containsKey('network'), isFalse);
    });

    test('a websocket link keeps its path, host and alpn', () {
      final parsed = _parsed(
        'vless://uuid-1@cdn.example.net:8443'
        '?type=ws&security=tls&path=%2Fapi&host=front.example.net'
        '&alpn=h2%2Chttp%2F1.1&sni=front.example.net#%D0%91%D0%B5%D1%80%D0%BB%D0%B8%D0%BD',
      );
      final stream = _stream(parsed);
      final ws = stream['wsSettings']! as Map<String, Object?>;
      final tls = stream['tlsSettings']! as Map<String, Object?>;

      expect(stream['network'], 'ws');
      expect(ws['path'], '/api');
      expect(
        (ws['headers']! as Map<String, Object?>)['Host'],
        'front.example.net',
      );
      // A websocket needs HTTP/1.1, so h2 is dropped as the original drops it.
      expect(tls['alpn'], ['http/1.1']);
      expect(parsed.name, 'Берлин');
    });

    test('gRPC keeps its service name, authority and h2', () {
      final stream = _stream(
        _parsed(
          'vless://uuid-1@cdn.example.net:443?type=grpc&security=tls'
          '&serviceName=tun&authority=front.example.net&mode=multi'
          '&alpn=h2%2Chttp%2F1.1&sni=front.example.net',
        ),
      );
      final grpc = stream['grpcSettings']! as Map<String, Object?>;
      final tls = stream['tlsSettings']! as Map<String, Object?>;

      expect(stream['network'], 'grpc');
      expect(grpc['serviceName'], 'tun');
      expect(grpc['authority'], 'front.example.net');
      expect(grpc['multiMode'], isTrue);
      expect(tls['alpn'], ['h2', 'http/1.1']);
    });

    test('XHTTP carries its path, host, mode and extra', () {
      final extra = Uri.encodeComponent(
        jsonEncode({
          'xPaddingBytes': '100-1000',
          'xmux': {'maxConcurrency': '16-32'},
        }),
      );
      final stream = _stream(
        _parsed(
          'vless://uuid-1@cdn.example.net:443?type=xhttp&security=tls'
          '&path=%2Fxh&host=front.example.net&mode=stream-up&extra=$extra',
        ),
      );
      final xhttp = stream['xhttpSettings']! as Map<String, Object?>;

      expect(stream['network'], 'xhttp');
      expect(xhttp['path'], '/xh');
      expect(xhttp['host'], 'front.example.net');
      expect(xhttp['mode'], 'stream-up');
      expect(xhttp['extra'], {
        'xPaddingBytes': '100-1000',
        'xmux': {'maxConcurrency': '16-32'},
      });
    });

    test('splithttp is read as XHTTP, and a broken extra is left out', () {
      final stream = _stream(
        _parsed(
          'vless://uuid-1@host.example:443?type=splithttp&path=%2Fs'
          '&extra=%7Bbroken',
        ),
      );
      final xhttp = stream['xhttpSettings']! as Map<String, Object?>;

      expect(stream['network'], 'xhttp');
      expect(xhttp['path'], '/s');
      expect(xhttp.containsKey('extra'), isFalse);
    });

    test('an HTTP upgrade keeps its path and host and drops h2', () {
      final stream = _stream(
        _parsed(
          'vless://uuid-1@host.example:443?type=httpupgrade&security=tls'
          '&path=%2Fup&host=front.example.net&alpn=h2%2Chttp%2F1.1',
        ),
      );
      final upgrade = stream['httpupgradeSettings']! as Map<String, Object?>;
      final tls = stream['tlsSettings']! as Map<String, Object?>;

      expect(stream['network'], 'httpupgrade');
      expect(upgrade['path'], '/up');
      expect(upgrade['host'], 'front.example.net');
      expect(tls['alpn'], ['http/1.1']);
    });

    test('TLS takes the fingerprint, the pinned certificate and ECH', () {
      final tls =
          _stream(
                _parsed(
                  'vless://uuid-1@host.example:443?type=tcp&security=tls'
                  '&fp=firefox&pcs=AbCd&ech=echconfig',
                ),
              )['tlsSettings']!
              as Map<String, Object?>;

      expect(tls['fingerprint'], 'firefox');
      expect(tls['pinnedPeerCertSha256'], 'AbCd');
      expect(tls['echConfigList'], 'echconfig');
    });

    /// The core reverses the list, so the header is written last. In the other
    /// order an old server hears nothing (checked against Xray 25.10.15).
    test('mkcp turns its header and seed into the masks of v26', () {
      final stream = _stream(
        _parsed(
          'vless://uuid-1@host.example:2080?type=kcp&seed=s3ed&headerType=srtp',
        ),
      );

      expect(stream['network'], 'kcp');
      expect(stream.containsKey('kcpSettings'), isFalse);
      expect(stream['finalmask'], {
        'udp': [
          {
            'type': 'mkcp-legacy',
            'settings': {'value': 's3ed'},
          },
          {
            'type': 'mkcp-legacy',
            'settings': {'header': 'srtp'},
          },
        ],
      });
    });

    test('a dns header takes its domain from the host of the link', () {
      final stream = _stream(
        _parsed(
          'vless://uuid-1@host.example:2080?type=kcp&headerType=dns'
          '&host=cdn.example.org',
        ),
      );

      expect((stream['finalmask']! as Map)['udp'], [
        {'type': 'mkcp-legacy', 'settings': <String, Object?>{}},
        {
          'type': 'mkcp-legacy',
          'settings': {'header': 'dns', 'value': 'cdn.example.org'},
        },
      ]);
    });

    test('an unsealed mkcp header keeps the old obfuscation under it', () {
      final stream = _stream(
        _parsed(
          'vless://uuid-1@host.example:2080?type=kcp&headerType=wechat-video',
        ),
      );

      expect(stream['finalmask'], {
        'udp': [
          {'type': 'mkcp-legacy', 'settings': <String, Object?>{}},
          {
            'type': 'mkcp-legacy',
            'settings': {'header': 'wechat'},
          },
        ],
      });
    });

    test('an mkcp header the core does not know refuses the link', () {
      expect(
        parseXrayLink(
          'vless://uuid-1@host.example:2080?type=kcp&headerType=quic',
        ),
        isNull,
      );
    });

    test('mkcp takes mtu and tti, and type is never its header', () {
      final kcp =
          _stream(
                _parsed(
                  'vless://uuid-1@host.example:2080?type=kcp&mtu=1350&tti=50',
                ),
              )['kcpSettings']!
              as Map<String, Object?>;

      expect(kcp, {'mtu': 1350, 'tti': 50});
    });

    test('the final mask and the certificate name ride as fm and vcn', () {
      final stream = _stream(
        _parsed(
          'vless://uuid-1@host.example:443?security=tls&vcn=cdn.example'
          '&fm=%7B%22tcp%22%3A%5B%7B%22type%22%3A%22fragment%22%7D%5D%7D',
        ),
      );

      expect(
        (stream['tlsSettings']! as Map)['verifyPeerCertByName'],
        'cdn.example',
      );
      expect(stream['finalmask'], {
        'tcp': [
          {'type': 'fragment'},
        ],
      });
    });

    test('vision rides TLS and VLESS Encryption as it rides REALITY', () {
      for (final carrier in [
        'security=tls',
        'encryption=mlkem768x25519plus.native.0rtt.a2V5',
      ]) {
        final parsed = _parsed(
          'vless://uuid-1@host.example:443?flow=xtls-rprx-vision&$carrier',
        );

        expect(_settings(parsed)['flow'], 'xtls-rprx-vision', reason: carrier);
      }
    });

    test('an HTTP header over tcp keeps its paths and hosts', () {
      final stream = _stream(
        _parsed(
          'vless://uuid-1@host.example:80?type=tcp&headerType=http'
          '&path=%2Fa%2C%2Fb&host=front.example.net',
        ),
      );

      expect(stream['tcpSettings'], {
        'header': {
          'type': 'http',
          'request': {
            'path': ['/a', '/b'],
            'headers': {
              'Host': ['front.example.net'],
            },
          },
        },
      });
    });

    test('a bare plus of ECH is not read as a space', () {
      final stream = _stream(
        _parsed(
          'vless://uuid-1@host.example:443?security=tls'
          '&ech=cloudflare-ech.com+https://1.1.1.1/dns-query',
        ),
      );

      expect(
        (stream['tlsSettings']! as Map)['echConfigList'],
        'cloudflare-ech.com+https://1.1.1.1/dns-query',
      );
    });

    test('TLS without a server name takes the host, REALITY does not', () {
      Object? nameUnder(String security) {
        final stream = _stream(
          _parsed(
            'vless://uuid-1@198.51.100.7:443?type=ws&host=front.example.net'
            '&security=$security&pbk=key',
          ),
        );
        return (stream['${security}Settings'] as Map?)?['serverName'];
      }

      expect(nameUnder('tls'), 'front.example.net');
      expect(nameUnder('reality'), isNull);
    });

    test('the heartbeat and the cipher suites are kept', () {
      final stream = _stream(
        _parsed(
          'vless://uuid-1@host.example:443?type=ws&security=tls'
          '&heartbeatPeriod=30&cs=TLS_AES_128_GCM_SHA256',
        ),
      );

      expect((stream['wsSettings']! as Map)['heartbeatPeriod'], 30);
      expect(
        (stream['tlsSettings']! as Map)['cipherSuites'],
        'TLS_AES_128_GCM_SHA256',
      );
    });

    test('no flow without a handshake to ride on', () {
      final parsed = _parsed(
        'vless://uuid-1@host.example:80?flow=xtls-rprx-vision',
      );
      final settings = _settings(parsed);

      expect(settings.containsKey('flow'), isFalse);
    });
  });

  group('vmess', () {
    test('the base64 dialect is read field by field', () {
      final payload = _base64(
        jsonEncode({
          'v': '2',
          'ps': 'Tokyo',
          'add': '198.51.100.7',
          'port': '443',
          'id': 'c0ffee00-dead-beef-cafe-000000000001',
          'aid': '0',
          'net': 'ws',
          'type': 'none',
          'host': 'front.example.net',
          'path': '/ws',
          'tls': 'tls',
          'scy': 'auto',
        }),
      );

      final parsed = _parsed('vmess://$payload');
      final settings = _settings(parsed);
      final stream = _stream(parsed);

      expect(_outbound(parsed)['protocol'], 'vmess');
      expect(settings['address'], '198.51.100.7');
      expect(settings['port'], 443);
      expect(settings['id'], 'c0ffee00-dead-beef-cafe-000000000001');
      expect(settings['alterId'], 0);
      expect(settings['security'], 'auto');
      expect(stream['network'], 'ws');
      expect((stream['wsSettings']! as Map<String, Object?>)['path'], '/ws');
      expect(
        (stream['tlsSettings']! as Map<String, Object?>)['serverName'],
        'front.example.net',
      );
      expect(parsed.name, 'Tokyo');
    });

    test('h2 in a vmess blob means http to xray', () {
      final payload = _base64(
        jsonEncode({
          'add': 'host.example',
          'port': 443,
          'id': 'uuid-1',
          'net': 'h2',
          'path': '/h2',
        }),
      );

      expect(_stream(_parsed('vmess://$payload'))['network'], 'http');
    });

    XrayLink blob(Map<String, Object?> fields) => _parsed(
      'vmess://${_base64(jsonEncode({'add': 'host.example', 'port': 443, 'id': 'uuid-1', ...fields}))}',
    );

    test('REALITY in a blob keeps its keys', () {
      final stream = _stream(
        blob(const {
          'net': 'tcp',
          'tls': 'reality',
          'sni': 'www.example.org',
          'fp': 'firefox',
          'pbk': 'HgFeDcBa987654321',
          'sid': 'a1b2',
          'spx': '/',
        }),
      );

      expect(stream['security'], 'reality');
      expect(stream['realitySettings'], {
        'serverName': 'www.example.org',
        'fingerprint': 'firefox',
        'publicKey': 'HgFeDcBa987654321',
        'shortId': 'a1b2',
        'spiderX': '/',
      });
    });

    test('an HTTP header in a blob keeps its path and host', () {
      final stream = _stream(
        blob(const {
          'net': 'tcp',
          'type': 'http',
          'path': '/a',
          'host': 'front.example.net',
        }),
      );

      expect(stream['tcpSettings'], {
        'header': {
          'type': 'http',
          'request': {
            'path': ['/a'],
            'headers': {
              'Host': ['front.example.net'],
            },
          },
        },
      });
    });

    test('XHTTP in a blob takes extra as an object and as text', () {
      const extra = {'xPaddingBytes': '100-1000', 'noGRPCHeader': true};
      for (final written in [extra, jsonEncode(extra)]) {
        final stream = _stream(
          blob({
            'net': 'xhttp',
            'type': 'packet-up',
            'path': '/x',
            'extra': written,
          }),
        );

        expect(stream['xhttpSettings'], {
          'path': '/x',
          'mode': 'packet-up',
          'extra': extra,
        });
      }
    });

    test('gRPC in a blob is multi by type and by mode', () {
      for (final key in ['type', 'mode']) {
        final stream = _stream(
          blob({'net': 'grpc', 'path': 'tunnel', key: 'multi'}),
        );

        expect(
          (stream['grpcSettings']! as Map)['multiMode'],
          isTrue,
          reason: key,
        );
      }
    });

    test('the mkcp seed of a blob is its path', () {
      final stream = _stream(
        blob(const {'net': 'kcp', 'path': 'letmein', 'host': 'unused'}),
      );

      expect(stream['finalmask'], {
        'udp': [
          {
            'type': 'mkcp-legacy',
            'settings': {'value': 'letmein'},
          },
        ],
      });
    });

    test('the url dialect splits network, tls, uuid and alterId', () {
      final parsed = _parsed(
        'vmess://ws+tls:c0ffee00-dead-beef-cafe-000000000001-7'
        '@host.example:443?path=%2Fx&host=front.example.net#Osaka',
      );
      final settings = _settings(parsed);
      final stream = _stream(parsed);

      expect(settings['id'], 'c0ffee00-dead-beef-cafe-000000000001');
      expect(settings['alterId'], 7);
      expect(stream['network'], 'ws');
      expect(stream['security'], 'tls');
      expect(parsed.name, 'Osaka');
    });
  });

  group('trojan', () {
    test('the password comes out of the userinfo decoded', () {
      final parsed = _parsed(
        'trojan://p%40ssw0rd@host.example:443'
        '?security=tls&sni=front.example.net&type=ws&path=%2Ft#Paris',
      );
      final server = _settings(parsed);
      final stream = _stream(parsed);

      expect(_outbound(parsed)['protocol'], 'trojan');
      expect(server['password'], 'p@ssw0rd');
      expect(server['address'], 'host.example');
      expect(server['port'], 443);
      expect(stream['network'], 'ws');
      expect(
        (stream['tlsSettings']! as Map<String, Object?>)['serverName'],
        'front.example.net',
      );
      expect(parsed.name, 'Paris');
    });

    test('a link that names no security is TLS, and none stays none', () {
      final implied = _stream(
        _parsed('trojan://secret@host.example:443?sni=front.example.net'),
      );
      final refused = _stream(
        _parsed('trojan://secret@host.example:80?security=none'),
      );

      expect(implied['security'], 'tls');
      expect(
        (implied['tlsSettings']! as Map)['serverName'],
        'front.example.net',
      );
      expect(refused.containsKey('security'), isFalse);
    });

    test('the deprecated peer is read as the server name', () {
      final stream = _stream(
        _parsed('trojan://pass@host.example:443?security=tls&peer=old.example'),
      );

      expect(
        (stream['tlsSettings']! as Map<String, Object?>)['serverName'],
        'old.example',
      );
    });
  });

  group('shadowsocks', () {
    test('the SIP002 dialect keeps method and password apart', () {
      final parsed = _parsed(
        'ss://${_base64Url('aes-256-gcm:s3cret')}@198.51.100.7:8388#Osaka',
      );
      final server = _settings(parsed);

      expect(_outbound(parsed)['protocol'], 'shadowsocks');
      expect(server['method'], 'aes-256-gcm');
      expect(server['password'], 's3cret');
      expect(server['address'], '198.51.100.7');
      expect(server['port'], 8388);
      expect(parsed.isShadowSocks, isTrue);
      expect(parsed.name, 'Osaka');
    });

    test('SIP022 and Outline leave the pair in clear, escaped', () {
      final server = _settings(
        _parsed(
          'ss://2022-blake3-aes-128-gcm:a%2Bb%3D@198.51.100.7:443/?outline=1',
        ),
      );

      expect(server['method'], '2022-blake3-aes-128-gcm');
      expect(server['password'], 'a+b=');
      expect(server['port'], 443);
    });

    test('padding escaped in the user info still reads', () {
      final server = _settings(
        _parsed(
          'ss://${_base64('aes-256-gcm:pass1').replaceAll('=', '%3D')}'
          '@198.51.100.7:8388#Nara',
        ),
      );

      expect(server['method'], 'aes-256-gcm');
      expect(server['password'], 'pass1');
    });

    test('the older dialect encodes the whole thing', () {
      final parsed = _parsed(
        'ss://${_base64('aes-256-gcm:s3cret@198.51.100.7:8388')}#Kyoto',
      );
      final server = _settings(parsed);

      expect(server['method'], 'aes-256-gcm');
      expect(server['password'], 's3cret');
      expect(server['address'], '198.51.100.7');
      expect(server['port'], 8388);
      expect(parsed.name, 'Kyoto');
    });

    test('a link with a plugin is not ours to read', () {
      final link =
          'ss://${_base64Url('aes-256-gcm:s3cret')}@198.51.100.7:8388'
          '?plugin=obfs-local%3Bobfs%3Dhttp';

      expect(isXrayLink(link), isFalse);
      expect(parseXrayLink(link), isNull);
    });

    test('an Outline key with a salt prefix is not ours either', () {
      final link =
          'ss://${_base64Url('chacha20-ietf-poly1305:s3cret')}'
          '@198.51.100.7:443/?outline=1&prefix=%16%03%01%00%C2%A8%01%01';

      expect(isXrayLink(link), isFalse);
    });
  });

  group('hysteria2', () {
    const pin =
        'ba:88:45:17:a1:0b:05:9a:8f:d3:3f:a9:6c:1a:2e:55'
        ':d5:44:32:51:22:c8:0e:2d:8d:2b:5e:63:1a:57:65:31';

    Map<String, Object?> tlsOf(XrayLink link) =>
        _stream(link)['tlsSettings']! as Map<String, Object?>;

    test('the server and the password land where xray reads them', () {
      final parsed = _parsed(
        'hysteria2://s%40cret@vpn.example.org:8443/?sni=front.example.net'
        '#Tallinn',
      );
      final settings = _outbound(parsed)['settings']! as Map<String, Object?>;
      final stream = _stream(parsed);

      expect(_outbound(parsed)['protocol'], 'hysteria');
      expect(settings['version'], 2);
      expect(settings['address'], 'vpn.example.org');
      expect(settings['port'], 8443);
      expect(stream['network'], 'hysteria');
      expect(stream['hysteriaSettings'], <String, Object?>{
        'version': 2,
        'auth': 's@cret',
      });
      expect(stream['security'], 'tls');
      expect(tlsOf(parsed)['serverName'], 'front.example.net');
      expect(tlsOf(parsed)['alpn'], <String>['h3']);
      expect(stream.containsKey('finalmask'), isFalse);
      expect(parsed.hostName, 'vpn.example.org');
      expect(parsed.name, 'Tallinn');
    });

    test('the short scheme, the default port and a user:pass auth', () {
      final parsed = _parsed('hy2://user%3Apass@vpn.example.org');
      final settings = _outbound(parsed)['settings']! as Map<String, Object?>;

      expect(settings['port'], 443);
      expect(
        (_stream(parsed)['hysteriaSettings']! as Map<String, Object?>)['auth'],
        'user:pass',
      );
    });

    /// The core reverses the list and takes the hop only at its head, so with
    /// the hop first salamander sends nothing ("incorrect index: 1").
    test('a port list hops, and the first port is dialled', () {
      final parsed = _parsed(
        'hysteria2://secret@[2001:db8::1]:5000-6000,443/?obfs=salamander'
        '&obfs-password=cry',
      );
      final settings = _outbound(parsed)['settings']! as Map<String, Object?>;

      expect(settings['address'], '2001:db8::1');
      expect(settings['port'], 5000);
      expect(_stream(parsed)['finalmask'], <String, Object?>{
        'udp': <Object?>[
          <String, Object?>{
            'type': 'salamander',
            'settings': <String, Object?>{'password': 'cry'},
          },
          <String, Object?>{
            'type': 'udphop',
            'settings': <String, Object?>{
              'mode': 'intervalRemote',
              'remotePorts': '5000-6000,443',
            },
          },
        ],
      });
    });

    test(
      'hopping named by mport keeps its interval, five seconds at least',
      () {
        Object? hopOf(String query) =>
            (_stream(
                  _parsed('hysteria2://secret@vpn.example.org:443?$query'),
                )['finalmask']!
                as Map)['udp'];

        expect(hopOf('mport=5000-6000&mportHopInt=10'), [
          {
            'type': 'udphop',
            'settings': {
              'mode': 'intervalRemote',
              'remotePorts': '5000-6000',
              'interval': 10,
            },
          },
        ]);
        expect(hopOf('mport=5000-6000&mportHopInt=2'), [
          {
            'type': 'udphop',
            'settings': {
              'mode': 'intervalRemote',
              'remotePorts': '5000-6000',
              'interval': 5,
            },
          },
        ]);
      },
    );

    test('gecko is salamander with a packet size', () {
      Object? masksOf(String query) =>
          (_stream(
                _parsed('hysteria2://secret@vpn.example.org?$query'),
              )['finalmask']!
              as Map)['udp'];

      expect(masksOf('obfs=gecko&obfs-password=cry'), [
        {
          'type': 'salamander',
          'settings': {'password': 'cry', 'packetSize': '512-1200'},
        },
      ]);
      expect(
        masksOf(
          'obfs=gecko&obfs-password=cry&minPacketSize=600&maxPacketSize=900',
        ),
        [
          {
            'type': 'salamander',
            'settings': {'password': 'cry', 'packetSize': '600-900'},
          },
        ],
      );
    });

    test('the final mask wins over obfs, and its old hop becomes a mask', () {
      final mask = Uri.encodeComponent(
        jsonEncode({
          'udp': [
            {
              'type': 'salamander',
              'settings': {'password': 'cry'},
            },
          ],
          'quicParams': {
            'congestion': 'bbr',
            'udpHop': {'ports': '5000-6000', 'interval': 30},
          },
        }),
      );
      final stream = _stream(
        _parsed(
          'hysteria2://secret@vpn.example.org:443?obfs=salamander'
          '&obfs-password=other&fm=$mask',
        ),
      );

      expect(stream['finalmask'], {
        'quicParams': {'congestion': 'bbr'},
        'udp': [
          {
            'type': 'salamander',
            'settings': {'password': 'cry'},
          },
          {
            'type': 'udphop',
            'settings': {
              'mode': 'intervalRemote',
              'remotePorts': '5000-6000',
              'interval': 30,
            },
          },
        ],
      });
    });

    test('a pinned certificate stands in for an insecure one', () {
      final pinned = _parsed(
        'hysteria2://secret@vpn.example.org/?insecure=1&pinSHA256=$pin',
      );
      final insecure = _parsed(
        'hysteria2://secret@vpn.example.org/?insecure=1',
      );

      expect(tlsOf(pinned)['pinnedPeerCertSha256'], pin);
      expect(tlsOf(pinned).containsKey('allowInsecure'), isFalse);
      expect(tlsOf(insecure)['allowInsecure'], isTrue);
    });

    test('a link without a password or with a bad port is nothing', () {
      const broken = [
        'hysteria2://vpn.example.org:443',
        'hysteria2://secret@:443',
        'hysteria2://secret@vpn.example.org:0',
        'hysteria2://secret@vpn.example.org:70000',
        'hysteria2://secret@vpn.example.org:6000-5000',
        'hysteria2://secret@vpn.example.org:443-500-600',
        'hysteria2://secret@vpn.example.org:https',
        'hysteria2://secret@[2001:db8::1',
      ];

      for (final link in broken) {
        expect(parseXrayLink(link), isNull, reason: link);
      }
    });
  });

  group('every link', () {
    test('gets a loopback socks inbound to hand the tunnel', () {
      final parsed = _parsed('vless://uuid-1@host.example:443');
      final inbound =
          (parsed.document['inbounds']! as List).first as Map<String, Object?>;

      expect(inbound['listen'], '127.0.0.1');
      expect(inbound['protocol'], 'socks');
      expect((inbound['settings']! as Map<String, Object?>)['udp'], isTrue);
    });

    test('leaves out what a panel appends to the name', () {
      for (final link in [
        'vless://uuid-1@host.example:443',
        'trojan://secret@host.example:443',
        'hysteria2://secret@host.example:443',
        'ss://YWVzLTI1Ni1nY206cGFzcw@198.51.100.7:8388',
      ]) {
        expect(
          _parsed('$link#Germany?serverDescription=0JHRiw==').name,
          'Germany',
          reason: link,
        );
      }
    });

    test('tells when it wants the certificate unchecked', () {
      const vless = 'vless://uuid-1@host.example:443?security=tls';
      final blob = _base64(
        jsonEncode({
          'add': 'host.example',
          'port': 443,
          'id': 'uuid-1',
          'tls': 'tls',
          'allowInsecure': 1,
        }),
      );

      expect(_parsed(vless).wantsNoVerification, isFalse);
      expect(_parsed('$vless&allowInsecure=0').wantsNoVerification, isFalse);
      expect(
        _parsed('$vless&allowInsecure=1&pcs=pin').wantsNoVerification,
        isFalse,
      );
      expect(_parsed('$vless&allowInsecure=1').wantsNoVerification, isTrue);
      expect(_parsed('$vless&insecure=1').wantsNoVerification, isTrue);
      expect(_parsed('vmess://$blob').wantsNoVerification, isTrue);
      expect(
        _parsed('trojan://secret@host.example:443?allowInsecure=1')
            .wantsNoVerification,
        isTrue,
      );
    });

    test('that is malformed comes back as nothing at all', () {
      const broken = [
        'vless://host.example:443',
        'vless://uuid@host.example',
        'vless://',
        'vmess://not-base64-at-all!!',
        'vmess://${'eyJhIjoxfQ'}',
        'trojan://@host.example:443',
        'ss://####',
        'ss://YWVzLTI1Ni1nY206cGFzcw@198.51.100.7:8388#name%zz',
        'trojan://pa%E0ss@198.51.100.7:443',
        'https://example.org',
        'not a link',
        '',
      ];

      for (final link in broken) {
        expect(parseXrayLink(link), isNull, reason: link);
      }
    });
  });
}
