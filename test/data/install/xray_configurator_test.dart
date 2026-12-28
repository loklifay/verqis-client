import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/data/install/container_defaults.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/warp_route.dart';
import 'package:verqis_client/data/install/xray_configurator.dart';
import 'package:verqis_client/data/install/xray_post_quantum.dart';
import 'package:verqis_client/data/install/xray_server_apply.dart';
import 'package:verqis_client/data/install/xray_site_check.dart';
import 'package:verqis_client/data/ssh/script_vars.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/traffic/checked_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

const String _uuid = '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31';
const String _publicKey = 'HgFeDcBa987654321zyxwvutsrqponmlkjihgfedcba';
const String _privateKey = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv';
const String _shortId = 'a1b2c3d4e5f60718';
const String _otherId = '9f3e2d1c-0b4a-4c5d-8e6f-7a8b9c0d1e2f';

/// Just past `configure_container.sh`: four keys and no `server.json` yet.
FakeSshSession _freshContainer({String core = '26.12.22'}) => FakeSshSession()
  ..answer(
    'xray version',
    stdout: core.isEmpty ? '' : 'Xray $core (Xray, Penetrates Everything.)\n',
  )
  ..containerFiles[xrayContainerPaths.uuid] = '$_uuid\n'
  ..containerFiles[xrayContainerPaths.publicKey] = '$_publicKey\n'
  ..containerFiles[xrayContainerPaths.privateKey] = '$_privateKey\n'
  ..containerFiles[xrayContainerPaths.shortId] = '$_shortId\n';

Map<String, Object?> _uploadedServerConfig(FakeSshSession session) {
  final upload = session.containerUploads.singleWhere(
    (entry) => entry.path == xrayStagedConfigPath,
  );
  return jsonDecode(upload.text) as Map<String, Object?>;
}

Map<String, Object?> _clientDocument(ProtocolConfig config) =>
    jsonDecode((config as XrayProtocolConfig).clientConfig!.nativeConfig)
        as Map<String, Object?>;

Map<String, Object?> _first(Map<String, Object?> document, String key) =>
    (document[key]! as List).first as Map<String, Object?>;

Future<ProtocolConfig> _issue(
  FakeSshSession session, {
  Map<String, Object?>? overrides,
}) async {
  final defaults = await newContainerConfig(DockerContainer.xray);
  final settings = <String, Object?>{
    ...defaults.server,
    XraySettingKeys.site: 'www.samsung.com',
    ...?overrides,
  };

  return issueXrayClientConfig(
    session: session,
    container: DockerContainer.xray,
    hostName: 'vpn.example.org',
    serverConfig: containerConfigOf(DockerContainer.xray, settings),
  );
}

/// What `xray vlessenc` of the server release printed once: the client core
/// parses the public half, which a made-up seed is not.
const String _realVlessenc =
    'Authentication: ML-KEM-768, Post-Quantum\n'
    '"decryption": "mlkem768x25519plus.native.600s.9gCSxWWgYMWGywkaYoIkE3Y-DMbl-zwRYpYNg31PuQ1zShkanPbAP5iXPKRsEm6-PLCI4_sw333r3E_07iLbwA"\n'
    '"encryption": "mlkem768x25519plus.native.0rtt.pLHIrLpvFKHG_9mF9ytFwOdTdfyMoaxAeSkOS5GulPd4uSuQ4JW5tipm1cJkHtdpBPvDNySejkAS0vg-dDCDCklt1wORm1Cr7nE_mcBkRsBq0ffFsydB5he9rFUbsouu-wefDLwEpOt_e2MPxoSsclFk5pYF21cOOYGda4UUeaLHkyNC1ayAFJgblApETmWwARIks5yiaRdCDTcAoKfMuHgP5pW-k5VWEDyTeChNfUdMR1Rx__KKWtl4yNKFj6kjCVmpDNN5vTSsq-cYl5Qakcm9rqIFcBu5s-KTDtuSdmo7pugjqHaEpsNyzPaJ9juZBaYogsQ3XBgxLmiOdRRVe2gaPeKMXxcvhdk2lUuACZw6YricslSatqcuuGjOpVkFUaIWxjMiZNnNxfRSVhzAV5V-Xtusbjw6gOWsoES2GBhHLhp1yAo7Bkt_GcxPuMuZdRZgdYyh65ddXPK0kRgHIzWandMY5cRGaIV3pIwZ_Es8quRJwIALqpBwtTg77LuHvDZRdfaNOAkbMhx2gvPCf2wWLkoNBqEXlLo06MSjleZKB1tHMIlpyTrPLeuBBsgJtINGxahuPWEMpACCqCdJANwvToKtmImAm8mgiBA1FfpmIkTDZdBLhLJNMbS72eR7UCYClOA571yQU1i8TDWHtDK-O5F2Bay1NzmJZZgrh-yJZaFF3uIcSHNNMxQ4UYytNaaGP9VYdEtJUml3i7EMn8pRusvGFhcUKiFc2kNWCIgSVOZasYcTFSkw_cd7kXMLXkEqFZROXDB7TETPdGAsEyYHrLc30at349aBnPGBTFQU_tl8ZFcgSwET6etK9nlqPEKCzLmhi3VujUNIebAsuAt6EfeG7LM7BXQ73uaC7nInT_HI9mFi_nE5edQ-GNg4eJC6NMJettPHuSIhQIeIv9W20LinbdcYlMcQwVE4tlW3tRUDysWtW_oVprCawOIAW7qzmlW7aql0yAIBPwyQibB59DlT7qu2tmJ_LkVvwGeAbkod7MSOF7c6CSdVcecnZPa5drK-3houmLR2UtipmcdnYBFNiPJ_jbRtBBQq11JV1FPDfDBXo_WbZ7BQoWYK4sFitjywPNkv0DE8BygE1OEUnthMkFxHu0pKLgUAX7UJtuExSvU5aVRmNOgoIchfEHSoTjhbPVy5GISSvHKozqthUdU3wGStcPpcB9ePjkwACAeokwFOD2FzUKQn3REWISmyBhK1nfY9WTCvh5JTcedPazRgEfInsWAnmwMTiock76qtVBW_9LiYXrGCvyDNSltSDNgp_WgnPvaRIOZL-XuOtTx6wqum2Koap6C9R0UpiRGtLYJQV_SwbIN6fVwBJdlEpOCFfNx4eIYNaedfvUyYxEW_q1QU-sJCRGChzCPCoYUKzqFPugaLDsop-AEtDRHFxVqNN6ZxhGGwlOoan3Nf6rFjQsQnMyNBnloArqwGZvJ-oOVRQGOcXSS8j6lD5yDNrnCiRGCgZLRMUwNbVzBuVJRcgjSsGTuxSjc_rKVUT1mLJZWkkRtCoPZQn7l61pZ9EEIx5Da5OlxvDTigU-jBSHOszsEl1I2gtHzJoDM"\n';

/// An XDRIVE entrance Google has granted, with secrets of the right shape.
const Map<String, Object?> _xdrive = {
  XraySettingKeys.xdrive: true,
  XraySettingKeys.xdriveClientId: '1234-abc.apps.googleusercontent.com',
  XraySettingKeys.xdriveClientSecret: 'GOCSPX-secret',
  XraySettingKeys.xdriveRefreshToken: '1//refresh',
  XraySettingKeys.xdriveFolder: '1AbCdEfGhIjKlMnOp',
};

