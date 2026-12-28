import 'dart:math';

import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/data/install/container_defaults.dart';
import 'package:verqis_client/data/ssh/script_vars.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

const int _initiation = 148;
const int _response = 92;
const int _cookieReply = 64;

void main() {
  group('a new AmneziaWG container', () {
    test('is generated as version 3.1 with every parameter filled', () async {
      final config = await newContainerConfig(DockerContainer.awg2);

      expect(config, isA<AwgProtocolConfig>());
      expect(config.server[ConfigKeys.protocolVersion], '3.1');
      expect(isAwg3(config.server), isTrue);
      for (final key in ConfigKeys.awg3Keys) {
        expect(config.server[key], isNotEmpty, reason: key);
      }
      expect(config.server[ConfigKeys.port], ProtocolDefaults.awgPort);
      expect(config.server[ConfigKeys.transportProto], 'udp');
    });

    test('the obfuscation key is a fresh 32 bytes each time', () async {
      final first = await newContainerConfig(DockerContainer.awg2);
      final second = await newContainerConfig(DockerContainer.awg2);

      expect(
        first.server[ConfigKeys.headerProtectionKey],
        isNot(second.server[ConfigKeys.headerProtectionKey]),
      );
    });

    test('no two handshake packets come out the same length', () async {
      for (var seed = 0; seed < 200; seed++) {
        final config = await newContainerConfig(
          DockerContainer.awg2,
          random: Random(seed),
        );

        final s1 = int.parse(
          config.server[ConfigKeys.initPacketJunkSize]! as String,
        );
        final s2 = int.parse(
          config.server[ConfigKeys.responsePacketJunkSize]! as String,
        );
        final s3 = int.parse(
          config.server[ConfigKeys.cookieReplyPacketJunkSize]! as String,
        );
        final s4 = int.parse(
          config.server[ConfigKeys.transportPacketJunkSize]! as String,
        );

        expect({s1, s2, s3}, hasLength(3), reason: 'seed $seed');
        expect(s4, isNot(s2), reason: 'seed $seed');
        expect(s4, isNot(s3), reason: 'seed $seed');
        expect(s1 + _initiation, isNot(s2 + _response), reason: 'seed $seed');
        expect(
          s1 + _initiation,
          isNot(s3 + _cookieReply),
          reason: 'seed $seed',
        );
        expect(s2 + _response, isNot(s3 + _cookieReply), reason: 'seed $seed');
      }
    });

    test('takes the port it is given', () async {
      final config = await newContainerConfig(
        DockerContainer.awg2,
        port: '41820',
      );

      expect(config.server[ConfigKeys.port], '41820');
    });
  });

  group('a new WireGuard container', () {
    test('carries the subnet and the port and nothing else', () async {
      final config = await newContainerConfig(DockerContainer.wireGuard);

      expect(config, isA<WireGuardProtocolConfig>());
      expect(config.server[ConfigKeys.port], ProtocolDefaults.wireGuardPort);
      expect(config.server[ConfigKeys.subnetAddress], '10.8.1.0');
      expect(config.server[ConfigKeys.junkPacketCount], isNull);
    });
  });

  group('an xray container', () {
    test('is described by the keys that define it', () async {
      final config = await newContainerConfig(DockerContainer.xray);

      expect(config, isA<XrayProtocolConfig>());
      expect(config.protocolName, 'xray');
      expect(config.server[ConfigKeys.port], '443');
      expect(config.server['xray_security'], 'reality');
      expect(config.server['xray_transport'], 'raw');
      expect(config.server['site'], isIn(XrayDefaults.installSites));
    });

    test('takes its site at random, so servers do not share one SNI', () async {
      final sites = <Object?>{
        for (var seed = 0; seed < 32; seed++)
          (await newContainerConfig(
            DockerContainer.xray,
            random: Random(seed),
          )).server['site'],
      };

      expect(sites.length, greaterThan(1));
      expect(sites, everyElement(isIn(XrayDefaults.installSites)));
    });

    test('leaves the forty other keys to their defaults', () async {
      final config = await newContainerConfig(DockerContainer.xray);

      expect(config.server['xhttp_mode'], isNull);
      expect(xraySetting(config.server, 'xhttp_mode'), 'Stream-one');
      expect(xraySetting(config.server, 'mkcp_tti'), '50');
    });

    test('a config without a site keeps the one it was set up with', () {
      expect(xraySetting(const {}, 'site'), 'www.googletagmanager.com');
    });
  });

  test('a container this build cannot install is refused', () {
    expect(
      () => newContainerConfig(DockerContainer.openVpn),
      throwsArgumentError,
    );
  });

  group('what a settings change costs', () {
    test('the port cannot be rewritten in place', () {
      expect(
        reinstallRequired(
          <String, Object?>{'port': '443'},
          <String, Object?>{'port': '8443'},
        ),
        isTrue,
      );
    });

    test('a number and the same number as text are the same port', () {
      expect(
        reinstallRequired(
          <String, Object?>{'port': 443},
          <String, Object?>{'port': '443'},
        ),
        isFalse,
      );
    });

    test('everything else is a rewrite and a restart', () {
      expect(
        reinstallRequired(
          <String, Object?>{'port': '443', 'xray_security': 'reality'},
          <String, Object?>{'port': '443', 'xray_security': 'tls'},
        ),
        isFalse,
      );
    });
  });
}
