import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/core/text/line_diff.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/tunnel/readable_tunnel_config.dart';
import 'package:verqis_client/data/tunnel/tunnel_config_codec.dart';
import 'package:flutter_test/flutter_test.dart';

import '../config/config_fixtures.dart';

const String _hidden = '<redacted>';

Map<String, Object?> _config(Result<Map<String, Object?>> result) =>
    switch (result) {
      Success(:final value) => value,
      Failure(:final failure) => fail('expected a config, got $failure'),
    };

void main() {
  /// The XRay access lives inside the string its document travels as.
  test('the XRay document is opened into its fields and its access hidden', () {
    final readable = readableTunnelConfig(
      _config(
        buildTunnelConfig(decodeServer(id: 'a', json: xrayIssuedServerJson())),
      ),
    );

    final data = readable['xray_config_data']! as Map<String, Object?>;
    final document = data['config']! as Map<String, Object?>;
    final outbound = (document['outbounds']! as List).first as Map;
    final settings = outbound['settings']! as Map;

    expect(settings['id'], _hidden);
    expect(settings['flow'], 'xtls-rprx-vision');
    expect(data['clientId'], _hidden);
    expect(settings['address'], '203.0.113.20');
    expect(readable['hostName'], '203.0.113.20');
  });

  test('the keys of the WireGuard family are hidden and the rest kept', () {
    final readable = readableTunnelConfig(
      _config(
        buildTunnelConfig(decodeServer(id: 'a', json: amneziaServerJson())),
      ),
    );

    final data = readable['awg_config_data']! as Map<String, Object?>;
    expect(data['client_priv_key'], _hidden);
    expect(data['psk_key'], _hidden);
    expect(data['client_ip'], '10.8.1.2');
    expect(data['Jc'], '4');
    expect(readable.toString(), isNot(contains(clientPrivateKey)));
  });

  test('a config carried as wg-quick text loses only its key lines', () {
    final readable = readableTunnelConfig({
      'awg_config_data': {'config': wireGuardConf},
    });

    final text =
        (readable['awg_config_data']! as Map<String, Object?>)['config']!
            as String;
    expect(text, contains('PrivateKey = $_hidden'));
    expect(text, contains('PresharedKey = $_hidden'));
    expect(text, contains('Endpoint = 203.0.113.10:51820'));
    expect(text, isNot(contains(clientPrivateKey)));
    expect(text, isNot(contains(presharedKey)));
  });

  /// A password has no shape, only the field name marks it.
  test(
    'a secret is hidden by the name of its field, whatever it looks like',
    () {
      final readable = readableTunnelConfig({
        'proxy': {'user': 'me', 'password': 'hunter2', 'port': 1080},
        'accounts': [
          {'user': 'me', 'pass': 'secret'},
        ],
        'quicSettings': {'security': 'aes-128-gcm', 'key': 'quic-key'},
      });

      expect(readable, {
        'proxy': {'user': 'me', 'password': _hidden, 'port': 1080},
        'accounts': [
          {'user': 'me', 'pass': _hidden},
        ],
        'quicSettings': {'security': 'aes-128-gcm', 'key': _hidden},
      });
    },
  );

  test('an XDRIVE storage keeps its shape and loses its credentials', () {
    final readable = readableTunnelConfig({
      'xdriveSettings': {
        'service': 'template',
        'secrets': ['client-id', 'client-secret', 'refresh-token'],
        'template': {
          'auth': {'type': 'bearer', 'tokenUrl': 'https://storage.test/t'},
          'concurrency': 4,
        },
        'remoteFolder': 'xdrive',
      },
    });

    expect(readable, {
      'xdriveSettings': {
        'service': 'template',
        'secrets': [_hidden, _hidden, _hidden],
        'template': {
          'auth': {'type': _hidden, 'tokenUrl': _hidden},
          'concurrency': _hidden,
        },
        'remoteFolder': 'xdrive',
      },
    });
  });

  test('an empty secret stays empty', () {
    expect(readableTunnelConfig({'password': ''}), {'password': ''});
  });

  test('text that only starts like a document stays text', () {
    expect(readableTunnelConfig({'description': '{ not json'}), {
      'description': '{ not json',
    });
  });

  group('readableTunnelConfigDrift', () {
    Map<String, Object?> awg({int? mtu}) => _config(
      buildTunnelConfig(
        decodeServer(id: 'a', json: amneziaServerJson()),
        mtu: mtu,
      ),
    );

    test('a setting changed is the one line that changed', () async {
      final drift = await readableTunnelConfigDrift(awg(), awg(mtu: 1280));

      final changes = drift.changes!;
      expect(
        [
          for (final line in changes.lines)
            if (line.kind == DiffLineKind.added ||
                line.kind == DiffLineKind.removed)
              line,
        ],
        [(kind: DiffLineKind.added, text: '    "mtu": "1280",')],
      );
      expect(changes.text, contains('+    "mtu": "1280",'));
      expect(drift.running.text, isNot(contains('"mtu"')));
      expect(drift.next.text, contains('"mtu": "1280"'));
    });

    test('a change in a hidden value is no change in the text', () async {
      final rotated = awg();
      (rotated['awg_config_data']! as Map<String, Object?>)['client_priv_key'] =
          serverPublicKey;

      final drift = await readableTunnelConfigDrift(awg(), rotated);

      expect(drift.changes?.lines, isEmpty);
      expect(drift.changes?.text, isNot(contains(serverPublicKey)));
    });
  });
}