const Map<String, Object?> _xdriveS3 = {
  XraySettingKeys.xdrive: true,
  XraySettingKeys.xdriveStorage: XrayXdriveStorages.s3,
  XraySettingKeys.xdriveS3Endpoint: 'https://storage.yandexcloud.net',
  XraySettingKeys.xdriveS3Region: 'ru-central1',
  XraySettingKeys.xdriveS3Bucket: 'exchange',
  XraySettingKeys.xdriveS3PathStyle: true,
  XraySettingKeys.xdriveS3AccessKey: 'YCAJEa1b2C3d4E5f6G7h8I9j0K',
  XraySettingKeys.xdriveS3SecretKey: 'YCPq1W2e3R4t5Y6u7I8o9P0a1S2d3F4g5H6j7K8l',
  XraySettingKeys.xdriveFolder: 'x-a1b2c3d4',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('installing a fresh xray container', () {
    test('writes a server config the container can run', () async {
      final session = _freshContainer();

      await _issue(session);

      final document = _uploadedServerConfig(session);
      final inbound = _first(document, 'inbounds');
      final settings = inbound['settings']! as Map<String, Object?>;
      final reality =
          (inbound['streamSettings']!
                  as Map<String, Object?>)['realitySettings']!
              as Map<String, Object?>;

      expect(inbound['protocol'], 'vless');
      expect(inbound['port'], 443);
      expect(settings['decryption'], 'none');
      expect((settings['clients']! as List).single, {
        'id': _uuid,
        'flow': 'xtls-rprx-vision',
        'fwmark': 1000000000,
        'email': _uuid,
      });
      expect(reality['privateKey'], _privateKey);
      expect(reality['shortIds'], [_shortId]);
      expect(reality['serverNames'], ['www.samsung.com']);
      expect(reality['dest'], 'www.samsung.com:443');
      // A client field, the server's REALITY never reads it.
      expect(reality.containsKey('fingerprint'), isFalse);
      expect(_first(document, 'outbounds')['protocol'], 'freedom');
    });

    test('the client half answers the server half', () async {
      final session = _freshContainer();

      final issued = await _issue(session);
      final document = _clientDocument(issued);
      final outbound = _first(document, 'outbounds');
      final server = outbound['settings']! as Map<String, Object?>;
      final reality =
          (outbound['streamSettings']!
                  as Map<String, Object?>)['realitySettings']!
              as Map<String, Object?>;

      expect(server['address'], 'vpn.example.org');
      expect(server['port'], 443);
      expect(server['id'], _uuid);
      expect(server['flow'], 'xtls-rprx-vision');
      expect(reality['publicKey'], _publicKey);
      expect(reality['shortId'], _shortId);
      expect(document.toString().contains(_privateKey), isFalse);
    });

    test('the tunnel gets a loopback socks inbound', () async {
      final document = _clientDocument(await _issue(_freshContainer()));
      final inbound = _first(document, 'inbounds');

      expect(inbound['listen'], '127.0.0.1');
      expect(inbound['protocol'], 'socks');
      expect(inbound['port'], 10808);
    });

    test('the container is restarted so it reads the new config', () async {
      final session = _freshContainer();

      await _issue(session);

      expect(
        session.detachedScripts.single,
        contains('docker restart amnezia-xray'),
      );
    });

    test('the issued config is one the tunnel can raise', () async {
      final issued = await _issue(_freshContainer());

      expect(issued.isConnectable, isTrue);
      expect(issued.protocolName, 'xray');
      expect((issued as XrayProtocolConfig).clientConfig!.clientId, _uuid);
    });
  });

  group('a container that is already running', () {
    test('gets another client rather than a new server config', () async {
      final session = _freshContainer();
      await _issue(session);
      final firstUpload = _uploadedServerConfig(session);

      session.containerFiles[xrayContainerPaths.config] = jsonEncode(
        firstUpload,
      );
      session.containerUploads.clear();
      final second = await _issue(session);

      final clients =
          (_first(_uploadedServerConfig(session), 'inbounds')['settings']!
                  as Map<String, Object?>)['clients']!
              as List;
      final ids = clients
          .map((entry) => (entry! as Map<String, Object?>)['id'])
          .toList();

      expect(ids, hasLength(2));
      expect(ids.first, _uuid);
      expect(ids.last, isNot(_uuid));
      expect((second as XrayProtocolConfig).clientConfig!.clientId, ids.last);
    });

    test('every access leaves with a mark of its own', () async {
      // The access limits count and hold an XRay access by its mark alone.
      final session = _freshContainer();
      await _issue(session);
      final firstUpload = _uploadedServerConfig(session);
      final inbound = _first(firstUpload, 'inbounds');
      final settings = inbound['settings']! as Map<String, Object?>;
      (settings['clients']! as List).cast<Map<String, Object?>>().single.remove(
        'fwmark',
      );
      session.containerFiles[xrayContainerPaths.config] = jsonEncode(
        firstUpload,
      );
      session.containerUploads.clear();

      await _issue(session);

      final clients =
          (_first(_uploadedServerConfig(session), 'inbounds')['settings']!
                  as Map<String, Object?>)['clients']!
              as List;
      expect(
        [
          for (final entry in clients)
            (entry! as Map<String, Object?>)['fwmark'],
        ],
        [1000000000, 1000000001],
      );
    });

    test('a config without an inbound is a container we cannot use', () async {
      final session = _freshContainer();
      session.containerFiles[xrayContainerPaths.config] = jsonEncode({
        'inbounds': <Object?>[],
      });

      await expectLater(_issue(session), throwsA(isA<Object>()));
    });
  });

  group('settings reach both sides', () {
    test('mkcp turns reality off, on the server too', () async {
      final session = _freshContainer();

      final issued = await _issue(
        session,
        overrides: {XraySettingKeys.transport: 'mkcp'},
      );

      final serverStream =
          _first(_uploadedServerConfig(session), 'inbounds')['streamSettings']!
              as Map<String, Object?>;
      final clientStream =
          _first(_clientDocument(issued), 'outbounds')['streamSettings']!
              as Map<String, Object?>;

      expect(serverStream['network'], 'kcp');
      expect(serverStream['security'], 'none');
      expect(serverStream.containsKey('realitySettings'), isFalse);
      expect(clientStream['network'], 'kcp');
      expect(clientStream['security'], 'none');
      expect((clientStream['kcpSettings']! as Map<String, Object?>)['tti'], 50);
    });

    test('mkcp writes only the fields the core reads', () async {
      final session = _freshContainer();

      await _issue(
        session,
        overrides: {
          XraySettingKeys.transport: 'mkcp',
          XraySettingKeys.mkcpMtu: '9000',
          XraySettingKeys.mkcpTti: '5',
          XraySettingKeys.mkcpCwndMultiplier: '0',
          XraySettingKeys.mkcpMaxSendingWindow: '100',
        },
      );

      final kcp =
          (_first(_uploadedServerConfig(session), 'inbounds')['streamSettings']!
                  as Map<String, Object?>)['kcpSettings']!
              as Map<String, Object?>;

      expect(kcp, {
        'mtu': 1460,
        'tti': 10,
        'uplinkCapacity': 5,
        'downlinkCapacity': 20,
        'cwndMultiplier': 1,
      });
    });

    test('a flow is dropped where it cannot ride', () async {
      final session = _freshContainer();

      final issued = await _issue(
        session,
        overrides: {XraySettingKeys.transport: 'xhttp'},
      );

      final clients =
          (_first(_uploadedServerConfig(session), 'inbounds')['settings']!
                  as Map<String, Object?>)['clients']!
              as List;
      final user =
          _first(_clientDocument(issued), 'outbounds')['settings']!
              as Map<String, Object?>;

      expect(
        (clients.first! as Map<String, Object?>).containsKey('flow'),
        isFalse,
      );
      expect(user.containsKey('flow'), isFalse);
    });

    test('xhttp writes its ranges as strings the core accepts', () async {
      final session = _freshContainer();

      await _issue(session, overrides: {XraySettingKeys.transport: 'xhttp'});

      final xhttp =
          (_first(_uploadedServerConfig(session), 'inbounds')['streamSettings']!
                  as Map<String, Object?>)['xhttpSettings']!
              as Map<String, Object?>;

      expect(xhttp['mode'], 'stream-one');
      expect(xhttp['scMaxEachPostBytes'], '1000000-1000000');
      expect(xhttp['xPaddingObfsMode'], isTrue);
      expect(xhttp['xPaddingBytes'], '100-1000');
      expect(xhttp['xPaddingPlacement'], 'cookie');
      expect(xhttp['xPaddingMethod'], 'repeat-x');
      // `0` means «leave it to the core».
      expect(xhttp.containsKey('uplinkChunkSize'), isFalse);
    });

    test('what only a client reads stays out of the server', () async {
      final session = _freshContainer();

      final issued = await _issue(
        session,
        overrides: {XraySettingKeys.transport: 'xhttp'},
      );

      final server =
          (_first(_uploadedServerConfig(session), 'inbounds')['streamSettings']!
                  as Map<String, Object?>)['xhttpSettings']!
              as Map<String, Object?>;
      final client =
          (_first(_clientDocument(issued), 'outbounds')['streamSettings']!
                  as Map<String, Object?>)['xhttpSettings']!
              as Map<String, Object?>;

      expect(server.containsKey('uplinkHTTPMethod'), isFalse);
      expect(server.containsKey('scMinPostsIntervalMs'), isFalse);
      expect(server.containsKey('xmux'), isFalse);
      expect(client['uplinkHTTPMethod'], 'POST');
      expect(client['scMinPostsIntervalMs'], '100-800');
    });

    test('wide HTTP/2 windows stay on the server', () async {
      final session = _freshContainer();

      final issued = await _issue(
        session,
        overrides: {
          XraySettingKeys.transport: 'xhttp',
          XraySettingKeys.xhttpWideWindows: true,
        },
      );

      final server =
          (_first(_uploadedServerConfig(session), 'inbounds')['streamSettings']!
                  as Map<String, Object?>)['xhttpSettings']!
              as Map<String, Object?>;
      final client =
          (_first(_clientDocument(issued), 'outbounds')['streamSettings']!
                  as Map<String, Object?>)['xhttpSettings']!
              as Map<String, Object?>;

      expect(server['h2Params'], {
        'MaxReceiveBufferPerConnection': 10485760,
        'MaxReceiveBufferPerStream': 10485760,
      });
      expect(client.containsKey('h2Params'), isFalse);
    });

    test('xmux limited both ways keeps only maxConnections', () async {
      final session = _freshContainer();

      final issued = await _issue(
        session,
        overrides: {
          XraySettingKeys.transport: 'xhttp',
          XraySettingKeys.xmuxEnabled: true,
          XraySettingKeys.xmuxMaxConcurrencyMin: '8',
          XraySettingKeys.xmuxMaxConcurrencyMax: '16',
          XraySettingKeys.xmuxMaxConnectionsMin: '2',
          XraySettingKeys.xmuxMaxConnectionsMax: '4',
        },
      );

      final xmux =
          ((_first(_clientDocument(issued), 'outbounds')['streamSettings']!
                      as Map<String, Object?>)['xhttpSettings']!
                  as Map<String, Object?>)['xmux']!
              as Map<String, Object?>;
      expect(xmux['maxConnections'], '2-4');
      expect(xmux.containsKey('maxConcurrency'), isFalse);
    });

    test('padding never reaches the core as zero', () async {
      final session = _freshContainer();

      await _issue(
        session,
        overrides: {
          XraySettingKeys.transport: 'xhttp',
          XraySettingKeys.xPaddingBytesMin: '0',
          XraySettingKeys.xPaddingBytesMax: '0',
        },
      );

      final xhttp =
          (_first(_uploadedServerConfig(session), 'inbounds')['streamSettings']!
                  as Map<String, Object?>)['xhttpSettings']!
              as Map<String, Object?>;
      expect(xhttp['xPaddingBytes'], '1-1');
    });

    test('a post size or stream-up pause never starts at zero', () async {
      final session = _freshContainer();

      final issued = await _issue(
        session,
        overrides: {
          XraySettingKeys.transport: 'xhttp',
          XraySettingKeys.xhttpScMaxEachPostBytesMin: '0',
          XraySettingKeys.xhttpScMaxEachPostBytesMax: '500000',
          XraySettingKeys.xhttpScStreamUpServerSecsMin: '0',
          XraySettingKeys.xhttpScStreamUpServerSecsMax: '60',
        },
      );

      final server =
          (_first(_uploadedServerConfig(session), 'inbounds')['streamSettings']!
                  as Map<String, Object?>)['xhttpSettings']!
              as Map<String, Object?>;
      final client =
          (_first(_clientDocument(issued), 'outbounds')['streamSettings']!
                  as Map<String, Object?>)['xhttpSettings']!
              as Map<String, Object?>;
      for (final xhttp in [server, client]) {
        expect(xhttp['scMaxEachPostBytes'], '1-500000');
        expect(xhttp['scStreamUpServerSecs'], '1-60');
      }
    });

    test('a zero range is left to the core', () async {
      final session = _freshContainer();

      await _issue(
        session,
        overrides: {
          XraySettingKeys.transport: 'xhttp',
          XraySettingKeys.xhttpScMaxEachPostBytesMin: '0',
          XraySettingKeys.xhttpScMaxEachPostBytesMax: '0',
        },
      );

      final xhttp =
          (_first(_uploadedServerConfig(session), 'inbounds')['streamSettings']!
                  as Map<String, Object?>)['xhttpSettings']!
              as Map<String, Object?>;
      expect(xhttp['scMaxEachPostBytes'], '0-0');
    });

    test('each xhttp mode reaches the core as chosen', () async {
      for (final (chosen, sent) in const [
        ('Auto', 'auto'),
        ('Packet-up', 'packet-up'),
        ('Stream-up', 'stream-up'),
        ('Stream-one', 'stream-one'),
      ]) {
        final session = _freshContainer();

        final issued = await _issue(
          session,
          overrides: {
            XraySettingKeys.transport: 'xhttp',
            XraySettingKeys.xhttpMode: chosen,
          },
        );

        for (final stream in [
          _first(_uploadedServerConfig(session), 'inbounds')['streamSettings']!
              as Map<String, Object?>,
          _first(_clientDocument(issued), 'outbounds')['streamSettings']!
              as Map<String, Object?>,
        ]) {
          final xhttp = stream['xhttpSettings']! as Map<String, Object?>;
          expect(xhttp['mode'], sent, reason: chosen);
        }
      }
    });

    test('an uplink in a header is kept only under packet-up', () async {
      Future<Map<String, Object?>> xhttpFor(String mode) async {
        final session = _freshContainer();
        await _issue(
          session,
          overrides: {
            XraySettingKeys.transport: 'xhttp',
            XraySettingKeys.xhttpMode: mode,
            XraySettingKeys.xhttpUplinkDataPlacement: 'Query',
          },
        );
        return (_first(
                  _uploadedServerConfig(session),
                  'inbounds',
                )['streamSettings']!
                as Map<String, Object?>)['xhttpSettings']!
            as Map<String, Object?>;
      }

      expect((await xhttpFor('Packet-up'))['uplinkDataPlacement'], 'header');
      expect(
        (await xhttpFor('Stream-one')).containsKey('uplinkDataPlacement'),
        isFalse,
      );
    });

    test('tls serves a certificate the client pins', () async {
      final session = _freshContainer();

      final issued = await _issue(
        session,
        overrides: {
          XraySettingKeys.security: 'tls',
          XraySettingKeys.alpn: 'HTTP/2,HTTP/1.1',
          XraySettingKeys.sni: 'front.example.net',
        },
      );

      final server =
          (_first(_uploadedServerConfig(session), 'inbounds')['streamSettings']!
                  as Map<String, Object?>)['tlsSettings']!
              as Map<String, Object?>;
      final client =
          (_first(_clientDocument(issued), 'outbounds')['streamSettings']!
                  as Map<String, Object?>)['tlsSettings']!
              as Map<String, Object?>;

      for (final tls in [server, client]) {
        expect(tls['serverName'], 'front.example.net');
        expect(tls['alpn'], ['h2', 'http/1.1']);
      }
      expect(server['certificates'], [
        {
          'certificateFile': xrayContainerPaths.tlsCertificate,
          'keyFile': xrayContainerPaths.tlsKey,
        },
      ]);
      expect(server.containsKey('fingerprint'), isFalse);
      expect(client['fingerprint'], 'chrome');
      expect(client['pinnedPeerCertSha256'], session.xrayTlsPin);
      expect(
        session.scripts.where((script) => script.contains('xray_tls_pin=')),
        [contains('/CN=front.example.net')],
      );
    });

    test('a certificate that cannot be made stops before the server', () async {
      final session = _freshContainer()..xrayTlsPin = '';

      await expectLater(
        _issue(session, overrides: {XraySettingKeys.security: 'tls'}),
        throwsA(
          const ServerFailure(ServerFailureReason.xrayTlsCertificateFailed),
        ),
      );
      expect(session.containerUploads, isEmpty);
    });

    test('security none leaves the handshake out of both', () async {
      final session = _freshContainer();

      final issued = await _issue(
        session,
        overrides: {XraySettingKeys.security: 'none'},
      );

      final serverStream =
          _first(_uploadedServerConfig(session), 'inbounds')['streamSettings']!
              as Map<String, Object?>;
      final clientStream =
          _first(_clientDocument(issued), 'outbounds')['streamSettings']!
              as Map<String, Object?>;

      expect(serverStream['security'], 'none');
      expect(serverStream.containsKey('tlsSettings'), isFalse);
      expect(clientStream.containsKey('realitySettings'), isFalse);
    });

    test('the port travels from the settings to both documents', () async {
      final session = _freshContainer();

      final issued = await _issue(
        session,
        overrides: {ConfigKeys.port: '8443'},
      );

      expect(_first(_uploadedServerConfig(session), 'inbounds')['port'], 8443);
      expect(
        (_first(_clientDocument(issued), 'outbounds')['settings']!
            as Map<String, Object?>)['port'],
        8443,
      );
    });
  });

  group('writing the server config', () {
    Future<(FakeSshSession, String)> running() async {
      final session = _freshContainer();
      await _issue(session);
      return (session, session.containerFiles[xrayContainerPaths.config]!);
    }

    test('a config the core refuses never replaces the running one', () async {
      final (session, before) = await running();
      session
        ..xrayAcceptsConfig = false
        ..detachedScripts.clear();

      await expectLater(
        _issue(session),
        throwsA(const ServerFailure(ServerFailureReason.xrayConfigRejected)),
      );
      expect(session.containerFiles[xrayContainerPaths.config], before);
      expect(session.detachedScripts, isEmpty);
    });

    test('a core that does not come up gets the old config back', () async {
      final (session, before) = await running();
      session.xrayServes = [false, true];

      await expectLater(
        _issue(session),
        throwsA(const ServerFailure(ServerFailureReason.xrayConfigRolledBack)),
      );
      expect(session.containerFiles[xrayContainerPaths.config], before);
    });

    test('nothing serving either way is said so', () async {
      final (session, _) = await running();
      session.xrayServes = [false];

      await expectLater(
        _issue(session),
        throwsA(const ServerFailure(ServerFailureReason.xrayNotServing)),
      );
    });

    test('a served config leaves no copy of the old one', () async {
      final (session, _) = await running();

      await _issue(session);

      expect(
        session.containerFiles.containsKey(xrayPreviousConfigPath),
        isFalse,
      );
      expect(session.containerFiles.containsKey(xrayStagedConfigPath), isFalse);
    });
  });

  group('the flow', () {
    List<Map<String, Object?>> serverClients(FakeSshSession session) =>
        ((_first(_uploadedServerConfig(session), 'inbounds')['settings']!
                    as Map<String, Object?>)['clients']!
                as List)
            .cast<Map<String, Object?>>();

    String? clientFlow(ProtocolConfig issued) =>
        (_first(_clientDocument(issued), 'outbounds')['settings']!
                as Map<String, Object?>)['flow']
            as String?;

    /// A server issued under plain Vision, with this device and one more access.
    FakeSshSession twoAccesses({String otherFlow = XrayDefaults.flow}) =>
        _freshContainer()
          ..containerFiles[xrayContainerPaths.config] = jsonEncode({
            'inbounds': [
              {
                'protocol': 'vless',
                'settings': {
                  'clients': [
                    {'id': _uuid, 'flow': XrayDefaults.flow},
                    {'id': _otherId, 'flow': otherFlow},
                  ],
                  'decryption': 'none',
                },
              },
            ],
          });

    Future<ProtocolConfig> apply(
      FakeSshSession session,
      Map<String, Object?> overrides,
    ) async {
      final defaults = await newContainerConfig(DockerContainer.xray);
      return issueXrayClientConfig(
        session: session,
        container: DockerContainer.xray,
        hostName: 'vpn.example.org',
        serverConfig: containerConfigOf(DockerContainer.xray, {
          ...defaults.server,
          ...overrides,
        }),
        rewriteServerConfig: true,
      );
    }

    test('UDP/443 rides only on the client; the server gets Vision', () async {
      final session = _freshContainer();

      final issued = await _issue(
        session,
        overrides: {XraySettingKeys.flow: XrayDefaults.flowUdp443},
      );

      expect(serverClients(session).single['flow'], XrayDefaults.flow);
      expect(clientFlow(issued), XrayDefaults.flowUdp443);
    });

    test(
      'a new flow moves this device and leaves the other accesses',
      () async {
        final session = twoAccesses();

        final issued = await apply(session, {XraySettingKeys.flow: ''});

        final clients = serverClients(session);
        expect(clients.first.containsKey('flow'), isFalse);
        expect(clients.last['flow'], XrayDefaults.flow);
        expect(clientFlow(issued), isNull);
      },
    );

    test(
      'UDP/443 left on the server by an earlier write is repaired',
      () async {
        final session = twoAccesses(otherFlow: XrayDefaults.flowUdp443);

        await apply(session, {XraySettingKeys.flow: XrayDefaults.flowUdp443});

        expect(serverClients(session).map((client) => client['flow']), [
          XrayDefaults.flow,
          XrayDefaults.flow,
        ]);
      },
    );

    test('a re-shared access keeps the flow its server entry has', () async {
      final session = twoAccesses(otherFlow: '');
      final defaults = await newContainerConfig(DockerContainer.xray);

      Future<String?> reshared(String id) async => clientFlow(
        await xrayClientConfigFor(
          session: session,
          container: DockerContainer.xray,
          hostName: 'vpn.example.org',
          serverConfig: containerConfigOf(DockerContainer.xray, {
            ...defaults.server,
            XraySettingKeys.flow: XrayDefaults.flowUdp443,
          }),
          clientId: id,
        ),
      );

      expect(await reshared(_otherId), isNull);
      expect(await reshared(_uuid), XrayDefaults.flowUdp443);
    });
  });

  group('post-quantum options', () {
    Map<String, Object?> serverReality(FakeSshSession session) =>
        (_first(_uploadedServerConfig(session), 'inbounds')['streamSettings']!
                as Map<String, Object?>)['realitySettings']!
            as Map<String, Object?>;

    Map<String, Object?> clientReality(ProtocolConfig issued) =>
        (_first(_clientDocument(issued), 'outbounds')['streamSettings']!
                as Map<String, Object?>)['realitySettings']!
            as Map<String, Object?>;

    Map<String, Object?> clientUser(ProtocolConfig issued) =>
        _first(_clientDocument(issued), 'outbounds')['settings']!
            as Map<String, Object?>;

    test('off by default, so neither side carries them', () async {
      final session = _freshContainer();

      final issued = await _issue(session);

      expect(serverReality(session).containsKey('mldsa65Seed'), isFalse);
      expect(clientReality(issued).containsKey('mldsa65Verify'), isFalse);
      expect(clientUser(issued)['encryption'], 'none');
      expect(
        session.commands.where((command) => command.contains('xray ')),
        isEmpty,
      );
    });

    test('ML-DSA-65 is made once and split between the sides', () async {
      final session = _freshContainer()
        ..answer('xray mldsa65', stdout: 'Seed: $_seed\nVerify: $_verify\n');

      final issued = await _issue(
        session,
        overrides: {XraySettingKeys.mldsa65: true},
      );

      expect(serverReality(session)['mldsa65Seed'], _seed);
      expect(clientReality(issued)['mldsa65Verify'], _verify);
      expect(
        session.containerFiles[xrayContainerPaths.mldsa65Seed]?.trim(),
        _seed,
      );
      expect(
        session.containerFiles[xrayContainerPaths.mldsa65Verify]?.trim(),
        _verify,
      );
    });

    test('keys already in the container are reused', () async {
      final session = _freshContainer()
        ..containerFiles[xrayContainerPaths.mldsa65Seed] = '$_seed\n'
        ..containerFiles[xrayContainerPaths.mldsa65Verify] = '$_verify\n';

      final issued = await _issue(
        session,
        overrides: {XraySettingKeys.mldsa65: true},
      );

      expect(clientReality(issued)['mldsa65Verify'], _verify);
      expect(
        session.commands.where((command) => command.contains('xray mldsa65')),
        isEmpty,
      );
    });

    test('ML-DSA-65 has no place without reality', () async {
      final session = _freshContainer();

      await _issue(
        session,
        overrides: {
          XraySettingKeys.mldsa65: true,
          XraySettingKeys.security: 'tls',
        },
      );

      expect(
        session.commands.where((command) => command.contains('xray mldsa65')),
        isEmpty,
      );
    });

    test('VLESS Encryption takes the ML-KEM-768 pair', () async {
      final session = _freshContainer()
        ..answer('xray vlessenc', stdout: _vlessenc);

      final issued = await _issue(
        session,
        overrides: {XraySettingKeys.vlessEncryption: true},
      );

      final inbound = _first(_uploadedServerConfig(session), 'inbounds');
      expect(
        (inbound['settings']! as Map<String, Object?>)['decryption'],
        _pqDecryption,
      );
      expect(clientUser(issued)['encryption'], _pqEncryption);
      expect(clientUser(issued)['flow'], 'xtls-rprx-vision');
    });

    test(
      'a core that cannot make the keys fails before anything is written',
      () async {
        final session = _freshContainer()
          ..answer('xray mldsa65', stdout: 'xray: unknown command "mldsa65"\n');

        await expectLater(
          _issue(session, overrides: {XraySettingKeys.mldsa65: true}),
          throwsA(const ServerFailure(ServerFailureReason.xrayCoreTooOld)),
        );
        expect(
          session.containerUploads.where(
            (upload) => upload.path == xrayContainerPaths.config,
          ),
          isEmpty,
        );
      },
    );

    group('an uplink sent as OPTIONS', () {
      const options = <String, Object?>{
        XraySettingKeys.transport: 'xhttp',
        XraySettingKeys.xhttpUplinkMethod: 'OPTIONS',
      };

      test('is refused on a core that would drop it', () async {
        final session = _freshContainer(core: '26.10.21');

        await expectLater(
          _issue(session, overrides: options),
          throwsA(
            const ServerFailure(
              ServerFailureReason.xrayCoreTooOldForUplinkMethod,
            ),
          ),
        );
        expect(
          session.containerUploads.where(
            (upload) => upload.path == xrayContainerPaths.config,
          ),
          isEmpty,
        );
      });

      test('is refused when the core does not say its version', () async {
        await expectLater(
          _issue(_freshContainer(core: ''), overrides: options),
          throwsA(
            const ServerFailure(
              ServerFailureReason.xrayCoreTooOldForUplinkMethod,
            ),
          ),
        );
      });

      test('goes to the client on a core that serves it', () async {
        final session = _freshContainer(core: '26.10.31');

        final issued = await _issue(session, overrides: options);

        final client =
            (_first(_clientDocument(issued), 'outbounds')['streamSettings']!
                    as Map<String, Object?>)['xhttpSettings']!
                as Map<String, Object?>;
        expect(client['uplinkHTTPMethod'], 'OPTIONS');
      });
    });

    test(
      'a site too short for the signature stops ML-DSA-65 before the server',
      () async {
        final session = _freshContainer()
          ..answer('xray mldsa65', stdout: 'Seed: $_seed\nVerify: $_verify\n')
          ..answer('reality_probe', stdout: 'reality_probe=short\n');

        await expectLater(
          _issue(session, overrides: {XraySettingKeys.mldsa65: true}),
          throwsA(
            const ServerFailure(ServerFailureReason.xrayMldsa65SiteTooShort),
          ),
        );
        expect(
          session.containerUploads.where(
            (upload) => upload.path == xrayStagedConfigPath,
          ),
          isEmpty,
        );
      },
    );

    test('a site that fits, or one that is silent, passes', () async {
      final fits = _freshContainer()
        ..answer('xray mldsa65', stdout: 'Seed: $_seed\nVerify: $_verify\n')
        ..answer('reality_probe', stdout: 'reality_probe=carries\n');
      final silent = _freshContainer()
        ..answer('xray mldsa65', stdout: 'Seed: $_seed\nVerify: $_verify\n')
        ..answer('reality_probe', stdout: 'reality_probe=unknown\n');

      for (final session in [fits, silent]) {
        await _issue(session, overrides: {XraySettingKeys.mldsa65: true});
        expect(serverReality(session)['mldsa65Seed'], _seed);
      }
    });

    test(
      'a site REALITY cannot use stops the write without a signature too',
      () async {
        final session = _freshContainer()
          ..answer('reality_probe', stdout: 'reality_probe=refused\n');

        await expectLater(
          _issue(session),
          throwsA(
            const ServerFailure(ServerFailureReason.xrayRealitySiteRefused),
          ),
        );
        expect(
          session.containerUploads.where(
            (upload) => upload.path == xrayStagedConfigPath,
          ),
          isEmpty,
        );
      },
    );

    test('a new server keeps the site that answered it', () async {
      final session = _freshContainer()
        ..answer('reality_site', stdout: 'reality_site=www.mozilla.org\n');

      final issued = await _issue(session);

      expect(issued.server[XraySettingKeys.site], 'www.mozilla.org');
      expect(serverReality(session)['dest'], 'www.mozilla.org:443');
    });

    test(
      "a new container starts on a borrowed site, whatever is asked",
      () async {
        final session = _freshContainer();

        final issued = await _issue(
          session,
          overrides: {
            XraySettingKeys.ownSite: true,
            XraySettingKeys.ownSiteDomain: 'site.example.org',
          },
        );

        expect(serverReality(session)['dest'], isNot(xrayOwnSiteTarget));
        expect(xrayOwnSiteOf(issued.server), isNull);
        expect(
          issued.server[XraySettingKeys.ownSiteDomain],
          'site.example.org',
        );
      },
    );

    test('another access on the same server is not probed again', () async {
      final session = _freshContainer()
        ..answer('xray mldsa65', stdout: 'Seed: $_seed\nVerify: $_verify\n');
      await _issue(session, overrides: {XraySettingKeys.mldsa65: true});
      final probes = session.scripts.where(
        (script) => script == realityProbeScript,
      );
      expect(probes, hasLength(1));

      await _issue(session, overrides: {XraySettingKeys.mldsa65: true});

      expect(probes, hasLength(1));
    });
  });

  group('keys somebody else put on the server', () {
    /// A running container whose `server.json` carries keys with no files
    /// beside it, as another client would leave it.
    FakeSshSession serverWith({
      Map<String, Object?> reality = const {},
      String decryption = 'none',
    }) =>
        _freshContainer()
          ..containerFiles[xrayContainerPaths.config] = jsonEncode({
            'inbounds': [
              {
                'port': 443,
                'protocol': 'vless',
                'settings': {
                  'clients': [
                    {'id': _uuid, 'flow': 'xtls-rprx-vision'},
                  ],
                  'decryption': decryption,
                },
                'streamSettings': {
                  'network': 'tcp',
                  'security': 'reality',
                  'realitySettings': {
                    'dest': 'www.googletagmanager.com:443',
                    'privateKey': _privateKey,
                    'serverNames': ['www.googletagmanager.com'],
                    'shortIds': [_shortId],
                    ...reality,
                  },
                },
              },
            ],
          });

    Future<ProtocolConfig> reissue(
      FakeSshSession session,
      Map<String, Object?> overrides,
    ) async {
      final defaults = await newContainerConfig(DockerContainer.xray);
      return issueXrayClientConfig(
        session: session,
        container: DockerContainer.xray,
        hostName: 'vpn.example.org',
        serverConfig: containerConfigOf(DockerContainer.xray, {
          ...defaults.server,
          ...overrides,
        }),
        rewriteServerConfig: true,
      );
    }

    test('an ML-DSA-65 seed is kept and its key derived from it', () async {
      final session = serverWith(reality: {'mldsa65Seed': _seed})
        ..answer(
          'xray mldsa65 -i $_seed',
          stdout: 'Seed: $_seed\nVerify: $_verify\n',
        );

      await reissue(session, {XraySettingKeys.mldsa65: true});

      final reality =
          (_first(_uploadedServerConfig(session), 'inbounds')['streamSettings']!
                  as Map<String, Object?>)['realitySettings']!
              as Map<String, Object?>;
      expect(reality['mldsa65Seed'], _seed);
      expect(
        session.commands.where((command) => command.endsWith('xray mldsa65')),
        isEmpty,
      );
      expect(
        session.containerFiles[xrayContainerPaths.mldsa65Verify]?.trim(),
        _verify,
      );
    });

    test('an ML-KEM-768 decryption is kept and answered', () async {
      final decryption = 'mlkem768x25519plus.native.600s.$_mlkemSeed';
      final session = serverWith(decryption: decryption)
        ..answer(
          'xray mlkem768 -i $_mlkemSeed',
          stdout: 'Seed: $_mlkemSeed\nClient: client-key\nHash32: hash\n',
        );

      final issued = await reissue(session, {
        XraySettingKeys.vlessEncryption: true,
      });

      final inbound = _first(_uploadedServerConfig(session), 'inbounds');
      expect(
        (inbound['settings']! as Map<String, Object?>)['decryption'],
        decryption,
      );
      expect(
        (_first(_clientDocument(issued), 'outbounds')['settings']!
            as Map<String, Object?>)['encryption'],
        'mlkem768x25519plus.native.0rtt.client-key',
      );
      expect(
        session.commands.where((command) => command.contains('vlessenc')),
        isEmpty,
      );
    });

    test('an X25519 decryption is kept as well', () async {
      final decryption = 'mlkem768x25519plus.xorpub.0s.$_x25519Private';
      final session = serverWith(decryption: decryption)
        ..answer(
          'xray x25519 -i $_x25519Private',
          stdout:
              'PrivateKey: $_x25519Private\n'
              'Password (PublicKey): public-key\nHash32: hash\n',
        );

      await reissue(session, {XraySettingKeys.vlessEncryption: true});

      expect(
        session.containerFiles[xrayContainerPaths.vlessEncryption]?.trim(),
        'mlkem768x25519plus.xorpub.1rtt.public-key',
      );
    });
  });

  group('the server key of a decryption', () {
    test('is told apart by its length', () {
      expect(
        xrayVlessServerKeyOf('mlkem768x25519plus.native.600s.$_mlkemSeed')
            ?.kind,
        XrayVlessAuthentication.mlkem768,
      );
      expect(
        xrayVlessServerKeyOf('mlkem768x25519plus.random.600s.$_x25519Private')
            ?.kind,
        XrayVlessAuthentication.x25519,
      );
    });

    test('skips padding the way the core does', () {
      expect(
        xrayVlessServerKeyOf(
          'mlkem768x25519plus.native.600s.100-111-1111.75-0-111.$_mlkemSeed',
        )?.value,
        _mlkemSeed,
      );
    });

    test('is none for a chain of keys or a foreign scheme', () {
      expect(
        xrayVlessServerKeyOf(
          'mlkem768x25519plus.native.600s.$_x25519Private.$_mlkemSeed',
        ),
        isNull,
      );
      expect(xrayVlessServerKeyOf('none'), isNull);
    });

    test('the client resumes only where the server keeps tickets', () {
      expect(
        xrayVlessEncryptionFor('mlkem768x25519plus.native.600s.k', 'c'),
        'mlkem768x25519plus.native.0rtt.c',
      );
      expect(
        xrayVlessEncryptionFor('mlkem768x25519plus.random.0s.k', 'c'),
        'mlkem768x25519plus.random.1rtt.c',
      );
      expect(
        xrayVlessEncryptionFor('mlkem768x25519plus.native.300-600s.k', 'c'),
        'mlkem768x25519plus.native.0rtt.c',
      );
    });
  });

  group('a MASQUE entrance', () {
    test(
      'listens second, on the UDP half of the port, for every access',
      () async {
        final session = _freshContainer();

        final issued = await _issue(
          session,
          overrides: {XraySettingKeys.masque: true},
        );

        final inbounds = _uploadedServerConfig(session)['inbounds']! as List;
        expect((inbounds.first as Map)['protocol'], 'vless');
        final masque = inbounds[1] as Map<String, Object?>;
        expect(masque['protocol'], 'masque');
        expect(masque['port'], 443);
        expect((masque['settings']! as Map)['users'], [
          {'email': _uuid, 'pass': _uuid},
        ]);
        final client = (issued as XrayProtocolConfig).clientConfig?.documentOf(
          XrayEntrance.masque,
        );
        expect(client, isNotNull);
        final outbound = _first(
          jsonDecode(client ?? '{}') as Map<String, Object?>,
          'outbounds',
        );
        final stream = outbound['streamSettings']! as Map<String, Object?>;
        expect(outbound['protocol'], 'masque');
        expect(stream['masqueSettings'], {'user': _uuid, 'pass': _uuid});
        expect(
          (stream['tlsSettings']! as Map)['pinnedPeerCertSha256'],
          session.xrayTlsPin,
        );
      },
    );

    test(
      'beside a main entrance over UDP takes a port of its own, published',
      () async {
        final session = _freshContainer();
        const settings = {
          XraySettingKeys.masque: true,
          XraySettingKeys.transport: 'mkcp',
        };

        await _issue(session, overrides: settings);

        final inbounds = _uploadedServerConfig(session)['inbounds']! as List;
        expect((inbounds[1] as Map)['port'], 8443);
        expect(
          xrayVars(settings)[r'$XRAY_UDP_PUBLISH'],
          '-p 443:443/udp -p 8443:8443/udp ',
        );
        expect(
          xrayMasqueOn({...settings, XraySettingKeys.masquePort: '443'}),
          isFalse,
          reason: 'the main port is not a port of its own',
        );
      },
    );

    test('loses the user of an access revoked', () {
      final document = jsonEncode({
        'inbounds': [
          {
            'protocol': 'vless',
            'settings': {
              'clients': [
                {'id': _uuid},
              ],
            },
          },
          {
            'protocol': 'masque',
            'settings': {
              'users': [
                {'email': _uuid, 'pass': _uuid},
                {'email': _otherId, 'pass': _otherId},
              ],
            },
          },
        ],
      });

      final mirrored = jsonDecode(withMasqueUsers(document)) as Map;
      final masque = (mirrored['inbounds'] as List)[1] as Map;
      expect((masque['settings'] as Map)['users'], [
        {'email': _uuid, 'pass': _uuid},
      ]);
    });

    test('keeps its clients off private addresses, AmneziaDNS aside', () {
      final document = jsonEncode({
        'inbounds': [
          {'protocol': 'vless'},
          {'protocol': 'masque'},
        ],
        'outbounds': [
          {'protocol': 'freedom'},
        ],
      });

      final refused = jsonDecode(
        withMasquePrivateRefused(withAmneziaDnsAllowed(document)),
      ) as Map;
      final rules =
          ((refused['outbounds'] as List).first as Map)['settings'] as Map;
      final actions = [
        for (final rule in rules['finalRules'] as List) (rule as Map)['action'],
      ];
      expect(actions, ['allow', 'block']);
      expect(
        withMasquePrivateRefused(jsonEncode({'outbounds': <Object?>[]})),
        jsonEncode({'outbounds': <Object?>[]}),
        reason: 'nothing changes without a MASQUE inbound',
      );
    });

    for (final name in [
      'reality_masque',
      'tls_masque',
      'reality_xdrive',
      'reality_xdrive_s3',
    ]) {
      test('$name gives the client document the client core loads', () async {
        final session = _freshContainer()
          ..answer('xray vlessenc', stdout: _realVlessenc);
        final xdrive = name.startsWith('reality_xdrive');

        final issued = await _issue(
          session,
          overrides: xdrive
              ? (name == 'reality_xdrive' ? _xdrive : _xdriveS3)
              : {
                  XraySettingKeys.masque: true,
                  if (name == 'tls_masque') XraySettingKeys.security: 'tls',
                },
        );

        final document = jsonDecode(
          (issued as XrayProtocolConfig).clientConfig?.documentOf(
                xdrive ? XrayEntrance.xdrive : XrayEntrance.masque,
              ) ??
              '{}',
        );
        final written = const JsonEncoder.withIndent('  ').convert(document);
        final file = File('test/data/install/xray_client/$name.json');
        if (Platform.environment['UPDATE_FIXTURES'] == '1') {
          file
            ..parent.createSync(recursive: true)
            ..writeAsStringSync('$written\n');
        }
        expect(
          file.readAsStringSync().trim(),
          written,
          reason:
              'rerun with UPDATE_FIXTURES=1 and then go test in '
              'tool/xray_client_contract',
        );
      });
    }
  });

  test('MASQUE gives addresses over IPv6 only where the container goes out '
      'over it', () async {
    Future<List<Object?>> poolWith({required bool route}) async {
      final session = _freshContainer();
      if (route) {
        session.answer(
          'ip -6 route show default',
          stdout: 'default via fe80::1 dev eth0\n',
        );
      }
      await _issue(session, overrides: {XraySettingKeys.masque: true});
      final inbounds = _uploadedServerConfig(session)['inbounds']! as List;
      return ((inbounds[1] as Map)['settings'] as Map)['address'] as List;
    }

    expect(await poolWith(route: false), hasLength(1));
    expect(await poolWith(route: true), hasLength(2));
  });

  group('an XDRIVE entrance', () {
    FakeSshSession keyed({String core = '26.12.22'}) =>
        _freshContainer(core: core)..answer(
          'xray vlessenc',
          stdout:
              'Authentication: ML-KEM-768, Post-Quantum\n'
              '"decryption": "mlkem768x25519plus.native.600s.$_mlkemSeed"\n'
              '"encryption": "mlkem768x25519plus.native.0rtt.$_mlkemSeed"\n',
        );

    test(
      'polls the folder as VLESS with encryption for every access',
      () async {
        final session = keyed();

        final issued = await _issue(session, overrides: _xdrive);

        final inbounds = _uploadedServerConfig(session)['inbounds']! as List;
        final xdrive = inbounds.last as Map<String, Object?>;
        final settings = xdrive['settings']! as Map<String, Object?>;
        expect((xdrive['streamSettings']! as Map)['network'], 'xdrive');
        expect(settings['decryption'], startsWith('mlkem768x25519plus'));
        expect(settings['clients'], [
          {'id': _uuid, 'email': _uuid},
        ]);
        final document = jsonDecode(
          (issued as XrayProtocolConfig).clientConfig?.documentOf(
                XrayEntrance.xdrive,
              ) ??
              '{}',
        );
        expect(jsonEncode(document), isNot(contains('"mux"')));
        expect(jsonEncode(document), isNot(contains('"multiplex"')));
      },
    );

    test('takes the pair of the main entrance, which answers without it '
        'where its own option is off', () async {
      final pair = [
        xrayContainerPaths.vlessDecryption,
        xrayContainerPaths.vlessEncryption,
      ];
      final signature = [
        xrayContainerPaths.mldsa65Seed,
        xrayContainerPaths.mldsa65Verify,
      ];
      for (final (encrypted, mldsa65, stored) in [
        (false, false, true),
        (false, false, false),
        (false, true, true),
        (true, false, false),
        (true, true, true),
        (true, true, false),
      ]) {
        final session = _freshContainer()
          ..answer('xray vlessenc', stdout: _vlessenc)
          ..answer('xray mldsa65', stdout: 'Seed: $_seed\nVerify: $_verify\n');
        if (stored) {
          session.containerFiles.addAll({
            xrayContainerPaths.vlessDecryption: ' $_pqDecryption\n',
            xrayContainerPaths.vlessEncryption: '$_pqEncryption\r\n',
            xrayContainerPaths.mldsa65Seed: '$_seed\n',
            xrayContainerPaths.mldsa65Verify: '$_verify\n',
          });
        }
        final reason = 'encrypted $encrypted, mldsa65 $mldsa65, stored $stored';

        final issued = await _issue(
          session,
          overrides: {
            ..._xdrive,
            XraySettingKeys.vlessEncryption: encrypted,
            XraySettingKeys.mldsa65: mldsa65,
          },
        );

        final inbounds = _uploadedServerConfig(session)['inbounds']! as List;
        String? decryptionOf(Object? inbound) =>
            ((inbound as Map)['settings'] as Map)['decryption'] as String?;
        expect(
          decryptionOf(inbounds.first),
          encrypted ? _pqDecryption : 'none',
          reason: reason,
        );
        expect(decryptionOf(inbounds.last), _pqDecryption, reason: reason);
        final client = (issued as XrayProtocolConfig).clientConfig!;
        String? encryptionIn(String document) =>
            (_first(
                      jsonDecode(document) as Map<String, Object?>,
                      'outbounds',
                    )['settings']!
                    as Map<String, Object?>)['encryption']
                as String?;
        expect(
          encryptionIn(client.nativeConfig),
          encrypted ? _pqEncryption : 'none',
          reason: reason,
        );
        expect(
          encryptionIn(client.documentOf(XrayEntrance.xdrive)!),
          _pqEncryption,
          reason: reason,
        );

        expect(
          session.containerReads.where(
            (paths) => paths.any([...pair, ...signature].contains),
          ),
          [
            [if (mldsa65) ...signature, ...pair],
          ],
          reason: reason,
        );
        expect(
          session.commands.where((command) => command.contains('vlessenc')),
          hasLength(stored ? 0 : 1),
          reason: reason,
        );
        expect(
          session.commands.where((command) => command.endsWith('xray mldsa65')),
          hasLength(!stored && mldsa65 ? 1 : 0),
          reason: reason,
        );
      }
    });

    test('half a pair is made anew, once', () async {
      final session = _freshContainer()
        ..containerFiles[xrayContainerPaths.vlessDecryption] =
            '$_pqDecryption\n'
        ..answer('xray vlessenc', stdout: _vlessenc);

      await _issue(
        session,
        overrides: {..._xdrive, XraySettingKeys.vlessEncryption: true},
      );

      expect(
        session.commands.where((command) => command.contains('vlessenc')),
        hasLength(1),
      );
      expect(
        session.containerFiles[xrayContainerPaths.vlessEncryption]?.trim(),
        _pqEncryption,
      );
    });

    group('on a core that frames Google Drive the old way', () {
      const refused = ServerFailure(
        ServerFailureReason.xrayCoreTooOldForGoogleDrive,
      );
      FakeSshSession older() => keyed(core: '26.11.9');

      test('is refused before anything is written', () async {
        final session = older();

        await expectLater(
          _issue(session, overrides: _xdrive),
          throwsA(refused),
        );
        expect(
          session.containerUploads.where(
            (upload) => upload.path == xrayContainerPaths.config,
          ),
          isEmpty,
        );
      });

      test('goes over S3, which both read', () async {
        final issued =
            await _issue(older(), overrides: _xdriveS3) as XrayProtocolConfig;

        expect(issued.clientConfig?.documentOf(XrayEntrance.xdrive), isNotNull);
      });

      test('keeps out only the access that takes the entrance along', () async {
        final session = older();
        await _issue(session, overrides: const {});
        final defaults = await newContainerConfig(DockerContainer.xray);
        Future<ProtocolConfig> issueTo({required bool includeXdrive}) =>
            issueXrayClientConfig(
              session: session,
              container: DockerContainer.xray,
              hostName: 'vpn.example.org',
              serverConfig: containerConfigOf(DockerContainer.xray, {
                ...defaults.server,
                ..._xdrive,
              }),
              includeXdrive: includeXdrive,
            );

        await expectLater(issueTo(includeXdrive: true), throwsA(refused));
        expect(await issueTo(includeXdrive: false), isA<XrayProtocolConfig>());
      });
    });

    test('goes to another device only when asked, and the grant never in '
        'the server half', () async {
      Future<XrayProtocolConfig> issueTo({required bool includeXdrive}) async {
        final session = keyed();
        await _issue(session, overrides: _xdrive);
        final defaults = await newContainerConfig(DockerContainer.xray);
        return await issueXrayClientConfig(
          session: session,
          container: DockerContainer.xray,
          hostName: 'vpn.example.org',
          serverConfig: containerConfigOf(DockerContainer.xray, {
            ...defaults.server,
            ..._xdrive,
          }),
          includeXdrive: includeXdrive,
        ) as XrayProtocolConfig;
      }

      final plain = await issueTo(includeXdrive: false);
      final asked = await issueTo(includeXdrive: true);

      expect(plain.clientConfig?.documentOf(XrayEntrance.xdrive), isNull);
      expect(asked.clientConfig?.documentOf(XrayEntrance.xdrive), isNotNull);
      for (final issued in [plain, asked]) {
        expect(
          issued.server.keys.toSet().intersection(
            XraySettingKeys.xdriveSecrets,
          ),
          isEmpty,
        );
      }
    });

    test('is not built until Google has granted it', () async {
      final session = keyed();

      await _issue(session, overrides: {XraySettingKeys.xdrive: true});

      expect(_uploadedServerConfig(session)['inbounds'], hasLength(1));
    });
  });

  group('documents the server core is asked about', () {
    /// Keys of the form the core parses, unlike the ones above.
    FakeSshSession container() => FakeSshSession()
      ..containerFiles[xrayContainerPaths.uuid] = '$_uuid\n'
      ..containerFiles[xrayContainerPaths.publicKey] = '$_publicKey\n'
      ..containerFiles[xrayContainerPaths.privateKey] = '$_x25519Private\n'
      ..containerFiles[xrayContainerPaths.shortId] = '$_shortId\n'
      ..answer('xray version', stdout: 'Xray 26.12.22 (Xray)\n')
      ..answer('xray mldsa65', stdout: 'Seed: $_mldsa65Seed\nVerify: v\n')
      ..answer(
        'xray vlessenc',
        stdout:
            'Authentication: ML-KEM-768, Post-Quantum\n'
            '"decryption": "mlkem768x25519plus.native.600s.$_mlkemSeed"\n'
            '"encryption": "mlkem768x25519plus.native.0rtt.$_mlkemSeed"\n',
      );

    const settings = <String, Map<String, Object?>>{
      'reality_vision': {},
      'reality_post_quantum': {
        XraySettingKeys.mldsa65: true,
        XraySettingKeys.vlessEncryption: true,
      },
      'reality_without_flow': {XraySettingKeys.flow: ''},
      'tls_vision': {
        XraySettingKeys.security: 'tls',
        XraySettingKeys.alpn: 'h2,http/1.1',
      },
      'xhttp_reality_packet_up': {
        XraySettingKeys.transport: 'xhttp',
        XraySettingKeys.xhttpMode: 'packet-up',
        XraySettingKeys.xhttpPath: '/p',
        XraySettingKeys.xhttpSessionPlacement: 'Header',
        XraySettingKeys.xhttpSessionKey: 'X-Session',
        XraySettingKeys.xhttpSeqPlacement: 'Query',
        XraySettingKeys.xhttpSeqKey: 'q',
        XraySettingKeys.xhttpUplinkDataPlacement: 'Header',
        XraySettingKeys.xhttpUplinkDataKey: 'X-Data',
        XraySettingKeys.xhttpScMaxBufferedPosts: '30',
        XraySettingKeys.xhttpDisableGrpc: true,
        XraySettingKeys.xhttpDisableSse: true,
        XraySettingKeys.xPaddingObfsMode: true,
        XraySettingKeys.xPaddingBytesMin: '100',
        XraySettingKeys.xPaddingBytesMax: '1000',
        XraySettingKeys.xPaddingMethod: 'tokenish',
        XraySettingKeys.vlessEncryption: true,
      },
      'xhttp_tls': {
        XraySettingKeys.transport: 'xhttp',
        XraySettingKeys.security: 'tls',
        XraySettingKeys.xhttpWideWindows: true,
      },
      'reality_masque': {XraySettingKeys.masque: true},
      'reality_masque_ipv6': {XraySettingKeys.masque: true},
      'mkcp_masque': {
        XraySettingKeys.masque: true,
        XraySettingKeys.transport: 'mkcp',
      },
      'reality_xdrive': _xdrive,
      'reality_xdrive_s3': _xdriveS3,
      'reality_warp': {},
      'tls_masque': {
        XraySettingKeys.security: 'tls',
        XraySettingKeys.masque: true,
      },
      'mkcp': {
        XraySettingKeys.transport: 'mkcp',
        XraySettingKeys.mkcpMtu: '1350',
        XraySettingKeys.mkcpMaxSendingWindow: '4096',
        XraySettingKeys.mkcpCwndMultiplier: '2',
      },
    };

    for (final MapEntry(key: name, value: overrides) in settings.entries) {
      test('$name is the fixture tool/xray_server_contract loads', () async {
        final session = container();
        if (name.endsWith('_ipv6')) {
          session.answer(
            'ip -6 route show default',
            stdout: 'default via fe80::1 dev eth0\n',
          );
        }
        if (name.endsWith('_warp')) {
          session.containerFiles[warpPathsOf(DockerContainer.xray)
              .route] = const WarpRoute(
            secretKey: '4zXogmz7hu+H+JQ1h86btbAoW/42lKpF33ilVlPU+Sw=',
            addresses: ['172.16.0.2/32', '2606:4700:110:8a36::1/128'],
            peerPublicKey: '7dZd+0trliY6wuRl/5PtRkiDmi68Zn/82e3VyZ6Sta0=',
            endpoint: '162.159.192.7:2408',
            reserved: [1, 2, 3],
            services: {CheckedService.chatGpt, CheckedService.netflix},
          ).encode();
        }

        await _issue(session, overrides: overrides);

        final written = const JsonEncoder.withIndent('  ')
            .convert(_uploadedServerConfig(session));
        final file = File('test/data/install/xray_server/$name.json');
        if (Platform.environment['UPDATE_FIXTURES'] == '1') {
          file
            ..parent.createSync(recursive: true)
            ..writeAsStringSync('$written\n');
        }

        expect(
          file.readAsStringSync().trim(),
          written,
          reason:
              'rerun with UPDATE_FIXTURES=1 and then go test in '
              'tool/xray_server_contract',
        );
      });
    }
  });

  group('reading what the core prints', () {
    test('the ML-DSA-65 pair', () {
      expect(parseXrayMldsa65('Seed: $_seed\nVerify: $_verify\n'), (
        _seed,
        _verify,
      ));
      expect(parseXrayMldsa65('Invalid length of ML-DSA-65 seed.\n'), isNull);
    });

    test('the ML-KEM-768 pair and not the X25519 one before it', () {
      expect(parseXrayVlessEncryption(_vlessenc), (
        _pqDecryption,
        _pqEncryption,
      ));
      expect(
        parseXrayVlessEncryption(
          _vlessenc.split('Authentication: ML-KEM').first,
        ),
        isNull,
      );
    });
  });
}

