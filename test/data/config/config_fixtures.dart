import 'dart:convert';

/// Fake keys shaped like real ones: 44 characters of base64.
const String clientPrivateKey = 'aFbCd3EfGh4IjKlMnOpQrStUvWxYz012345678abcd=';
const String serverPublicKey = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';
const String presharedKey = 'QwErTy1UiOpAsDfGhJkLzXcVbNm0987654321QwErT=';

Map<String, Object?> awgClientConfig({String host = '203.0.113.10'}) => {
  'H1': '1',
  'H2': '2',
  'H3': '3',
  'H4': '4',
  'Jc': '4',
  'Jmin': '40',
  'Jmax': '70',
  'S1': '0',
  'S2': '0',
  'allowed_ips': ['0.0.0.0/0', '::/0'],
  'client_ip': '10.8.1.2',
  'client_priv_key': clientPrivateKey,
  'hostName': host,
  'mtu': '1376',
  'persistent_keep_alive': '25',
  'port': 55424,
  'psk_key': presharedKey,
  'server_pub_key': serverPublicKey,
};

/// A server object as the original client exports it for another device.
Map<String, Object?> amneziaServerJson({
  String name = 'Test server',
  String host = '203.0.113.10',
}) => {
  'format_version': 1,
  'containers': [
    {
      'container': 'amnezia-awg',
      'awg': {
        'isThirdPartyConfig': true,
        'port': '55424',
        'transport_proto': 'udp',
        'last_config': jsonEncode(awgClientConfig(host: host)),
      },
    },
  ],
  'defaultContainer': 'amnezia-awg',
  'description': name,
  'hostName': host,
  'dns1': '1.1.1.1',
  'dns2': '1.0.0.1',
};

/// The original's «full access» link: the client half is regenerated over SSH.
Map<String, Object?> amneziaAdminServerJson({String name = 'Admin server'}) {
  final json = amneziaServerJson(name: name);
  final container = (json['containers']! as List).first as Map<String, Object?>;
  (container['awg']! as Map<String, Object?>).remove('last_config');
  json['userName'] = 'root';
  json['password'] = 'secret';
  return json;
}

/// Keys this port does not model, which have to survive a round trip.
Map<String, Object?> xrayServerJson() => {
  'format_version': 1,
  'containers': [
    {
      'container': 'amnezia-xray',
      'xray': {
        'port': '443',
        'transport_proto': 'tcp',
        'xray_security': 'reality',
        'xray_flow': 'xtls-rprx-vision',
        'xhttp_sc_max_buffered_posts': '30',
        'xmux_enabled': true,
        'last_config': jsonEncode({
          'hostName': '203.0.113.20',
          'port': 443,
          'xray_sni': 'www.googletagmanager.com',
          'xpadding_bytes_max': '256',
        }),
      },
    },
  ],
  'defaultContainer': 'amnezia-xray',
  'description': 'XRay server',
  'hostName': '203.0.113.20',
};

/// AmneziaWG and XRay on one host, the pair the fallback chain exists for.
Map<String, Object?> twoContainerServerJson({
  String name = 'Two ways in',
  String host = '203.0.113.10',
  String defaultContainer = 'amnezia-awg',
}) => {
  'containers': [
    (amneziaServerJson(host: host)['containers']! as List).first,
    (xrayIssuedServerJson()['containers']! as List).first,
  ],
  'defaultContainer': defaultContainer,
  'description': name,
  'hostName': host,
};

const String wireGuardConf =
    '''
[Interface]
Address = 10.8.1.2/32
DNS = 1.1.1.1, 1.0.0.1
PrivateKey = $clientPrivateKey
MTU = 1420

[Peer]
PublicKey = $serverPublicKey
PresharedKey = $presharedKey
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = 203.0.113.10:51820
PersistentKeepalive = 25
''';

const String awgConf =
    '''
[Interface]
Address = 10.8.1.3/32
PrivateKey = $clientPrivateKey
Jc = 4
Jmin = 40
Jmax = 70
H1 = 1
H2 = 2
H3 = 3
H4 = 4

[Peer]
PublicKey = $serverPublicKey
AllowedIPs = 0.0.0.0/0
Endpoint = 203.0.113.11:55424
''';

/// An OpenVPN container in an Amnezia config, with two directives that run commands.
Map<String, Object?> openVpnServerJson() => {
  'containers': [
    {
      'container': 'amnezia-openvpn',
      'openvpn': {
        'port': '1194',
        'last_config': jsonEncode({
          'config':
              'client\n'
              'dev tun\n'
              'remote 203.0.113.30 1194\n'
              'up /tmp/pwn.sh\n'
              'script-security 2\n'
              'down /tmp/pwn.sh\n',
        }),
      },
    },
  ],
  'defaultContainer': 'amnezia-openvpn',
  'description': 'OpenVPN server',
  'hostName': '203.0.113.30',
};

