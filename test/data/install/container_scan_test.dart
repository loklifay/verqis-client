import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/container_scan.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';

import '../posix_shell.dart';
import '../ssh/fake_ssh_session.dart';

const InstalledContainer _xray = InstalledContainer(
  container: DockerContainer.xray,
  port: '443',
  transportProto: 'tcp',
);

/// What the settings screen gets back from a container somebody else wrote.
Future<Map<String, Object?>> _readBack({
  Map<String, Object?> reality = const <String, Object?>{},
  String decryption = 'none',
  List<Object?> clients = const <Object?>[],
  Map<String, Object?>? stream,
}) async {
  final session = FakeSshSession()
    ..containerFiles[xrayContainerPaths.config] = jsonEncode({
      'inbounds': [
        {
          'protocol': 'vless',
          'settings': {'clients': clients, 'decryption': decryption},
          'streamSettings':
              stream ??
              {
                'network': 'tcp',
                'security': 'reality',
                'realitySettings': reality,
              },
        },
      ],
    });
  final config = await readInstalledConfig(session, _xray);
  return config!.server;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a container with no conf of its own has nothing to read', () async {
    for (final container in const [
      DockerContainer.ipsec,
      DockerContainer.ssXray,
      DockerContainer.openVpn,
    ]) {
      final config = await readInstalledConfig(
        FakeSshSession(),
        InstalledContainer(
          container: container,
          port: '500',
          transportProto: 'udp',
        ),
      );

      expect(config, isNull, reason: container.wireName);
    }
  });

  group('an xray server read back', () {
    test('a transport it wrote reads back the same', () async {
      for (final settings in const <Map<String, Object?>>[
        {
          XraySettingKeys.security: 'none',
          XraySettingKeys.transport: 'xhttp',
          XraySettingKeys.xhttpMode: 'Packet-up',
          XraySettingKeys.xhttpPath: '/feed',
          XraySettingKeys.xhttpHost: 'cdn.example',
          XraySettingKeys.xhttpUplinkDataPlacement: 'Query',
          XraySettingKeys.xhttpSessionPlacement: 'Header',
          XraySettingKeys.xhttpSessionKey: 'X-Session',
          XraySettingKeys.xhttpScMaxEachPostBytesMin: '500',
          XraySettingKeys.xhttpScMaxEachPostBytesMax: '900',
          XraySettingKeys.xPaddingMethod: 'Tokenish',
          XraySettingKeys.xhttpDisableGrpc: false,
          XraySettingKeys.xhttpWideWindows: true,
        },
        {
          XraySettingKeys.security: 'tls',
          XraySettingKeys.sni: 'front.example',
          XraySettingKeys.alpn: 'h2,http/1.1',
          XraySettingKeys.transport: 'mkcp',
          XraySettingKeys.mkcpMtu: '1200',
          XraySettingKeys.mkcpTti: '20',
          XraySettingKeys.mkcpMaxSendingWindow: '4800',
        },
      ]) {
        final written = buildXrayStreamSettings(
          settings,
          side: XraySide.server,
        );

        final server = await _readBack(stream: written);

        expect(
          buildXrayStreamSettings(server, side: XraySide.server),
          written,
          reason: '${settings[XraySettingKeys.transport]}',
        );
      }
    });

    test('ranges the original wrote as objects are understood', () async {
      final server = await _readBack(
        stream: {
          'network': 'xhttp',
          'security': 'none',
          'xhttpSettings': {
            'mode': 'stream-one',
            'xPaddingBytes': {'from': 10, 'to': 20},
            'scMaxEachPostBytes': 1000,
          },
        },
      );

      expect(server[XraySettingKeys.xhttpMode], 'Stream-one');
      expect(server[XraySettingKeys.xPaddingBytesMin], '10');
      expect(server[XraySettingKeys.xPaddingBytesMax], '20');
      expect(server[XraySettingKeys.xhttpScMaxEachPostBytesMin], '1000');
      expect(server[XraySettingKeys.xhttpScMaxEachPostBytesMax], '1000');
    });

    test('takes the site from target where there is no dest', () async {
      final server = await _readBack(
        reality: {'target': 'www.example.com:443'},
      );

      expect(server[XraySettingKeys.site], 'www.example.com');
    });

    test('keeps the post-quantum options it found on', () async {
      final server = await _readBack(
        reality: {'dest': 'www.example.com:443', 'mldsa65Seed': 'seed'},
        decryption: 'mlkem768x25519plus.native.600s.key',
      );

      expect(xrayFlag(server, XraySettingKeys.mldsa65), isTrue);
      expect(xrayFlag(server, XraySettingKeys.vlessEncryption), isTrue);
    });

    test("tells the owner's site from a borrowed one", () async {
      final server = await _readBack(
        reality: {
          'dest': '127.0.0.1:8443',
          'serverNames': ['site.example.org', 'www.example.com'],
        },
      );

      expect(server[XraySettingKeys.ownSite], isTrue);
      expect(server[XraySettingKeys.ownSiteDomain], 'site.example.org');
      expect(server[XraySettingKeys.site], 'www.example.com');
      expect(server, isNot(contains(XraySettingKeys.sni)));
    });

    test('leaves them off where the server has none', () async {
      final server = await _readBack(reality: {'dest': 'www.example.com:443'});

      expect(xrayFlag(server, XraySettingKeys.mldsa65), isFalse);
      expect(xrayFlag(server, XraySettingKeys.vlessEncryption), isFalse);
    });

    test('a masking site apart from the SNI survives the round trip', () async {
      const settings = <String, Object?>{
        XraySettingKeys.security: 'reality',
        XraySettingKeys.site: 'cover.example',
        XraySettingKeys.sni: 'www.cover.example',
      };
      final written = xrayServerReality(
        settings,
        privateKey: 'key',
        shortId: 'id',
      );

      final server = await _readBack(reality: written);

      expect(server[XraySettingKeys.site], 'cover.example');
      expect(server[XraySettingKeys.sni], 'www.cover.example');
      expect(
        xrayServerReality(server, privateKey: 'key', shortId: 'id'),
        written,
      );
    });

    test('an access without a flow reads as no flow', () async {
      final server = await _readBack(
        clients: [
          {'id': 'a'},
        ],
      );

      expect(xrayFlowOf(server), isEmpty);
    });
  });

  group('a FreeBSD host scanned', () {
    final String? shell = posixShell();
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('amnezia-scan');
      Directory('${sandbox.path}/bin').createSync();
      File('${sandbox.path}/bin/sudo')
          .writeAsStringSync('#!/bin/sh\nexec "\$@"\n');
      File('${sandbox.path}/bin/ifconfig')
          .writeAsStringSync('#!/bin/sh\n[ -f "\$PWD/interface.up" ]\n');
      final marked = Process.runSync(
        shell!,
        ['-c', 'chmod +x bin/*'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );
      expect(marked.exitCode, 0, reason: '${marked.stderr}');
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    /// The scan, with the host's `/opt` moved into the sandbox.
    Future<ServerScan> scan() async {
      final process = await Process.start(
        shell!,
        ['-c', r'PATH="$PWD/bin:$PATH"; export PATH; exec sh'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );
      process.stdin.write(
        shellInput(freeBsdScanCommand.replaceAll('/opt/', 'opt/')),
      );
      await process.stdin.close();
      final printed = await process.stdout.transform(utf8.decoder).join();
      await process.exitCode;
      return parseRunningContainers(printed);
    }

    void writeConfig() {
      File('${sandbox.path}/opt/amnezia/awg/awg0.conf')
        ..createSync(recursive: true)
        ..writeAsStringSync('[Interface]\nListenPort = 51820\n');
    }

    test('a raised interface reads as the running container', () async {
      writeConfig();
      File('${sandbox.path}/interface.up').createSync();

      final found = (await scan()).containers.single;

      expect(found.container, DockerContainer.awg2);
      expect(found.port, '51820');
      expect(found.transportProto, 'udp');
    }, skip: shellSkip(shell));

    test('a config without its interface is not running', () async {
      writeConfig();

      expect((await scan()).containers, isEmpty);
    }, skip: shellSkip(shell));

    test('a host without the config has nothing installed', () async {
      expect((await scan()).containers, isEmpty);
    }, skip: shellSkip(shell));

    test('the session asks the host, never docker', () async {
      final session = FakeSshSession()..system = HostSystem.freeBsd;

      await scanServer(session);

      expect(session.commands, [freeBsdScanCommand]);
    });
  });

  group('a container an older client named', () {
    const String legacy =
        'amnezia-awg-alt\tUp 2 hours\t0.0.0.0:51821->51821/udp';
    const String current =
        'verqis-awg-alt\tUp 2 hours\t0.0.0.0:51821->51821/udp';

    test('is read as the container it is', () {
      expect(
        parseRunningContainers('$legacy\n').containers.single.container,
        DockerContainer.awgAlt,
      );
    });

    test('is renamed where the scan meets it, then read again', () async {
      final session = FakeSshSession()
        ..answerEach('docker ps -a', ['$legacy\n', '$current\n']);

      final scan = await scanServer(session);

      expect(scan.containers.single.container, DockerContainer.awgAlt);
      expect(
        session.commands,
        contains(contains('docker rename amnezia-awg-alt verqis-awg-alt')),
      );
      expect(
        session.commands.where((command) => command.contains('docker ps -a')),
        hasLength(2),
      );
    });

    test('a machine of current names is only read', () async {
      final session = FakeSshSession()
        ..answer('docker ps -a', stdout: '$current\nverqis-patches\tUp\t\n');

      final scan = await scanServer(session);

      expect(session.commands, hasLength(1));
      expect(scan.containers.single.container, DockerContainer.awgAlt);
    });
  });
}