final String _mlkemSeed = base64Url
    .encode(List<int>.filled(64, 3))
    .replaceAll('=', '');
final String _x25519Private = base64Url
    .encode(List<int>.filled(32, 5))
    .replaceAll('=', '');

final String _mldsa65Seed = base64Url
    .encode(List<int>.filled(32, 7))
    .replaceAll('=', '');

const String _seed = 'c2VlZC1vZi10aGlydHktdHdvLWJ5dGVzLWZvci10ZXN0';
const String _verify = 'dmVyaWZ5LWtleS1vZi1hbi1tbC1kc2EtNjUtcGFpcg';

const String _pqDecryption =
    'mlkem768x25519plus.native.600s.cHEtc2VydmVyLWtleS1zZWVkLWZvci10ZXN0cw';
const String _pqEncryption =
    'mlkem768x25519plus.native.0rtt.cHEtY2xpZW50LWtleS1mb3ItdGVzdHM';

/// The shape `xray vlessenc` prints in v26.7.28.
const String _vlessenc =
    'Choose one Authentication to use, do not mix them. '
    'Ephemeral key exchange is Post-Quantum safe anyway.\n\n'
    'Authentication: X25519, not Post-Quantum\n'
    '"decryption": "mlkem768x25519plus.native.600s.eDI1NTE5LXNlcnZlcg"\n'
    '"encryption": "mlkem768x25519plus.native.0rtt.eDI1NTE5LWNsaWVudA"\n\n'
    'Authentication: ML-KEM-768, Post-Quantum\n'
    '"decryption": "$_pqDecryption"\n'
    '"encryption": "$_pqEncryption"\n';
