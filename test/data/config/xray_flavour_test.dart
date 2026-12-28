import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/config/xray_flavour.dart';

String _document(List<Map<String, Object?>> outbounds) =>
    jsonEncode({'outbounds': outbounds});

void main() {
  test('names the protocol, the transport and the security', () {
    expect(
      xrayFlavourOf(
        _document([
          {
            'protocol': 'vless',
            'streamSettings': {'network': 'grpc', 'security': 'tls'},
          },
        ]),
      ),
      'VLESS · gRPC · TLS',
    );
    expect(
      xrayFlavourOf(
        _document([
          {
            'protocol': 'vless',
            'streamSettings': {'network': 'raw', 'security': 'reality'},
          },
        ]),
      ),
      'VLESS · TCP · REALITY',
    );
  });

  test('the short name keeps the word that tells the entrance apart', () {
    String? short(String network, String? security) => xrayFlavourOf(
      _document([
        {
          'protocol': 'vless',
          'streamSettings': {'network': network, 'security': ?security},
        },
      ]),
      short: true,
    );

    expect(short('grpc', 'tls'), 'VLESS · gRPC');
    expect(short('tcp', 'reality'), 'VLESS · REALITY');
    expect(short('tcp', null), 'VLESS');
  });

  test('a stream that says nothing is TCP in the clear', () {
    expect(
      xrayFlavourOf(
        _document([
          {'protocol': 'shadowsocks'},
        ]),
      ),
      'Shadowsocks · TCP',
    );
  });

  test('only a way in over one TCP connection is checked for a freeze', () {
    bool carries(Map<String, Object?> outbound) =>
        xrayCarriesTcp(_document([outbound]));

    expect(carries({'protocol': 'shadowsocks'}), isTrue);
    expect(
      carries({
        'protocol': 'vless',
        'streamSettings': {'network': 'raw', 'security': 'reality'},
      }),
      isTrue,
    );
    expect(
      carries({
        'protocol': 'vless',
        'streamSettings': {'network': 'xhttp', 'security': 'tls'},
      }),
      isTrue,
    );
    expect(carries({'protocol': 'hysteria'}), isFalse);
    expect(
      carries({
        'protocol': 'vless',
        'streamSettings': {'network': 'kcp'},
      }),
      isFalse,
    );
    expect(
      carries({
        'protocol': 'vless',
        'streamSettings': {
          'network': 'xhttp',
          'security': 'tls',
          'tlsSettings': {
            'alpn': ['h3'],
          },
        },
      }),
      isFalse,
    );
    expect(xrayCarriesTcp('not json'), isFalse);
  });

  test('only one server over datagrams is named for its addresses', () {
    String? host(Map<String, Object?> outbound) =>
        xrayDatagramHost(_document([outbound]));

    expect(
      host({
        'protocol': 'hysteria',
        'settings': {'address': 'hy.example.org', 'port': 443},
      }),
      'hy.example.org',
    );
    expect(
      host({
        'protocol': 'hysteria',
        'settings': {'address': '203.0.113.5', 'port': 443},
      }),
      isNull,
      reason: 'a literal has nothing to choose between',
    );
    expect(
      host({
        'protocol': 'vless',
        'settings': {'address': 'tcp.example.org'},
        'streamSettings': {'network': 'grpc'},
      }),
      isNull,
      reason: 'a TCP transport tries the addresses by connecting',
    );
    expect(
      host({
        'protocol': 'vless',
        'settings': {'address': 'exit.example.org'},
        'streamSettings': {
          'network': 'kcp',
          'sockopt': {'dialerProxy': 'entry'},
        },
      }),
      isNull,
      reason: 'the exit of a chain is dialled from the entry',
    );
  });

  test('an address put in place keeps TLS asking for the name', () {
    final document = withXrayAddress(
      _document([
        {
          'protocol': 'hysteria',
          'settings': {'address': 'hy.example.org', 'port': 443},
          'streamSettings': {'network': 'hysteria', 'security': 'tls'},
        },
      ]),
      '198.51.100.8',
    );

    final outbound =
        (jsonDecode(document) as Map<String, Object?>)['outbounds']! as List;
    final first = outbound.first as Map<String, Object?>;
    expect((first['settings']! as Map)['address'], '198.51.100.8');
    expect(
      ((first['streamSettings']! as Map)['tlsSettings']! as Map)['serverName'],
      'hy.example.org',
    );
  });

  test('a new endpoint moves only the outbounds that dialled the old one', () {
    final document = withXrayEndpoint(
      _document([
        {
          'protocol': 'vless',
          'settings': {'address': 'VPN.example.org', 'port': 443},
          'streamSettings': {'network': 'tcp', 'security': 'tls'},
        },
        {
          'protocol': 'trojan',
          'settings': {'address': '203.0.113.50', 'port': 8443},
        },
      ]),
      from: 'vpn.example.org',
      host: '198.51.100.8',
      port: 2053,
    );

    final outbounds =
        (jsonDecode(document) as Map<String, Object?>)['outbounds']! as List;
    final moved = outbounds.first as Map<String, Object?>;
    final server = moved['settings']! as Map;
    expect(server['address'], '198.51.100.8');
    expect(server['port'], 2053);
    expect(
      ((moved['streamSettings']! as Map)['tlsSettings']! as Map)['serverName'],
      'VPN.example.org',
      reason: 'the certificate names the server, not the address',
    );
    final other = (outbounds[1] as Map)['settings']! as Map;
    expect(other['address'], '203.0.113.50');
    expect(other['port'], 8443);
  });

  test('a decoded document is moved as a copy, the same as its text', () {
    final document = {
      'outbounds': [
        {
          'protocol': 'vless',
          'settings': {'address': 'vpn.example.org', 'port': 443},
          'streamSettings': {
            'security': 'tls',
            'tlsSettings': {'fingerprint': 'chrome'},
          },
        },
        {
          'protocol': 'trojan',
          'settings': {'address': '203.0.113.50', 'port': 8443},
        },
      ],
    };
    final before = jsonEncode(document);

    final moved = withXrayDocumentEndpoint(
      document,
      from: 'vpn.example.org',
      host: '198.51.100.8',
      port: 2053,
    );

    expect(
      jsonEncode(moved),
      withXrayEndpoint(
        before,
        from: 'vpn.example.org',
        host: '198.51.100.8',
        port: 2053,
      ),
    );
    expect(jsonEncode(document), before);
  });

  test('the endpoint is the first server a leading outbound dials', () {
    expect(
      xrayEndpointOf(
        _document([
          {'protocol': 'freedom'},
          {
            'protocol': 'hysteria',
            'settings': {'address': 'hy.example.org', 'port': '8443'},
          },
        ]),
      ),
      (host: 'hy.example.org', port: 8443),
    );
    expect(
      xrayEndpointOf(
        _document([
          {'protocol': 'freedom'},
        ]),
      ),
      isNull,
    );
  });

  test('the tag is the protocol alone, the long ones shortened', () {
    String? tag(Map<String, Object?> outbound) =>
        xrayProtocolTagOf(_document([outbound]));

    expect(
      tag({
        'protocol': 'vless',
        'streamSettings': {'network': 'raw', 'security': 'reality'},
      }),
      'VLESS',
    );
    expect(tag({'protocol': 'shadowsocks'}), 'SS');
    expect(
      tag({
        'protocol': 'hysteria',
        'settings': {'version': 1},
      }),
      'Hysteria',
    );
    expect(tag({'protocol': 'freedom'}), isNull);
  });

  test('Hysteria is named alone, by its version', () {
    expect(
      xrayFlavourOf(
        _document([
          {
            'protocol': 'hysteria',
            'settings': {'version': 2},
          },
        ]),
      ),
      'Hysteria2',
    );
  });

  test('MASQUE is named alone, its transport being its own', () {
    expect(
      xrayFlavourOf(
        _document([
          {
            'protocol': 'masque',
            'streamSettings': {'network': 'masque', 'security': 'tls'},
          },
        ]),
        short: true,
      ),
      'MASQUE',
    );
  });

  test('XDRIVE is named as a transport and told apart for its pace', () {
    final document = _document([
      {'protocol': 'freedom', 'tag': 'direct'},
      {
        'protocol': 'vless',
        'streamSettings': {'network': 'xdrive', 'security': 'tls'},
      },
    ]);
    final plain = _document([
      {
        'protocol': 'vless',
        'streamSettings': {'network': 'xhttp', 'security': 'tls'},
      },
    ]);

    expect(xrayFlavourOf(document), 'VLESS · XDRIVE · TLS');
    expect(xrayGoesThroughStorage(document), isTrue);
    expect(xrayGoesThroughStorage(plain), isFalse);
    expect(xrayGoesThroughStorage('not json'), isFalse);
  });

  test('the first outbound that leads somewhere is the one named', () {
    expect(
      xrayFlavourOf(
        _document([
          {'protocol': 'freedom', 'tag': 'direct'},
          {
            'protocol': 'trojan',
            'streamSettings': {'network': 'ws', 'security': 'tls'},
          },
        ]),
      ),
      'Trojan · WS · TLS',
    );
  });

  test('a document with nothing to name is left to the engine name', () {
    expect(xrayFlavourOf('not json'), isNull);
    expect(
      xrayFlavourOf(
        _document([
          {'protocol': 'freedom'},
        ]),
      ),
      isNull,
    );
  });

  test('a balancer counts the servers past the first it picks among', () {
    final outbounds = [
      {'protocol': 'vless'},
      {'protocol': 'hysteria'},
      {'protocol': 'trojan'},
      {'protocol': 'freedom'},
    ];

    expect(
      xrayOtherCandidates(
        jsonEncode({
          'outbounds': outbounds,
          'routing': {
            'balancers': [
              {'tag': 'auto'},
            ],
          },
        }),
      ),
      2,
    );
    expect(xrayOtherCandidates(_document(outbounds)), 0);
    expect(xrayOtherCandidates('not json'), 0);
  });
}
