import 'dart:convert';
import 'dart:typed_data';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/ikev2_import.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:flutter_test/flutter_test.dart';

/// Not a real certificate: only its framing is read here.
final Uint8List _der = Uint8List.fromList([0x30, 0x03, 0x02, 0x01, 0x01]);

Map<String, Object?> _profile(String type, {Map<String, Object?>? local}) => {
  'uuid': '4e1c7c3a-0d4b-4c43-9a1f-0f0e3b2c1a00',
  'name': 'Office',
  'type': type,
  'remote': {
    'addr': 'vpn.example.com',
    'id': '@vpn.example.com',
    'cert': base64Encode(_der),
  },
  'local': ?local,
};

Ikev2ClientConfig? _clientOf(Result<Map<String, Object?>> json) =>
    switch (json) {
      Success(:final value) =>
        (decodeServer(id: 'a', json: value).defaultContainer!.protocolConfig
                as Ikev2ProtocolConfig)
            .clientConfig,
      Failure(:final failure) => fail('expected a server, got $failure'),
    };

void main() {
  group('a server certificate', () {
    test('is taken as DER whether it came as DER or as PEM', () {
      final pem = utf8.encode(
        '-----BEGIN CERTIFICATE-----\n${base64Encode(_der)}\n'
        '-----END CERTIFICATE-----\n',
      );

      expect(certificateBase64(_der), base64Encode(_der));
      expect(certificateBase64(Uint8List.fromList(pem)), base64Encode(_der));
    });

    test('is refused when it is neither', () {
      expect(
        certificateBase64(Uint8List.fromList(utf8.encode('hello'))),
        isNull,
      );
      expect(certificateBase64(Uint8List(0)), isNull);
    });
  });

  group('a strongSwan profile', () {
    test('with a certificate becomes the original\'s certificate access', () {
      final client = _clientOf(
        strongSwanServerJson(
          _profile('ikev2-cert', local: {'p12': 'MIIB', 'id': 'phone'}),
        ),
      )!;

      expect(
        client.auth,
        isA<Ikev2CertificateAuth>().having((a) => a.bundle, 'bundle', 'MIIB'),
      );
      expect(client.hostName, 'vpn.example.com');
      expect(client.remoteId, '@vpn.example.com');
      expect(client.localId, 'phone');
      expect(client.serverCa, base64Encode(_der));
    });

    test('with a login keeps it, and the password when it carries one', () {
      final client = _clientOf(
        strongSwanServerJson(
          _profile(
            'ikev2-eap',
            local: {'eap_id': 'someone', 'shared_secret': 'secret'},
          ),
        ),
      )!;

      expect(
        client.auth,
        isA<Ikev2EapAuth>()
            .having((a) => a.userName, 'user', 'someone')
            .having((a) => a.password, 'password', 'secret'),
      );
    });

    test('without the password is kept for the screen to finish', () {
      final json = strongSwanServerJson(
        _profile('ikev2-eap', local: {'eap_id': 'someone'}),
      );

      expect(_clientOf(json), isNull);
    });

    test('of a kind Android does not raise is refused by its type', () {
      final refusal = switch (strongSwanServerJson(_profile('ikev2-eap-tls'))) {
        Failure(:final failure) => failure,
        Success() => null,
      };

      expect(
        refusal,
        const ConfigFailure(
          ConfigFailureReason.ikev2ProfileUnsupported,
          detail: 'ikev2-eap-tls',
        ),
      );
    });

    test('is told from other JSON by its type and its server', () {
      expect(isStrongSwanProfile(_profile('ikev2-cert')), isTrue);
      expect(isStrongSwanProfile({'type': 'ikev2-cert'}), isFalse);
      expect(
        isStrongSwanProfile({
          'type': 'wireguard',
          'remote': {'addr': 'vpn.example.com'},
        }),
        isFalse,
      );
    });
  });
}