/// A VLESS + Reality client document, cut to the two arrays that matter.
Map<String, Object?> xrayDocument({
  String host = '203.0.113.20',
  int socksPort = 10808,
}) => {
  'log': {'loglevel': 'error'},
  'inbounds': [
    {
      'listen': '127.0.0.1',
      'port': socksPort,
      'protocol': 'socks',
      'settings': {'udp': true},
    },
  ],
  'outbounds': [
    {
      'protocol': 'vless',
      'settings': {
        'address': host,
        'port': 443,
        'id': '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31',
        'encryption': 'none',
        'flow': 'xtls-rprx-vision',
      },
      'streamSettings': {
        'network': 'tcp',
        'security': 'reality',
        'realitySettings': {
          'fingerprint': 'chrome',
          'serverName': 'www.googletagmanager.com',
          'publicKey': 'kJfn4-MXR3ZR-emfp4VIkfk_fEteZ5k4yTbvcJTHLSg',
          'shortId': 'a1b2c3d4e5f60718',
          'spiderX': '',
        },
      },
    },
  ],
};

/// A Hysteria 2 outbound in place of the VLESS one: XRay over UDP.
Map<String, Object?> hysteriaDocument() => {
  ...xrayDocument(),
  'outbounds': [
    {
      'protocol': 'hysteria',
      'settings': {'address': '203.0.113.20', 'port': 443, 'version': 2},
    },
  ],
};

/// XRay as this client issues it: the document wrapped with port and id.
/// [besides] are the documents of its other entrances, by key.
Map<String, Object?> xrayIssuedServerJson({
  Map<String, Object?>? document,
  Map<String, String> besides = const {},
}) => {
  'containers': [
    {
      'container': 'amnezia-xray',
      'xray': {
        'port': '443',
        'xray_security': 'reality',
        'last_config': jsonEncode({
          'config': jsonEncode(document ?? xrayDocument()),
          'local_port': '10808',
          'clientId': '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31',
          ...besides,
        }),
      },
    },
  ],
  'defaultContainer': 'amnezia-xray',
  'description': 'XRay server',
  'hostName': '203.0.113.20',
};

/// XRay from a link or a pasted file: the client half is the document.
Map<String, Object?> xrayImportedServerJson() => {
  'containers': [
    {
      'container': 'amnezia-xray',
      'xray': {
        'isThirdPartyConfig': true,
        'last_config': jsonEncode(xrayDocument()),
      },
    },
  ],
  'defaultContainer': 'amnezia-xray',
  'description': 'Imported XRay',
  'hostName': '203.0.113.20',
};

/// An XRay server that routes by geo sets, which a build may not carry.
Map<String, Object?> xrayRoutedServerJson({
  String name = 'Routed XRay',
  List<String> sets = const ['geoip:ru', 'geosite:category-ads-all'],
}) {
  final document = xrayDocument()
    ..['routing'] = {
      'domainStrategy': 'IPIfNonMatch',
      'rules': [
        {
          'type': 'field',
          'ip': [
            for (final set in sets)
              if (set.startsWith('geoip:')) set,
          ],
          'domain': [
            for (final set in sets)
              if (set.startsWith('geosite:')) set,
          ],
          'outboundTag': 'direct',
        },
      ],
    };
  return {
    'containers': [
      {
        'container': 'amnezia-xray',
        'xray': {
          'isThirdPartyConfig': true,
          'last_config': jsonEncode(document),
        },
      },
    ],
    'defaultContainer': 'amnezia-xray',
    'description': name,
    'hostName': '203.0.113.20',
  };
}

/// A PEM block with real entropy, so it compresses the way a certificate does.
String pemBlock(String label, {required int lines, int seed = 1}) {
  const String alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  var state = seed;
  final buffer = StringBuffer('-----BEGIN $label-----\n');
  for (var line = 0; line < lines; line++) {
    for (var index = 0; index < 64; index++) {
      state = (state * 1103515245 + 12345) & 0x7fffffff;
      buffer.write(alphabet[(state >> 16) & 63]);
    }
    buffer.write('\n');
  }
  return (buffer..write('-----END $label-----')).toString();
}

/// Certificates inside, so the default size makes a three-code QR series.
Map<String, Object?> openVpnBundleServerJson({
  String name = 'OpenVPN bundle',
  int certificateLines = 12,
}) {
  final certificateAuthority = pemBlock(
    'CERTIFICATE',
    lines: certificateLines,
    seed: 1,
  );
  final certificate = pemBlock('CERTIFICATE', lines: certificateLines, seed: 2);
  final key = pemBlock('PRIVATE KEY', lines: certificateLines, seed: 3);

  return {
    'containers': [
      {
        'container': 'amnezia-openvpn',
        'openvpn': {
          'port': '1194',
          'last_config': jsonEncode({
            'config':
                'client\n'
                'dev tun\n'
                'remote 203.0.113.30 1194\n'
                '<ca>\n$certificateAuthority\n</ca>\n'
                '<cert>\n$certificate\n</cert>\n'
                '<key>\n$key\n</key>\n',
          }),
        },
      },
    ],
    'defaultContainer': 'amnezia-openvpn',
    'description': name,
    'hostName': '203.0.113.30',
  };
}
