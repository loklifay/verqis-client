// Past the 60 s its shell is given, or a loaded machine cuts it at 30 s.
@Timeout(Duration(seconds: 90))
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/detached_host_script.dart';
import 'package:verqis_client/data/install/exit_ban.dart';
import 'package:verqis_client/data/install/warp_route.dart';
import 'package:verqis_client/domain/server/exit_ban.dart';
import 'package:verqis_client/data/install/xray_configurator.dart';
import 'package:verqis_client/data/install/xray_server_apply.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/data/ssh/script_vars.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/traffic/checked_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../posix_shell.dart';
import '../ssh/fake_ssh_session.dart';

/// Runs the container half of a server config write in a sandbox: the key
/// directory becomes the sandbox, and `xray` a stub that refuses any file
/// mentioning `refused`.
void main() {
  final String? shell = posixShell();

  group('the scripts that swap server.json', () {
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('xray-apply');
      final bin = Directory('${sandbox.path}/bin')..createSync();
      File('${bin.path}/xray')
          .writeAsStringSync('#!/bin/sh\n! grep -q refused "\$4"\n');
      File('${bin.path}/pidof').writeAsStringSync('#!/bin/sh\nexit 0\n');
      File('${bin.path}/sleep').writeAsStringSync('#!/bin/sh\nexit 0\n');
      if (!Platform.isWindows) {
        Process.runSync('chmod', [
          '+x',
          '${bin.path}/xray',
          '${bin.path}/pidof',
          '${bin.path}/sleep',
        ]);
      }
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    /// Forward slashes, since the path lands in a shell line.
    String root() => sandbox.path.replaceAll(r'\', '/');

    String file(String path) => '${root()}/${path.split('/').last}';

    Future<String> run(String script) async {
      final rooted = script.replaceAll('/opt/amnezia/xray/', '${root()}/');
      final separator = Platform.isWindows ? ';' : ':';
      final tools =
          shellEnvironment(shell)?['PATH'] ??
          Platform.environment['PATH'] ??
          '';
      final result = await Process.run(
        shell!,
        ['-c', rooted],
        environment: {
          'PATH': '${sandbox.path}/bin$separator$tools',
          // Git for Windows would turn `-subj /CN=...` into a path.
          'MSYS_NO_PATHCONV': '1',
        },
      ).timeout(const Duration(seconds: 60));
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      return '${result.stdout}';
    }

    test('a config the core takes replaces the live one', () async {
      File(file(xrayContainerPaths.config)).writeAsStringSync('old');
      File(file(xrayStagedConfigPath)).writeAsStringSync('new');

      expect(await run(xraySwapScript), contains('xray_apply=swapped'));
      expect(File(file(xrayContainerPaths.config)).readAsStringSync(), 'new');
      expect(File(file(xrayPreviousConfigPath)).readAsStringSync(), 'old');
      expect(File(file(xrayStagedConfigPath)).existsSync(), isFalse);
    });

    test('a config the core refuses goes and the live one stays', () async {
      File(file(xrayContainerPaths.config)).writeAsStringSync('old');
      File(file(xrayStagedConfigPath)).writeAsStringSync('refused');

      expect(await run(xraySwapScript), contains('xray_apply=invalid'));
      expect(File(file(xrayContainerPaths.config)).readAsStringSync(), 'old');
      expect(File(file(xrayStagedConfigPath)).existsSync(), isFalse);
    });

    test('the old config comes back, and is dropped once served', () async {
      File(file(xrayContainerPaths.config)).writeAsStringSync('new');
      File(file(xrayPreviousConfigPath)).writeAsStringSync('old');

      expect(await run(xrayRestoreScript), contains('xray_restore=done'));
      expect(File(file(xrayContainerPaths.config)).readAsStringSync(), 'old');

      expect(await run(xrayServingScript), contains('xray_serving=1'));
      expect(File(file(xrayPreviousConfigPath)).existsSync(), isFalse);
    });

    group('the restart on the host', () {
      /// `docker exec` runs the container's script here, and the core is up
      /// while the live config is not one it refuses.
      void stubDocker() {
        final bin = '${sandbox.path}/bin';
        File('$bin/docker').writeAsStringSync(
          '#!/bin/sh\n'
          'case "\$1" in\n'
          '  restart) echo "\$2" >> "${root()}/restarts" ;;\n'
          '  exec) shift 4; exec sh -c "\$1" ;;\n'
          'esac\n',
        );
        File('$bin/pidof').writeAsStringSync(
          '#!/bin/sh\n! grep -q refused "${file(xrayContainerPaths.config)}"\n',
        );
        if (!Platform.isWindows) {
          Process.runSync('chmod', ['+x', '$bin/docker', '$bin/pidof']);
        }
      }

      List<String> restarts() {
        final log = File('${root()}/restarts');
        return log.existsSync() ? log.readAsLinesSync() : const [];
      }

      test('a core that comes up keeps the new config', () async {
        stubDocker();
        File(file(xrayContainerPaths.config)).writeAsStringSync('new');
        File(file(xrayPreviousConfigPath)).writeAsStringSync('old');

        expect(
          await run(xrayRestartScript('amnezia-xray')),
          contains('xray_restart=served'),
        );
        expect(File(file(xrayContainerPaths.config)).readAsStringSync(), 'new');
        expect(File(file(xrayPreviousConfigPath)).existsSync(), isFalse);
        expect(restarts(), ['amnezia-xray']);
      });

      test('a core that does not come up gets the old config back', () async {
        stubDocker();
        File(file(xrayContainerPaths.config)).writeAsStringSync('refused');
        File(file(xrayPreviousConfigPath)).writeAsStringSync('old');

        expect(
          await run(xrayRestartScript('amnezia-xray')),
          contains('xray_restart=rolled_back'),
        );
        expect(File(file(xrayContainerPaths.config)).readAsStringSync(), 'old');
        expect(restarts(), ['amnezia-xray', 'amnezia-xray']);
      });
    });

    test('the certificate is made once and pinned by its hash', () async {
      final script = xrayTlsCertificateScript('front.example');

      final first = await run(script);
      final second = await run(script);

      expect(first, matches(RegExp(r'xray_tls_pin=[0-9a-f]{64}\s')));
      expect(second, first);
      final subject = await Process.run('openssl', [
        'x509',
        '-noout',
        '-subject',
        '-in',
        file(xrayContainerPaths.tlsCertificate),
      ]);
      expect('${subject.stdout}', contains('front.example'));
    }, skip: shellSkip(shell) ?? _opensslSkip());
  }, skip: shellSkip(shell));

  group('every access rides its own mark', () {
    const document =
        '{"inbounds":[{"settings":{"clients":[{"id":"a"},'
        '{"id":"b","fwmark":1000000000}]}}],'
        '"outbounds":[{"protocol":"freedom"}]}';

    test('a write marks the unmarked and routes them all', () {
      final written = jsonDecode(withUserMarks(document)) as Map;
      final clients =
          ((written['inbounds'] as List).single as Map)['settings']['clients']
              as List;

      expect(clients.map((client) => client['fwmark']), [
        1000000001,
        1000000000,
      ]);
      expect(
        ((written['routing'] as Map)['rules'] as List).map(
          (rule) => rule['outboundTag'],
        ),
        ['mark-1000000001', 'mark-1000000000'],
      );
    });

    test('a document that rides its marks is written as it came', () {
      final once = withUserMarks(document);

      expect(withUserMarks(once), once);
      expect(xrayRoutesUserMarks(once), isTrue);
      expect(xrayRoutesUserMarks(document), isFalse);
    });

    test('a write through the seam carries the marks', () async {
      final session = FakeSshSession()
        ..containerFiles[xrayContainerPaths.config] = '{}';

      await applyXrayServerConfig(session, DockerContainer.xray, document);

      expect(
        session.containerFiles[xrayContainerPaths.config],
        contains('"outboundTag":"mark-1000000001"'),
      );
    });

    test('what is not a config passes untouched', () {
      expect(withUserMarks('refused'), 'refused');
    });
  });

  group('freedom lets clients reach AmneziaDNS', () {
    List<Object?> finalRules(String written) {
      final document = jsonDecode(written) as Map<String, Object?>;
      final outbound = (document['outbounds']! as List).single as Map;
      return (outbound['settings']! as Map)['finalRules']! as List;
    }

    test('a server written before the rule gets it', () {
      final written = withAmneziaDnsAllowed(
        '{"inbounds":[],"outbounds":[{"protocol":"freedom"}]}\n',
      );

      expect(finalRules(written), [
        {
          'action': 'allow',
          'network': 'tcp,udp',
          'port': '53,8453',
          'ip': ['172.29.172.254'],
        },
      ]);
      expect(written, endsWith('}\n'));
    });

    test('an older rule of ours is widened, not doubled', () {
      final written = withAmneziaDnsAllowed(
        jsonEncode({
          'outbounds': [
            {
              'protocol': 'freedom',
              'settings': {
                'finalRules': [
                  {
                    'action': 'allow',
                    'network': 'tcp,udp',
                    'port': '53',
                    'ip': ['172.29.172.254'],
                  },
                ],
              },
            },
          ],
        }),
      );

      expect(finalRules(written), hasLength(1));
      expect((finalRules(written).single as Map)['port'], '53,8453');
    });

    test('a rule of the owner stays behind it', () {
      const owner = {
        'action': 'block',
        'ip': ['geoip:cn'],
      };
      final written = withAmneziaDnsAllowed(
        jsonEncode({
          'outbounds': [
            {
              'protocol': 'freedom',
              'settings': {
                'finalRules': [owner],
              },
            },
          ],
        }),
      );

      expect(finalRules(written), hasLength(2));
      expect(finalRules(written).last, owner);
    });

    test('a server that has it is written as it came', () {
      final once = withAmneziaDnsAllowed(
        '{"outbounds":[{"protocol":"freedom"}]}',
      );

      expect(withAmneziaDnsAllowed(once), once);
    });

    test('a server without it is found, and healed only when asked', () async {
      final session = FakeSshSession()
        ..containerFiles[xrayContainerPaths.config] =
            '{"outbounds":[{"protocol":"freedom"}]}\n';

      expect(await xrayBlocksAmneziaDns(session, DockerContainer.xray), isTrue);
      expect(
        session.commands.where((line) => line.contains('restart')),
        isEmpty,
      );

      await allowAmneziaDnsOn(session, DockerContainer.xray);

      expect(
        await xrayBlocksAmneziaDns(session, DockerContainer.xray),
        isFalse,
      );
      expect(
        session.commands.where((line) => line.contains('restart')),
        isNotEmpty,
      );
    });

    test('a server that has it is not restarted', () async {
      final session = FakeSshSession()
        ..containerFiles[xrayContainerPaths.config] = withAmneziaDnsAllowed(
          '{"outbounds":[{"protocol":"freedom"}]}',
        );

      await allowAmneziaDnsOn(session, DockerContainer.xray);

      expect(
        session.commands.where((line) => line.contains('restart')),
        isEmpty,
      );
    });

    test('a container with no server.json yet is no finding', () async {
      expect(
        await xrayBlocksAmneziaDns(FakeSshSession(), DockerContainer.xray),
        isFalse,
      );
    });

    test('what is not a config passes untouched', () {
      expect(withAmneziaDnsAllowed('refused'), 'refused');
      expect(
        withAmneziaDnsAllowed('{"outbounds":[{"protocol":"blackhole"}]}'),
        '{"outbounds":[{"protocol":"blackhole"}]}',
      );
    });
  });

  group('.onion leaves by Tor', () {
    Map<String, Object?> routed(Map<String, Object?> document) =>
        jsonDecode(withOnionRouted(jsonEncode(document)))
            as Map<String, Object?>;

    test('the route goes first and the outbound last', () {
      final document = routed({
        'outbounds': [
          {'protocol': 'freedom'},
        ],
        'routing': {
          'rules': [
            {
              'user': ['a'],
              'outboundTag': 'mark-1',
            },
          ],
        },
      });

      final outbounds = document['outbounds']! as List;
      expect((outbounds.first as Map)['protocol'], 'freedom');
      expect(outbounds.last, {
        'tag': xrayOnionOutboundTag,
        'protocol': 'socks',
        'settings': {'address': '127.0.0.1', 'port': 9050},
      });
      final rules = (document['routing']! as Map)['rules']! as List;
      expect(rules.first, {
        'domain': ['domain:onion'],
        'outboundTag': xrayOnionOutboundTag,
      });
      expect(rules, hasLength(2));
    });

    test('a route the mark rules got ahead of is moved first again', () {
      final once = routed({
        'outbounds': [
          {'protocol': 'freedom'},
        ],
      });
      final shuffled = <String, Object?>{
        ...once,
        'routing': {
          'rules': [
            {
              'user': ['a'],
              'outboundTag': 'mark-1',
            },
            ...(once['routing']! as Map)['rules']! as List,
          ],
        },
      };

      final healed = routed(shuffled);
      final rules = (healed['routing']! as Map)['rules']! as List;
      expect((rules.first as Map)['outboundTag'], xrayOnionOutboundTag);
      expect(rules, hasLength(2));
      expect(
        (healed['outbounds']! as List).where(
          (outbound) => (outbound as Map)['tag'] == xrayOnionOutboundTag,
        ),
        hasLength(1),
      );
    });

    test('a server that has it is written as it came', () {
      final once = withOnionRouted('{"outbounds":[{"protocol":"freedom"}]}');
      expect(withOnionRouted(once), once);
    });

    test('what is not a config passes untouched', () {
      expect(withOnionRouted('refused'), 'refused');
    });

    group('the route an older client wrote', () {
      const Map<String, Object?> legacy = {
        'outbounds': [
          {'protocol': 'freedom'},
          {
            'tag': 'amnezia-tor',
            'protocol': 'socks',
            'settings': {'address': '127.0.0.1', 'port': 9050},
          },
        ],
        'routing': {
          'rules': [
            {
              'domain': ['domain:onion'],
              'outboundTag': 'amnezia-tor',
            },
            {'outboundTag': 'direct'},
          ],
        },
      };

      test('counts as the route', () {
        expect(isOnionRouted(jsonEncode(legacy)), isTrue);
      });

      test('is replaced by the current one at the next write', () {
        final healed = routed(legacy);

        expect(jsonEncode(healed), isNot(contains('amnezia-tor')));
        final rules = (healed['routing']! as Map)['rules']! as List;
        expect((rules.first as Map)['outboundTag'], xrayOnionOutboundTag);
        expect(rules, hasLength(2));
        expect(
          (healed['outbounds']! as List).where(
            (outbound) => (outbound as Map)['tag'] == xrayOnionOutboundTag,
          ),
          hasLength(1),
        );
      });

      test('a config without a route is not one', () {
        expect(
          isOnionRouted('{"outbounds":[{"protocol":"freedom"}]}'),
          isFalse,
        );
      });
    });
  });
  group('a MASQUE port of its own', () {
    setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

    const settings = <String, Object?>{
      XraySettingKeys.masque: true,
      XraySettingKeys.transport: 'mkcp',
    };

    test('comes with a new container on the same volume', () async {
      final session = FakeSshSession()
        ..answer(
          'docker port',
          stdout: '443/tcp -> 0.0.0.0:443\n443/udp -> 0.0.0.0:443\n',
        );

      await republishXrayIfNeeded(
        session: session,
        container: DockerContainer.xray,
        hostName: '203.0.113.20',
        settings: settings,
      );

      final run = session.detachedScripts.single;
      expect(run, contains('docker rm -f amnezia-xray'));
      expect(run, contains('-p 8443:8443/udp'));
      expect(run, contains('-v amnezia-xray-data:'));
    });

    test('starts the core in the new container', () async {
      final session = FakeSshSession()
        ..answer(
          'docker port',
          stdout: '443/tcp -> 0.0.0.0:443\n443/udp -> 0.0.0.0:443\n',
        );

      await republishXrayIfNeeded(
        session: session,
        container: DockerContainer.xray,
        hostName: '203.0.113.20',
        settings: settings,
      );

      const staged = '$detachedDirectory/xray-republish-amnezia-xray.start';
      expect(
        session.hostFiles[staged],
        replaceVars(
          await const ScriptRegistry().forContainer(
            ContainerScript.startup,
            DockerContainer.xray,
          ),
          {
            ...baseVars(
              hostName: '203.0.113.20',
              container: DockerContainer.xray,
            ),
            ...xrayVars(settings),
          },
        ),
      );
      final script = session.detachedScripts.single;
      final steps = [
        'docker run -d',
        'sudo docker cp $staged amnezia-xray:/opt/amnezia/start.sh',
        'sudo docker exec -d amnezia-xray sh -c '
            '"chmod a+x /opt/amnezia/start.sh && /opt/amnezia/start.sh"',
      ].map(script.indexOf).toList();
      expect(steps, everyElement(isNonNegative));
      expect(steps, orderedEquals([...steps]..sort()));
    });

    test('leaves a container that already publishes it', () async {
      final session = FakeSshSession()
        ..answer(
          'docker port',
          stdout:
              '443/tcp -> 0.0.0.0:443\n443/udp -> 0.0.0.0:443\n'
              '8443/udp -> 0.0.0.0:8443\n',
        );

      await republishXrayIfNeeded(
        session: session,
        container: DockerContainer.xray,
        hostName: '203.0.113.20',
        settings: settings,
      );

      expect(session.detachedScripts, isEmpty);
      expect(session.commands, isNot(contains(contains('docker rm'))));
    });

    test('leaves a container without MASQUE on the default port', () async {
      final session = FakeSshSession()
        ..answer('docker port', stdout: '443/tcp -> 0.0.0.0:443\n');

      await republishXrayIfNeeded(
        session: session,
        container: DockerContainer.xray,
        hostName: '203.0.113.20',
        settings: const {},
      );

      expect(session.detachedScripts, isEmpty);
    });

    test('gives back the UDP half that nothing in it listens on', () async {
      final session = FakeSshSession()
        ..answer(
          'docker port',
          stdout: '443/tcp -> 0.0.0.0:443\n443/udp -> 0.0.0.0:443\n',
        );

      await republishXrayIfNeeded(
        session: session,
        container: DockerContainer.xray,
        hostName: '203.0.113.20',
        settings: const {},
      );

      final run = session.detachedScripts.single;
      expect(run, contains('-p 443:443/tcp'));
      expect(run, isNot(contains('/udp')));
      expect(run, contains('-v amnezia-xray-data:'));
    });

    FakeSshSession republished() => FakeSshSession()
      ..answer(
        'docker port',
        stdout: '443/tcp -> 0.0.0.0:443\n443/udp -> 0.0.0.0:443\n',
      );

    Future<void> republish(FakeSshSession session) => republishXrayIfNeeded(
      session: session,
      container: DockerContainer.xray,
      hostName: '203.0.113.20',
      settings: settings,
      pacing: _quick,
    );

    test('is made though the session drops as the old one stops', () async {
      final session = republished()
        ..dropAfter('docker rm -f amnezia-xray', refusedReconnects: 2);

      await republish(session);

      expect(session.reconnects, 1);
      expect(session.detachedScripts.single, contains('-p 8443:8443/udp'));
    });

    test('a name docker run finds taken is said as before', () async {
      final session = republished()
        ..answer(
          'docker run -d',
          stdout:
              'docker: Error response from daemon: Conflict. The container '
              'name "/amnezia-xray" is already in use by container "0a1b".\n'
              'xray_republish=startup\n',
        );

      await expectLater(
        republish(session),
        throwsA(const ServerFailure(ServerFailureReason.containerNameTaken)),
      );
    });

    test('a container gone before its core starts is said so', () async {
      final session = republished()
        ..answer(
          'docker run -d',
          stdout:
              '0a1b\nxray_republish=startup\n'
              'Error response from daemon: No such container: amnezia-xray\n',
        );

      await expectLater(
        republish(session),
        throwsA(const ServerFailure(ServerFailureReason.containerMissing)),
      );
    });
  });

  group('a restart that cuts the session riding the core', () {
    const document = '{"outbounds":[{"protocol":"freedom"}]}';

    FakeSshSession running() => FakeSshSession()
      ..containerFiles[xrayContainerPaths.config] = '{"old":true}'
      ..dropAfter('docker restart amnezia-xray', refusedReconnects: 2);

    Future<void> apply(FakeSshSession session) => applyXrayServerConfig(
      session,
      DockerContainer.xray,
      document,
      pacing: _quick,
    );

    test('comes back to a core that serves the new config', () async {
      final session = running();

      await apply(session);

      expect(session.reconnects, 1);
      expect(
        session.containerFiles[xrayContainerPaths.config],
        contains('"outboundTag":"verqis-tor"'),
      );
      expect(session.containerFiles, isNot(contains(xrayPreviousConfigPath)));
    });

    test('comes back to the old config the host put back', () async {
      final session = running()..xrayServes = [false, true];

      await expectLater(
        apply(session),
        throwsA(const ServerFailure(ServerFailureReason.xrayConfigRolledBack)),
      );
      expect(session.reconnects, 1);
      expect(session.containerFiles[xrayContainerPaths.config], '{"old":true}');
    });

    test('never takes what an earlier restart left for its own', () async {
      final session = running()
        ..xrayServes = [false]
        ..detachedLag = 2
        ..hostFiles[detachedOutputPath('xray-restart-amnezia-xray')] =
            'xray_restart=served\nverqis_detached=0123456789abcdef\n';

      await expectLater(
        apply(session),
        throwsA(const ServerFailure(ServerFailureReason.xrayNotServing)),
      );
    });
  });

  group('the services chosen for WARP', () {
    const route = WarpRoute(
      secretKey: '4zXogmz7hu+H+JQ1h86btbAoW/42lKpF33ilVlPU+Sw=',
      addresses: ['172.16.0.2/32', '2606:4700:110:8a36::1/128'],
      peerPublicKey: '7dZd+0trliY6wuRl/5PtRkiDmi68Zn/82e3VyZ6Sta0=',
      endpoint: '162.159.192.7:2408',
      reserved: [1, 2, 3],
      services: {CheckedService.chatGpt},
    );
    const document =
        '{"inbounds":[{"protocol":"vless","settings":{"clients":['
        '{"id":"a","email":"one"},{"id":"b","email":"two"}]}}],'
        '"outbounds":[{"protocol":"freedom"}]}';

    Future<Map<String, Object?>> written({
      WarpRoute? warp = route,
      String config = document,
    }) async {
      final session = FakeSshSession();
      if (warp != null) {
        session.containerFiles[warpPathsOf(DockerContainer.xray).route] = warp
            .encode();
      }
      await applyXrayServerConfig(session, DockerContainer.xray, config);
      return jsonDecode(session.containerFiles[xrayContainerPaths.config]!)
          as Map<String, Object?>;
    }

    List<Map<String, Object?>> listOf(Object? value) => [
      for (final entry in value! as List) entry as Map<String, Object?>,
    ];

    List<Map<String, Object?>> rulesOf(Map<String, Object?> document) =>
        listOf((document['routing']! as Map)['rules']);

    Map<String, int> marksOf(Map<String, Object?> document) => {
      for (final client in listOf(
        ((listOf(document['inbounds']).first)['settings']! as Map)['clients'],
      ))
        client['email']! as String: client['fwmark']! as int,
    };

    test(
      'each access reaches WARP by a hop that carries its own mark',
      () async {
        final document = await written();
        final outbounds = listOf(document['outbounds']);

        for (final MapEntry(key: email, value: mark) in marksOf(
          document,
        ).entries) {
          final rule = rulesOf(document).singleWhere(
            (rule) =>
                (rule['user'] as List?)?.contains(email) == true &&
                rule.containsKey('domain'),
          );
          expect(rule['domain'], contains('domain:chatgpt.com'));
          final hop = outbounds.singleWhere(
            (outbound) => outbound['tag'] == rule['outboundTag'],
          );
          expect(hop['protocol'], 'socks');
          expect(hop['settings'], {'address': '127.0.0.1', 'port': 9060});
          expect(hop['streamSettings'], {
            'sockopt': {'mark': mark},
          });
        }
      },
    );

    test('nothing but the hops reaches the WARP outbound', () async {
      final document = await written();

      final toWarp = rulesOf(document)
          .where((rule) => rule['outboundTag'] == xrayWarpOutboundTag);
      expect(toWarp.single, {
        'inboundTag': [xrayWarpInboundTag],
        'outboundTag': xrayWarpOutboundTag,
      });
      final inbound = listOf(document['inbounds'])
          .singleWhere((inbound) => inbound['tag'] == xrayWarpInboundTag);
      expect(inbound['listen'], '127.0.0.1');
      final hops = listOf(document['outbounds']).where(
        (outbound) =>
            (outbound['settings'] as Map?)?['port'] == xrayWarpSocksPort,
      );
      expect(
        hops.map(
          (hop) => ((hop['streamSettings']! as Map)['sockopt']! as Map)['mark'],
        ),
        unorderedEquals(marksOf(document).values),
      );
    });

    test('a refused access is refused through WARP as well', () async {
      final document = await written();
      final rules = rulesOf(document);
      final firstMarkRule = rules.indexWhere(
        (rule) => '${rule['outboundTag']}'.startsWith('mark-'),
      );

      for (final (index, rule) in rules.indexed) {
        if (rule['domain'] case final List<Object?> domains
            when domains.contains('domain:chatgpt.com')) {
          expect(index, lessThan(firstMarkRule));
          final email = (rule['user']! as List).single;
          final mark = marksOf(document)[email];
          expect(rule['outboundTag'], 'warp-mark-$mark');
        }
      }
      expect(
        (rules.first['domain'] as List?)?.single,
        'domain:onion',
        reason: '.onion still goes first',
      );
    });

    test('the core reaches WARP on its own stack, as WARP expects', () async {
      final warp = listOf((await written())['outbounds'])
          .singleWhere((outbound) => outbound['tag'] == xrayWarpOutboundTag);

      expect(warp['protocol'], 'wireguard');
      expect(warp['settings'], {
        'secretKey': route.secretKey,
        'address': route.addresses,
        'peers': [
          {'publicKey': route.peerPublicKey, 'endpoint': route.endpoint},
        ],
        'reserved': [1, 2, 3],
        'mtu': 1280,
        'noKernelTun': true,
      });
    });

    test(
      'the default stays the freedom outbound, the marks stay last',
      () async {
        final tags = [
          for (final outbound in listOf((await written())['outbounds']))
            '${outbound['tag'] ?? outbound['protocol']}',
        ];

        expect(tags.first, 'freedom');
        expect(
          tags.indexOf(xrayWarpOutboundTag),
          lessThan(tags.indexOf('mark-1000000000')),
        );
        expect(
          tags.lastIndexWhere((tag) => tag.startsWith('warp-mark-')),
          lessThan(tags.indexWhere((tag) => tag.startsWith('mark-'))),
        );
      },
    );

    test('names are read off the connections of the access', () async {
      final inbound = listOf((await written())['inbounds']).first;
      expect(inbound['sniffing'], {
        'enabled': true,
        'destOverride': ['http', 'tls', 'quic'],
        'routeOnly': true,
      });
    });

    test('a write without the route takes WARP away whole', () async {
      final routed = jsonEncode(await written());
      final document = await written(warp: null, config: routed);
      final text = jsonEncode(document);

      expect(text, isNot(contains('warp')));
      expect(listOf(document['inbounds']).first, isNot(contains('sniffing')));
      expect(isWarpRouted(routed), isTrue);
      expect(isWarpRouted(text), isFalse);
    });

    test(
      'a written server.json leaves the next write nothing to change',
      () async {
        final session = FakeSshSession()
          ..containerFiles[warpPathsOf(DockerContainer.xray).route] = route
              .encode();

        await applyXrayServerConfig(session, DockerContainer.xray, document);
        final once = session.containerFiles[xrayContainerPaths.config] ?? '';
        await applyXrayServerConfig(session, DockerContainer.xray, once);

        expect(session.containerFiles[xrayContainerPaths.config], once);
        expect(xrayRoutesUserMarks(once), isTrue);
        expect(withWarpRouted(once, route), once);
      },
    );

    test('a server.json rebuilt from the settings gets it back', () async {
      final session = FakeSshSession()
        ..containerFiles[warpPathsOf(DockerContainer.xray).route] = route
            .encode();
      await applyXrayServerConfig(session, DockerContainer.xray, document);
      final once = session.containerFiles[xrayContainerPaths.config] ?? '';

      await applyXrayServerConfig(session, DockerContainer.xray, document);

      expect(session.containerFiles[xrayContainerPaths.config], once);
    });
  });

  test(
    'a written server.json leaves the next write nothing to change',
    () async {
      const document =
          '{"inbounds":[{"settings":{"clients":[{"id":"a","email":"one"}]}},'
          '{"protocol":"masque","settings":{}},'
          '{"protocol":"vless","streamSettings":{"network":"xdrive"}}],'
          '"outbounds":[{"protocol":"freedom"}]}';
      final session = FakeSshSession()
        ..containerFiles[xrayContainerPaths.config] = '{}';

      await applyXrayServerConfig(session, DockerContainer.xray, document);
      final written = session.containerFiles[xrayContainerPaths.config] ?? '';
      await applyXrayServerConfig(session, DockerContainer.xray, written);

      expect(written, contains('"users":[{"email":"one","pass":"a"}]'));
      expect(written, contains('"clients":[{"id":"a","email":"one"}]'));
      expect(written, contains('"outboundTag":"$xrayOnionOutboundTag"'));
      expect(session.containerFiles[xrayContainerPaths.config], written);
      expect(xrayRoutesUserMarks(written), isTrue);
    },
  );

  group('the bans of the server', () {
    const document =
        '{"inbounds":[{"protocol":"vless","settings":{"clients":['
        '{"id":"a","email":"one"},{"id":"b","email":"two"}]}}],'
        '"outbounds":[{"protocol":"freedom"}]}';
    const route = WarpRoute(
      secretKey: 'secret',
      addresses: ['172.16.0.2/32'],
      peerPublicKey: 'peer',
      endpoint: '162.159.192.7:2408',
      reserved: [1, 2, 3],
      services: {CheckedService.chatGpt},
    );

    Future<String> written(
      Set<ExitBan> bans, {
      String config = document,
      WarpRoute? warp,
    }) async {
      final session = FakeSshSession()
        ..containerFiles[exitBanPathOf(DockerContainer.xray)] =
            encodeExitBanFile(bans);
      if (warp != null) {
        session.containerFiles[warpPathsOf(DockerContainer.xray).route] = warp
            .encode();
      }
      await applyXrayServerConfig(session, DockerContainer.xray, config);
      return session.containerFiles[xrayContainerPaths.config]!;
    }

    List<Map<String, Object?>> listOf(Object? value) => [
      for (final entry in value! as List) entry as Map<String, Object?>,
    ];

    List<Map<String, Object?>> rulesOf(String text) => listOf(
      ((jsonDecode(text) as Map<String, Object?>)['routing']! as Map)['rules'],
    );

    Map<String, Object?> firstInbound(String text) =>
        listOf((jsonDecode(text) as Map<String, Object?>)['inbounds']).first;

    test('go to a blackhole ahead of WARP and the marks', () async {
      final tags = [
        for (final rule in rulesOf(
          await written(const {ExitBan.mail, ExitBan.russia}, warp: route),
        ))
          rule['outboundTag'],
      ];

      expect(tags.take(4), [
        xrayOnionOutboundTag,
        xrayBanOutboundTag,
        xrayBanOutboundTag,
        xrayWarpOutboundTag,
      ]);
    });

    test('name the zones and the names under them', () async {
      final rules = rulesOf(await written(const {ExitBan.russia}));

      final rule = rules.singleWhere(
        (rule) => rule['outboundTag'] == xrayBanOutboundTag,
      );
      expect(rule['domain'], containsAll(['domain:ru', 'domain:xn--p1ai']));
    });

    test('have the names read off the connections', () async {
      final text = await written(const {ExitBan.vk});

      expect(firstInbound(text)['sniffing'], containsPair('routeOnly', true));
    });

    test('read no names for the mail port alone', () async {
      final text = await written(const {ExitBan.mail});

      expect(firstInbound(text), isNot(contains('sniffing')));
    });

    for (final warp in [null, route]) {
      test('stay as written with ${warp == null ? 'no' : 'a'} WARP exit, '
          'whichever half is laid again', () async {
        const bans = {ExitBan.mail, ExitBan.vk};
        final text = await written(bans, warp: warp);

        expect(withExitBans(text, bans), text);
        expect(withWarpRouted(text, warp), text);
        expect(xrayRoutesUserMarks(text), isTrue);
        expect(await written(bans, config: text, warp: warp), text);
      });
    }

    test('leave nothing behind', () async {
      final banned = await written(const {ExitBan.mail, ExitBan.russia});

      expect(await written(const {}, config: banned), await written(const {}));
    });

    test('leave the names readable to WARP', () async {
      final banned = await written(const {ExitBan.russia}, warp: route);

      final text = await written(const {}, config: banned, warp: route);

      expect(text, isNot(contains(xrayBanOutboundTag)));
      expect(firstInbound(text), contains('sniffing'));
    });
  });
}

const DetachedPacing _quick = DetachedPacing(poll: Duration(milliseconds: 1));

Object? _opensslSkip() {
  try {
    return Process.runSync('openssl', ['version']).exitCode == 0
        ? null
        : 'no openssl on this machine';
  } on ProcessException {
    return 'no openssl on this machine';
  }
}
