import 'dart:async';
import 'dart:convert';

import 'package:verqis_client/data/config/vpn_link.dart';
import 'package:verqis_client/data/premium/gateway_identity.dart';
import 'package:verqis_client/data/premium/gateway_transport.dart';

import '../config/config_fixtures.dart';

/// A throwaway key in place of the gateway's, which builds get and tests do not.
final GatewayIdentity testGatewayIdentity = GatewayIdentity(
  publicKeyPem: '''
-----BEGIN PUBLIC KEY-----
MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAmdv6ET9VVmwmaXI1X2w7
VSKP1JpkOtbnUpOpXJqKBvUZDUWfuMCAH3LcfnrqVsJgGF0d4iqU5yLvxgNvgzio
YRRPYwUC4X5OZinbgs/IPNINpUiOu9TRgQM2pfkgfKCtaGMEVD7W3VkZ+eCiN9DQ
fGM2HGp6Q5SFIrcVybtCfvC+2LCsJH0ABGgeGo03zSTZzVABiJ7WaR5NwQlS4GL0
e7yiWmn4JGm6p+8uHVrPeBDsftaNFDzUjo1iQtLxJ2m003yD+M7ULzUACUHZ0A16
/lYkle2lLzY+CyHUo4AheCyouYVJpgYyYlsJh6+2jmt5XBCFmnZuqDZIvfRuUsU2
SQIDAQAB
-----END PUBLIC KEY-----
''',
);

/// A subscription key as the Amnezia app shares it.
final String premiumKey = encodeVpnLink(
  utf8.encode(
    jsonEncode({
      'config_version': 2,
      'auth_data': {'api_key': 'subscription'},
      'api_config': {
        'service_type': 'amnezia-premium',
        'service_protocol': 'awg',
        'user_country_code': 'RU',
      },
    }),
  ),
);

const String installationId = '0b8f2c1e-4d3a-4f6b-9e2d-7a1c5b3e9f00';

const String premiumAccountJson = '''
{"display_name": "Premium", "active_device_count": 1, "max_device_count": 5,
 "subscription_end_date": "2027-04-19T08:31:00Z",
 "is_renewal_available": true,
 "support_info": {"telegram": "@amnezia_support", "email": "help@example.org",
  "website": "https://example.org", "website_name": "Example"},
 "available_countries": [
   {"server_country_code": "nl", "server_country_name": "Netherlands",
    "available_protocols": ["awg", "vless"]},
   {"server_country_code": "de-fra", "server_country_name": "Frankfurt",
    "server_country_code_l10n": "de", "available_protocols": ["awg"]}
 ],
 "issued_configs": [
   {"server_country_code": "fi", "server_country_name": "Finland",
    "source_type": "gateway_account", "os_version": "android",
    "installation_uuid": "6e1d4c2b-0000-4000-8000-000000000001",
    "last_downloaded": "2026-10-01T10:00:00Z"}
 ]}''';

/// `v1/config` for AmneziaWG: the client's key left for the app to put in.
Map<String, Object?> awgIssueAnswer({
  String host = '203.0.113.10',
  String expires = '2027-01-01T00:00:00Z',
}) {
  final client = {
    ...awgClientConfig(host: host),
    'client_priv_key': r'$WIREGUARD_CLIENT_PRIVATE_KEY',
  };
  final document = amneziaServerJson(host: host)
    ..['containers'] = [
      {
        'container': 'amnezia-awg',
        'awg': {
          'port': '55424',
          'transport_proto': 'udp',
          'last_config': jsonEncode(client),
        },
      },
    ]
    ..['api_config'] = {
      'public_key': {'expires_at': expires},
    };
  return {
    'http_status': 200,
    'config': encodeVpnLink(utf8.encode(jsonEncode(document))),
  };
}

/// `v1/config` for VLESS.
Map<String, Object?> vlessIssueAnswer() => {
  'http_status': 200,
  'config': encodeVpnLink(utf8.encode(jsonEncode(xrayIssuedServerJson()))),
};

/// `v1/native_config`: a plain `.conf` whose header names the subscription.
Map<String, Object?> routerFileAnswer() => {
  'http_status': 200,
  'config':
      '# VPN Key: $premiumKey\n'
      '[Interface]\n'
      r'PrivateKey = $WIREGUARD_CLIENT_PRIVATE_KEY'
      '\n'
      'Address = 100.102.0.2/32\n'
      '[Peer]\n'
      'PublicKey = $serverPublicKey\n'
      'Endpoint = 198.51.100.7:51820\n',
};

typedef GatewaySent = ({String path, Map<String, Object?> request, bool again});

/// The gateway with its envelope already opened: answers queued per path,
/// nothing answered with a 404. A request that may go [again] takes the next
/// answer queued when the first was not the gateway's word.
final class FakeGatewayTransport implements GatewayTransport {
  final Map<String, List<GatewayResponse>> answers = {};
  final List<GatewaySent> sent = [];
  final Map<String, List<Completer<void>>> _held = {};

  /// The next request to [path] waits until the returned completer completes.
  Completer<void> hold(String path) {
    final held = Completer<void>();
    (_held[path] ??= []).add(held);
    return held;
  }

  void answer(String path, GatewayResponse response) =>
      (answers[path] ??= []).add(response);

  void answerJson(String path, Map<String, Object?> body) => answer(
    path,
    GatewayAnswered(
      status: switch (body['http_status']) {
        final int status => status,
        _ => 200,
      },
      body: body,
    ),
  );

  void answerAccount([String json = premiumAccountJson]) =>
      answerJson('v1/account_info', switch (jsonDecode(json)) {
        final Map<String, Object?> body => body,
        _ => const <String, Object?>{},
      });

  List<String> pathsSent() => [for (final request in sent) request.path];

  @override
  Future<GatewayResponse> post(
    String path,
    Map<String, Object?> request, {
    bool again = false,
  }) async {
    sent.add((path: path, request: request, again: again));
    if (_held[path] case final held? when held.isNotEmpty) {
      await held.removeAt(0).future;
    }
    final queued = answers[path];
    if (queued == null || queued.isEmpty) {
      return const GatewayAnswered(status: 404, body: {});
    }
    final first = queued.removeAt(0);
    final gatewaysWord = first is GatewayAnswered && first.sealed;
    if (again && !gatewaysWord && queued.isNotEmpty) return queued.removeAt(0);
    return first;
  }
}
