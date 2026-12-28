import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/xray_site_check.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';

import '../ssh/fake_ssh_session.dart';

const String _control = 'www.samsung.com';

FakeSshSession _server(Map<String, Object?> reality) => FakeSshSession()
  ..containerFiles[xrayContainerPaths.publicKey] = 'public\n'
  ..containerFiles[xrayContainerPaths.config] = jsonEncode({
    'inbounds': [
      {
        'protocol': 'vless',
        'streamSettings': {'security': 'reality', 'realitySettings': reality},
      },
    ],
  });

Iterable<String> _probes(FakeSshSession session) =>
    session.scripts.where((script) => script == realityProbeScript);

void main() {
  group('a document about to be written', () {
    Future<void> check(String said) => checkRealitySite(
      FakeSshSession()..answer('reality_probe', stdout: '$said\n'),
      DockerContainer.xray,
      server: const {},
      client: const {},
    );

    test('is refused with a site REALITY cannot use, and says why', () async {
      await expectLater(
        check('reality_probe=refused'),
        throwsA(
          const ServerFailure(ServerFailureReason.xrayRealitySiteRefused),
        ),
      );
      await expectLater(
        check('reality_probe=short'),
        throwsA(
          const ServerFailure(ServerFailureReason.xrayMldsa65SiteTooShort),
        ),
      );
    });

    test('passes with a site that carries it, or a probe that did not run', () {
      expect(check('reality_probe=carries'), completes);
      expect(check('reality_probe=unknown'), completes);
      expect(check(''), completes);
    });
  });

  test('the probe pair talks on the loopback and shows its records', () {
    final probe = realityProbeDocuments(
      server: {
        'inbounds': [
          {
            'port': 443,
            'streamSettings': {
              'realitySettings': {'mldsa65Seed': 's'},
            },
          },
          {'protocol': 'masque', 'port': 443},
        ],
      },
      client: {
        'inbounds': [
          {'port': 10808},
        ],
        'outbounds': [
          {
            'settings': {'address': 'vpn.example.org', 'port': 443},
          },
        ],
      },
    );

    final server = jsonDecode(probe.server) as Map<String, Object?>;
    final inbound = (server['inbounds']! as List).single as Map;
    final reality = (inbound['streamSettings'] as Map)['realitySettings'];
    expect(inbound['listen'], '127.0.0.1');
    expect(inbound['port'], isNot(443));
    expect(reality, {'mldsa65Seed': 's', 'show': true});

    final client = jsonDecode(probe.client) as Map<String, Object?>;
    final target = ((client['outbounds']! as List).single as Map)['settings'];
    expect(target, {'address': '127.0.0.1', 'port': inbound['port']});
    expect(((client['inbounds']! as List).single as Map)['port'], isNot(10808));
  });

  group('the site of a running server', () {
    const reality = {
      'dest': 'gone.example.org:443',
      'serverNames': ['gone.example.org'],
      'shortIds': ['a1b2'],
      'privateKey': 'private',
    };

    test('is dead when the handshake says so too', () async {
      final session = _server(reality)
        ..answer('reality_probe', stdout: 'reality_probe=refused\n')
        ..answer('reality_site', stdout: 'reality_site=$_control\n');

      expect(
        await deadRealitySite(session, DockerContainer.xray),
        'gone.example.org',
      );
      final client = jsonDecode(
        session.containerUploads
            .singleWhere((upload) => upload.path.endsWith('probe-client.json'))
            .text,
      );
      final stream =
          (((client as Map)['outbounds'] as List).single
                  as Map)['streamSettings']
              as Map;
      expect(stream['realitySettings'], {
        'serverName': 'gone.example.org',
        'shortId': 'a1b2',
        'publicKey': 'public',
        'fingerprint': XrayDefaults.fingerprint,
      });
    });

    test('is not when REALITY still gets its handshake', () async {
      final session = _server(reality)
        ..answer('reality_probe', stdout: 'reality_probe=carries\n')
        ..answer('reality_site', stdout: 'reality_site=$_control\n');

      expect(await deadRealitySite(session, DockerContainer.xray), isNull);
    });

    test('is not probed when it answers, or when nothing does', () async {
      for (final answered in ['reality_site=gone.example.org\n', '']) {
        final session = _server(reality)
          ..answer('reality_site', stdout: answered);

        expect(await deadRealitySite(session, DockerContainer.xray), isNull);
        expect(_probes(session), isEmpty);
      }
    });

    test("is the owner's own unless it is a public name on 443", () async {
      for (final target in [
        '127.0.0.1:8443',
        '127.0.0.1:443',
        'localhost:443',
        r'$(reboot).example.org:443',
        '/run/site.sock',
      ]) {
        final session = _server({...reality, 'dest': target});

        expect(await deadRealitySite(session, DockerContainer.xray), isNull);
        expect(session.scripts, isEmpty, reason: target);
      }
    });
  });

  group('a new server', () {
    const settings = <String, Object?>{
      XraySettingKeys.site: 'www.nvidia.com',
      XraySettingKeys.security: 'reality',
    };

    Future<Object?> siteOf(
      Map<String, Object?> settings, {
      String answered = 'reality_site=www.mozilla.org\n',
    }) async {
      final kept = await withAnsweringSite(
        FakeSshSession()..answer('reality_site', stdout: answered),
        DockerContainer.xray,
        settings,
      );
      return kept[XraySettingKeys.site];
    }

    test('takes the first listed site that answers it', () async {
      expect(await siteOf(settings), 'www.mozilla.org');
      expect(await siteOf(settings, answered: ''), 'www.nvidia.com');
    });

    test('keeps a site or an SNI chosen by hand', () async {
      expect(
        await siteOf({...settings, XraySettingKeys.site: 'own.example.org'}),
        'own.example.org',
      );
      expect(
        await siteOf({...settings, XraySettingKeys.sni: 'own.example.org'}),
        'www.nvidia.com',
      );
    });
  });
}
