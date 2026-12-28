import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/container_defaults.dart';
import 'package:verqis_client/data/install/container_scan.dart';
import 'package:verqis_client/data/install/install_output.dart';
import 'package:verqis_client/data/install/install_step.dart';
import 'package:verqis_client/data/install/server_installer.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/platform/system_name.dart';
import 'package:verqis_client/data/ssh/access_key.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/data/ssh/host_checks.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

const ServerCredentials _root = ServerCredentials(
  userName: 'root',
  secretData: 'secret',
);

/// What only `install_docker.sh` says, so the fake answers that script by it.
const String _installsDocker = 'Container runtime service not running';

const String _serverPublicKey = 'c2VydmVyUHVibGljS2V5MDAwMDAwMDAwMDAwMDAwMD0=';
const String _presharedKey = 'cHJlc2hhcmVkS2V5MDAwMDAwMDAwMDAwMDAwMDAwMDA9';

const String _installedAwgConfig = '''
[Interface]
PrivateKey = c2VydmVyUHJpdmF0ZUtleTAwMDAwMDAwMDAwMDAwMD0=
Address = 10.8.1.0/24
ListenPort = 55424
Jc = 4
Jmin = 10
Jmax = 50
S1 = 77
S2 = 120
H1 = 1
H2 = 2
H3 = 3
H4 = 4
''';

FakeSshSession _fakeServer({bool tunDevice = true}) {
  final session = FakeSshSession();
  // An OpenVZ container cannot raise an interface.
  session.answer(
    'modprobe tun',
    stdout: tunDevice ? 'tun=yes\nvirt=kvm\n' : 'tun=no\nvirt=openvz\n',
  );
  session.containerFiles['/opt/amnezia/awg/wireguard_server_public_key.key'] =
      _serverPublicKey;
  session.containerFiles['/opt/amnezia/awg/wireguard_psk.key'] = _presharedKey;
  session.containerFiles['/opt/amnezia/wireguard/wireguard_server_public_key.key'] =
      _serverPublicKey;
  session.containerFiles['/opt/amnezia/wireguard/wireguard_psk.key'] =
      _presharedKey;
  return session;
}

ServerInstaller _installer(FakeSshSession session) =>
    ServerInstaller(session, retryDelay: Duration.zero);

Future<List<InstallProgress>> _run(Stream<InstallProgress> events) =>
    events.toList();

List<InstallStep> _stepsOf(List<InstallProgress> events) => [
  for (final event in events)
    if (event case InstallRunning(:final step)) step,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('installing a container', () {
    test('walks every step of the pipeline in order', () async {
      final session = _fakeServer();

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      expect(_stepsOf(events), installPlanFor(DockerContainer.awg2));
      expect(events.last, isA<InstallSucceeded>());
    });

    test('a patch applied again gets the settings it kept', () async {
      final session = _fakeServer();
      final patch = _SettingsPatch();
      const range = <String, Object?>{'from': 20000, 'to': 20100};

      final events = await _run(
        ServerInstaller(
          session,
          retryDelay: Duration.zero,
          patches: ServerPatchRegistry([patch]),
        ).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
          requestedPatches: const {ServerPatchId.portRange},
          patchSettings: const {ServerPatchId.portRange: range},
        ),
      );

      expect(patch.given, [range]);
      expect(
        (events.last as InstallSucceeded)
            .server
            .defaultContainer
            ?.patches[ServerPatchId.portRange],
        range,
      );
    });

    test('ends with a server that can raise a tunnel', () async {
      final session = _fakeServer();

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      final server = (events.last as InstallSucceeded).server;
      expect(server.hostName, '203.0.113.10');
      expect(server.name, '203.0.113.10');
      expect(server.defaultContainerName, 'amnezia-awg2');
      expect(server.credentials?.userName, 'root');
      expect(server.defaultContainer!.isConnectable, isTrue);
    });

    test('builds, runs and starts the container on the server', () async {
      final session = _fakeServer();

      await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      final everything = [...session.commands, ...session.scripts].join('\n');
      expect(everything, contains('docker build'));
      expect(everything, contains('docker run'));
      expect(everything, contains('amnezia-dns-net'));
      expect(everything, contains('net.ipv4.ip_forward=1'));
      expect(
        session.uploadedFiles.keys,
        contains('/opt/amnezia/amnezia-awg2/Dockerfile'),
      );
      expect(
        session.containerUploads.map((upload) => upload.path),
        contains('/opt/amnezia/start.sh'),
      );
      expect(session.commands.join('\n'), isNot(contains('docker volume')));
    });

    test('a fresh XRay starts without the keys of an earlier one', () async {
      final session = _fakeServer();

      await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.xray,
          serverConfig: await newContainerConfig(DockerContainer.xray),
        ),
      );

      expect(
        session.commands,
        contains(contains('docker volume rm -f amnezia-xray-data')),
      );
    });

    test(
      'a rebuild in place leaves the volume the kept XRay still uses',
      () async {
        final session = _fakeServer();

        await _run(
          _installer(session).installServer(
            hostName: '203.0.113.10',
            credentials: _root,
            container: DockerContainer.xray,
            serverConfig: await newContainerConfig(DockerContainer.xray),
            keepDataVolume: true,
          ),
        );

        expect(
          session.commands.join('\n'),
          isNot(contains('docker volume rm')),
        );
      },
    );
  });

  group('what the server prints', () {
    test('the build is heard and the keys are not', () async {
      final session = _fakeServer()
        ..answer('docker build', stdout: 'Step 1/9 : FROM alpine\n')
        ..answer('genkey', stdout: 'PrivateKey = c2VjcmV0\n');
      final output = InstallOutput();
      addTearDown(output.dispose);
      final heard = <String>[];
      output.lines.addListener(
        () => heard.addAll(output.lines.value.map((line) => line.text)),
      );

      await _run(
        ServerInstaller(
          session,
          retryDelay: Duration.zero,
          output: output,
        ).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      expect(heard, contains('Step 1/9 : FROM alpine'));
      expect(heard.join('\n'), isNot(contains('c2VjcmV0')));
    });
  });

  group('a step that fails', () {
    test('names itself and stops the pipeline', () async {
      final session = _fakeServer()
        ..answer(_installsDocker, stdout: 'sh: 1: docker: not found\n');

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      expect(events.last, isA<InstallFailed>());
      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.installDocker);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.dockerMissing),
      );
      expect(_stepsOf(events), isNot(contains(InstallStep.buildContainer)));
    });

    test('a build that fails in words nobody knows stops there', () async {
      final session = _fakeServer()
        ..answer(
          'docker build',
          stderr: 'Head "https://registry-1.docker.io/": TLS handshake timeout',
          exitCode: 1,
        );

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.buildContainer);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.dockerFailed),
      );
    });

    test('a build that fails gives its memory back and stops there', () async {
      final session = _fakeServer()
        ..answer('docker build', stdout: 'ERROR: failed to solve: exit 1');

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      expect(events.last, isA<InstallFailed>());
      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.buildContainer);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.dockerFailed),
      );
      final built = session.scripts.indexWhere(
        (script) => script.contains('docker build'),
      );
      final released = session.scripts.indexWhere(
        (script) => script.contains('swapoff /verqis-build.swap'),
      );
      expect(released, greaterThan(built));
      expect(_stepsOf(events), isNot(contains(InstallStep.runContainer)));
    });

    test('a machine without a TUN device is refused before Docker', () async {
      final session = _fakeServer(tunDevice: false);

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.checkServer);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.tunDeviceMissing),
      );
      expect(
        [...session.commands, ...session.scripts].join('\n'),
        isNot(contains(_installsDocker)),
      );
    });

    test(
      'an ARM server is refused before Docker for legacy AmneziaWG',
      () async {
        final session = _fakeServer()..answer('uname -m', stdout: 'aarch64\n');

        final events = await _run(
          _installer(session).installServer(
            hostName: '203.0.113.10',
            credentials: _root,
            container: DockerContainer.awg,
            serverConfig: await newContainerConfig(DockerContainer.awg),
          ),
        );

        final failed = events.last as InstallFailed;
        expect(failed.step, InstallStep.checkServer);
        expect(
          failed.failure,
          const ServerFailure(ServerFailureReason.imageArchitecture),
        );
        expect(
          [...session.commands, ...session.scripts].join('\n'),
          isNot(contains(_installsDocker)),
        );
      },
    );

    for (final machine in ['aarch64', 'x86_64']) {
      test('a $machine server compiles AmneziaWG with the patch', () async {
        final session = _fakeServer()..answer('uname -m', stdout: '$machine\n');

        await _run(
          _installer(session).installServer(
            hostName: '203.0.113.10',
            credentials: _root,
            container: DockerContainer.awg2,
            serverConfig: await newContainerConfig(DockerContainer.awg2),
          ),
        );

        final dockerfile = utf8.decode(
          session.uploadedFiles['/opt/amnezia/amnezia-awg2/Dockerfile']!,
        );
        expect(dockerfile, isNot(contains('FROM docker.io/amneziavpn')));
        expect(
          utf8.decode(
            session
                .uploadedFiles['/opt/amnezia/amnezia-awg2/src/device/receive.go']!,
          ),
          contains('Verqis'),
        );
        expect(
          session.commands,
          contains(contains(' /opt/amnezia/amnezia-awg2/src/device ')),
        );
        expect(session.scripts.join('\n'), contains('swapon'));
      });
    }

    test('XRay is not asked about a TUN device at all', () async {
      final session = _fakeServer(tunDevice: false);

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.xray,
          serverConfig: await newContainerConfig(DockerContainer.xray),
        ),
      );

      expect(session.commands.join('\n'), isNot(contains('modprobe tun')));
      expect(
        events.whereType<InstallFailed>().map((event) => event.failure),
        isNot(
          contains(const ServerFailure(ServerFailureReason.tunDeviceMissing)),
        ),
      );
    });

    test('a taken port stops before anything is built', () async {
      final session = _fakeServer()
        ..answer('lsof', stdout: 'sshd 700 root 3u IPv4 UDP *:55424\n');

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.checkPort);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.portInUse),
      );
      expect(
        [...session.commands, ...session.scripts].join('\n'),
        isNot(contains('docker build')),
      );
    });

    test(
      'XRay is checked on TCP, so AmneziaWG on 443/udp is no obstacle',
      () async {
        Future<List<InstallProgress>> installBeside(String listening) async {
          final session = _fakeServer()..answer('lsof', stdout: listening);
          return _run(
            _installer(session).installServer(
              hostName: '203.0.113.10',
              credentials: _root,
              container: DockerContainer.xray,
              serverConfig: await newContainerConfig(DockerContainer.xray),
            ),
          );
        }

        final beside = await installBeside(
          'docker-pr 900 root 4u IPv4 UDP *:443\n',
        );
        expect(_stepsOf(beside), contains(InstallStep.prepareHost));
        expect(
          beside.whereType<InstallFailed>().map((event) => event.failure),
          isNot(contains(const ServerFailure(ServerFailureReason.portInUse))),
        );

        final taken = await installBeside(
          'nginx 800 root 6u IPv4 TCP *:443 (LISTEN)\n',
        );
        final failed = taken.last as InstallFailed;
        expect(failed.step, InstallStep.checkPort);
        expect(
          failed.failure,
          const ServerFailure(ServerFailureReason.portInUse),
        );
      },
    );

    test('an account without sudo stops at the first step', () async {
      final session = _fakeServer()..answer('groups', stdout: 'user : user\n');

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: const ServerCredentials(
            userName: 'user',
            secretData: 'secret',
          ),
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.checkAccess);
      expect(failed.failure, const SshFailure(SshFailureReason.sudoRequired));
    });

    test('a broken connection carries the step it broke on', () async {
      final session = _fakeServer()
        ..failWith(
          'docker build',
          const SshFailure(SshFailureReason.unreachable),
        );

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.buildContainer);
      expect(failed.failure, const SshFailure(SshFailureReason.unreachable));
    });

    test('a container that stopped is asked what it said', () async {
      final session = _fakeServer()
        ..answer(
          'awg genkey',
          stderr:
              'Error response from daemon: Container amnezia-awg2 '
              'is not running\n',
        );

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.configureContainer);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.containerMissing),
      );
      expect(
        session.commands,
        contains(startsWith('sudo docker logs --tail 50 amnezia-awg2')),
      );
    });
  });

  group('a busy package manager', () {
    test('is waited out rather than reported', () async {
      final session = _fakeServer()
        ..answerEach(packageManagerFreeMarker, [
          'SERVER_BUSY\n',
          'SERVER_BUSY\n',
          'SERVER_FREE\n',
        ]);

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      expect(
        events.whereType<InstallRunning>().where((event) => event.isServerBusy),
        hasLength(2),
      );
      expect(events.last, isA<InstallSucceeded>());
    });

    test('gives up once the attempts run out', () async {
      final session = _fakeServer()
        ..answer(packageManagerFreeMarker, stdout: 'SERVER_BUSY\n');

      final events = await _run(
        ServerInstaller(
          session,
          retryDelay: Duration.zero,
          packageManagerAttempts: 3,
        ).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.checkServer);
      expect(
        failed.failure,
        const SshFailure(SshFailureReason.packageManagerBusy),
      );
    });

    test('a cancel does not sit out the pause between attempts', () async {
      final session = _fakeServer()
        ..answer(packageManagerFreeMarker, stdout: 'SERVER_BUSY\n');
      final installer = ServerInstaller(
        session,
        retryDelay: const Duration(days: 1),
      );
      final events = <InstallProgress>[];

      await for (final event in installer.installServer(
        hostName: '203.0.113.10',
        credentials: _root,
        container: DockerContainer.awg2,
        serverConfig: await newContainerConfig(DockerContainer.awg2),
      )) {
        events.add(event);
        if (event case InstallRunning(isServerBusy: true)) installer.cancel();
      }

      expect(events.last, isA<InstallCancelled>());
    });
  });

  test('the runtime is told to bring containers back after a reboot', () async {
    final session = _fakeServer();

    await _run(
      _installer(session).installServer(
        hostName: '203.0.113.10',
        credentials: _root,
        container: DockerContainer.awg2,
        serverConfig: await newContainerConfig(DockerContainer.awg2),
      ),
    );

    expect(session.commands, contains(podmanRestartCommand));
  });

  group('a NixOS machine', () {
    FakeSshSession nixos({required bool docker}) => _fakeServer()
      ..answer('/etc/os-release', stdout: 'host=nixos\n')
      ..answer('docker info', stdout: docker ? 'docker=up\n' : 'docker=down\n')
      ..answer(packageManagerFreeMarker, stdout: 'SERVER_BUSY\n');

    test('waits for no package manager and installs no Docker', () async {
      final session = nixos(docker: true);

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      expect(events.last, isA<InstallSucceeded>());
      final sent = [...session.commands, ...session.scripts].join('\n');
      expect(sent, isNot(contains(packageManagerFreeMarker)));
      expect(sent, isNot(contains(_installsDocker)));
    });

    test('Docker the system does not declare stops at its step', () async {
      final session = nixos(docker: false);

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.installDocker);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.dockerNotDeclared),
      );
    });
  });

  group('a FreeBSD machine', () {
    FakeSshSession freeBsd({
      String packages = 'tools=installed\nkmod=loaded\n',
      String host = 'release=14.3-RELEASE\nmachine=amd64\npf=none\n',
    }) => _fakeServer()
      ..system = HostSystem.freeBsd
      ..answer('amnezia-kmod amnezia-tools', stdout: packages)
      ..answer('freebsd-version', stdout: host);

    Future<List<InstallProgress>> install(
      FakeSshSession session, {
      DockerContainer container = DockerContainer.awg2,
    }) async => _run(
      _installer(session).installServer(
        hostName: '203.0.113.10',
        credentials: _root,
        container: container,
        serverConfig: await newContainerConfig(container),
      ),
    );

    test('walks its own plan and never asks for Docker', () async {
      final session = freeBsd();

      final events = await install(session);

      expect(events.last, isA<InstallSucceeded>());
      expect(
        _stepsOf(events).toSet().toList(),
        freeBsdInstallPlan(withAccessKey: false),
      );
      final sent = [...session.commands, ...session.scripts].join('\n');
      expect(sent, isNot(contains('docker')));
      expect(sent, contains('pfctl -a amnezia/awg'));
      expect(sent, contains('awg-quick up /opt/amnezia/awg/awg0.conf'));
    });

    test(
      'a protocol other than AmneziaWG is refused before anything',
      () async {
        final session = freeBsd();

        final events = await install(session, container: DockerContainer.xray);

        final failed = events.last as InstallFailed;
        expect(failed.step, InstallStep.checkServer);
        expect(
          failed.failure,
          const ServerFailure(ServerFailureReason.needsDocker),
        );
        expect(session.scripts.join('\n'), isNot(contains('pkg install')));
      },
    );

    test('someone else\'s pf.conf stops the install before pkg', () async {
      final session = freeBsd(host: 'release=14.3-RELEASE\npf=foreign\n');

      final events = await install(session);

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.checkServer);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.pfConfigForeign),
      );
      expect(session.scripts.join('\n'), isNot(contains('pkg install')));
    });

    test('a transport junk the module cannot fit stops before pkg', () async {
      final session = freeBsd();
      final defaults = await newContainerConfig(DockerContainer.awg2);

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: AwgProtocolConfig(
            server: {
              ...defaults.server,
              ConfigKeys.transportPacketJunkSize: '200',
            },
            client: const {},
          ),
        ),
      );

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.checkServer);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.freeBsdTransportJunkTooLarge),
      );
      expect(session.scripts.join('\n'), isNot(contains('pkg install')));
    });

    test('a release pkg has nothing for is named at the packages', () async {
      final session = freeBsd(
        packages:
            'pkg: No packages available to install matching '
            "'amnezia-kmod' have been found in the repositories\n",
      );

      final events = await install(session);

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.installPackages);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.freeBsdPackagesMissing),
      );
    });

    test('a host that already runs it is only asked for a client', () async {
      final session = freeBsd()
        ..answer(
          freeBsdScanCommand,
          stdout: 'amnezia-awg2\tUp\t0.0.0.0:55424->55424/udp\n',
        );
      session.containerFiles['/opt/amnezia/awg/awg0.conf'] =
          _installedAwgConfig;

      final events = await install(session);

      expect(_stepsOf(events).toSet().toList(), clientOnlyPlan);
      expect(events.last, isA<InstallSucceeded>());
      expect(session.scripts.join('\n'), isNot(contains('pkg install')));
    });
  });

  test('a system that is neither Linux nor FreeBSD is refused', () async {
    final session = _fakeServer()..system = HostSystem.unsupported;

    final events = await _run(
      _installer(session).installServer(
        hostName: '203.0.113.10',
        credentials: _root,
        container: DockerContainer.awg2,
        serverConfig: await newContainerConfig(DockerContainer.awg2),
      ),
    );

    final failed = events.last as InstallFailed;
    expect(failed.step, InstallStep.checkServer);
    expect(
      failed.failure,
      const ServerFailure(ServerFailureReason.unsupportedSystem),
    );
  });

  group('cancellation', () {
    test('stops at the boundary of the running step', () async {
      final session = _fakeServer();
      final installer = _installer(session);
      final events = <InstallProgress>[];

      await for (final event in installer.installServer(
        hostName: '203.0.113.10',
        credentials: _root,
        container: DockerContainer.awg2,
        serverConfig: await newContainerConfig(DockerContainer.awg2),
      )) {
        events.add(event);
        if (events.length == 1) installer.cancel();
      }

      expect(events.last, isA<InstallCancelled>());
      expect(_stepsOf(events), [InstallStep.checkAccess]);
      expect(
        [...session.commands, ...session.scripts].join('\n'),
        isNot(contains('docker build')),
      );
    });
  });

  group('a container left over from an attempt that did not finish', () {
    test('is installed rather than issued for', () async {
      final session = _fakeServer()
        ..answer(
          'docker ps',
          stdout: 'amnezia-awg2 0.0.0.0:55424->55424/udp\n',
        );

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      expect(_stepsOf(events), installPlanFor(DockerContainer.awg2));
      expect(events.last, isA<InstallSucceeded>());
      expect(
        [...session.commands, ...session.scripts].join('\n'),
        contains('docker build'),
      );
    });

    test('does not make its own port a taken one', () async {
      final session = _fakeServer()
        ..answer('docker ps', stdout: 'amnezia-awg2 0.0.0.0:55424->55424/udp\n')
        ..answer('lsof', stdout: 'docker-pr 812 root 4u IPv4 UDP *:55424\n');

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      expect(events.last, isA<InstallSucceeded>());
    });
  });

  group('a server that already runs the container', () {
    test('is not reinstalled, only asked for another client', () async {
      final session = _fakeServer()
        ..answer(
          'docker ps',
          stdout: 'amnezia-awg2 0.0.0.0:55424->55424/udp\n',
        );
      session.containerFiles['/opt/amnezia/awg/awg0.conf'] =
          _installedAwgConfig;

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      expect(_stepsOf(events), clientOnlyPlan);
      expect(events.last, isA<InstallSucceeded>());
      expect(
        [...session.commands, ...session.scripts].join('\n'),
        isNot(contains('docker build')),
      );
    });

    test(
      'takes the obfuscation parameters from the server, not from itself',
      () async {
        final session = _fakeServer()
          ..answer(
            'docker ps',
            stdout: 'amnezia-awg2 0.0.0.0:55424->55424/udp\n',
          );
        session.containerFiles['/opt/amnezia/awg/awg0.conf'] =
            _installedAwgConfig;

        final events = await _run(
          _installer(session).installServer(
            hostName: '203.0.113.10',
            credentials: _root,
            container: DockerContainer.awg2,
            serverConfig: await newContainerConfig(DockerContainer.awg2),
          ),
        );

        final config = (events.last as InstallSucceeded)
            .server
            .defaultContainer!
            .protocolConfig;
        expect(config.client['Jc'], '4');
        expect(config.client['S1'], '77');
        expect(config.client['HeaderProtectionKey'], isNull);
      },
    );

    test('the other WireGuard container on the host is issued too', () async {
      final session = _fakeServer()
        ..answer(
          'docker ps',
          stdout:
              'amnezia-awg2 0.0.0.0:55424->55424/udp\n'
              'amnezia-wireguard 0.0.0.0:51820->51820/udp\n',
        );
      session.containerFiles['/opt/amnezia/awg/awg0.conf'] =
          _installedAwgConfig;
      session.containerFiles['/opt/amnezia/wireguard/wg0.conf'] =
          '[Interface]\nAddress = 10.8.1.0/24\nListenPort = 51820\n';

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      final server = (events.last as InstallSucceeded).server;
      expect(server.containers.map((container) => container.containerName), [
        'amnezia-awg2',
        'amnezia-wireguard',
      ]);
      expect(server.containers.every((entry) => entry.isConnectable), isTrue);
    });

    test(
      'one the application already holds an access for is left alone',
      () async {
        final session = _fakeServer()
          ..answer(
            'docker ps',
            stdout:
                'amnezia-awg2 0.0.0.0:55424->55424/udp\n'
                'amnezia-wireguard 0.0.0.0:51820->51820/udp\n',
          );
        session.containerFiles['/opt/amnezia/awg/awg0.conf'] =
            _installedAwgConfig;
        session.containerFiles['/opt/amnezia/wireguard/wg0.conf'] =
            '[Interface]\nAddress = 10.8.1.0/24\nListenPort = 51820\n';

        final events = await _run(
          _installer(session).installServer(
            hostName: '203.0.113.10',
            credentials: _root,
            container: DockerContainer.awg2,
            serverConfig: await newContainerConfig(DockerContainer.awg2),
            alreadyIssued: const {DockerContainer.wireGuard},
          ),
        );

        final server = (events.last as InstallSucceeded).server;
        expect(server.containers.map((container) => container.containerName), [
          'amnezia-awg2',
        ]);
        expect(
          session.containerUploads.map((upload) => upload.path),
          isNot(contains('/opt/amnezia/wireguard/wg0.conf')),
        );
      },
    );
  });

  group('what an install writes down', () {
    test('the access it issues reaches the table of the container', () async {
      final session = _fakeServer();

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      final issued = (events.last as InstallSucceeded).server.defaultContainer!;
      final table = session.containerFiles['/opt/amnezia/awg/clientsTable'];
      expect(table, isNotNull);
      expect(table, contains(clientIdOf(issued.protocolConfig)!));
    });

    test('the access it keeps for itself is named after this system', () async {
      final session = _fakeServer();

      await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      expect(
        session.containerFiles['/opt/amnezia/awg/clientsTable'],
        contains('Admin [${systemName()}]'),
      );
    });
  });

  group('completing an imported server', () {
    Server importedServer() => const Server(
      id: 'imported',
      name: 'Shared server',
      hostName: '203.0.113.10',
      containers: [
        ContainerConfig(
          containerName: 'amnezia-awg2',
          protocolConfig: AwgProtocolConfig(server: {}, client: {}),
        ),
      ],
      defaultContainerName: 'amnezia-awg2',
      credentials: _root,
    );

    test('fills in the client half without touching the container', () async {
      final session = _fakeServer()
        ..answer(
          'docker ps',
          stdout: 'amnezia-awg2 0.0.0.0:55424->55424/udp\n',
        );
      session.containerFiles['/opt/amnezia/awg/awg0.conf'] =
          _installedAwgConfig;

      final events = await _run(
        _installer(session)
            .completeServer(importedServer(), DockerContainer.awg2),
      );

      expect(_stepsOf(events), clientOnlyPlan);
      final server = (events.last as InstallSucceeded).server;
      expect(server.id, 'imported');
      expect(server.name, 'Shared server');
      expect(server.defaultContainer!.isConnectable, isTrue);
    });

    test('only that container is made anew, in its place', () async {
      final session = _fakeServer()
        ..answer(
          'docker ps',
          stdout: 'amnezia-awg2 0.0.0.0:55424->55424/udp\n',
        );
      session.containerFiles['/opt/amnezia/awg/awg0.conf'] =
          _installedAwgConfig;
      const xray = ContainerConfig(
        containerName: 'amnezia-xray',
        protocolConfig: AwgProtocolConfig(server: {}, client: {}),
      );
      final imported = importedServer();
      final held = imported.containers.single.copyWith(
        tunnelSubnets: ['10.8.1.0/24'],
      );

      final events = await _run(
        _installer(session).completeServer(
          imported.copyWith(containers: [held, xray]),
          DockerContainer.awg2,
        ),
      );

      final server = (events.last as InstallSucceeded).server;
      expect(server.containers.map((entry) => entry.containerName), [
        'amnezia-awg2',
        'amnezia-xray',
      ]);
      expect(server.containers.first.tunnelSubnets, isEmpty);
      expect(server.containers.last, same(xray));
    });

    test('a container that is gone is said to be gone', () async {
      final session = _fakeServer()..answer('docker ps', stdout: '');

      final events = await _run(
        _installer(session)
            .completeServer(importedServer(), DockerContainer.awg2),
      );

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.checkServer);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.containerMissing),
      );
    });
  });

  group('installing a second entrance beside the first', () {
    const String firstPublicKey =
        'Zmlyc3RTZXJ2ZXJQdWJsaWNLZXkwMDAwMDAwMDAwMDA9';
    const String firstPresharedKey =
        'Zmlyc3RQcmVzaGFyZWRLZXkwMDAwMDAwMDAwMDAwMDA9';

    /// A first entrance installed and the second's keys already generated.
    FakeSshSession serverWithFirstEntrance() {
      final session = _fakeServer();
      session.containerFiles['/opt/amnezia/awg/wireguard_server_public_key.key'] =
          firstPublicKey;
      session.containerFiles['/opt/amnezia/awg/wireguard_psk.key'] =
          firstPresharedKey;
      session.containerFiles['/opt/amnezia/awg/awg0.conf'] =
          _installedAwgConfig;
      session.containerFiles['/opt/amnezia/awg/clientsTable'] =
          '[{"clientId":"first","userData":{"clientName":"Client 1"}}]';
      session.containerFiles['/opt/amnezia/awg-alt/wireguard_server_public_key.key'] =
          _serverPublicKey;
      session.containerFiles['/opt/amnezia/awg-alt/wireguard_psk.key'] =
          _presharedKey;
      return session;
    }

    Future<ProtocolConfig> secondEntranceConfig() async => containerConfigOf(
      DockerContainer.awgAlt,
      (await newContainerParameters(DockerContainer.awgAlt, port: '55425'))
        ..[ConfigKeys.subnetAddress] = '10.8.2.0',
    );

    test('writes nothing into the directory of the first', () async {
      final session = serverWithFirstEntrance();

      await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awgAlt,
          serverConfig: await secondEntranceConfig(),
        ),
      );

      final written = [
        ...session.containerUploads.map((upload) => upload.path),
        ...session.uploadedFiles.keys,
      ];
      expect(
        written.where((path) => path.startsWith('/opt/amnezia/awg/')),
        isEmpty,
      );
    });

    test('leaves the keys and the table of the first as they were', () async {
      final session = serverWithFirstEntrance();

      await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awgAlt,
          serverConfig: await secondEntranceConfig(),
        ),
      );

      expect(
        session
            .containerFiles['/opt/amnezia/awg/wireguard_server_public_key.key'],
        firstPublicKey,
      );
      expect(
        session.containerFiles['/opt/amnezia/awg/wireguard_psk.key'],
        firstPresharedKey,
      );
      expect(
        session.containerFiles['/opt/amnezia/awg/awg0.conf'],
        _installedAwgConfig,
      );
      expect(
        session.containerFiles['/opt/amnezia/awg/clientsTable'],
        contains('Client 1'),
      );
    });

    test('keeps its own peers, its own table and its own subnet', () async {
      final session = serverWithFirstEntrance();

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awgAlt,
          serverConfig: await secondEntranceConfig(),
        ),
      );

      expect(
        session.containerFiles['/opt/amnezia/awg-alt/awg1.conf'],
        contains('[Peer]'),
      );
      expect(
        session.containerFiles['/opt/amnezia/awg-alt/clientsTable'],
        isNotNull,
      );

      final server = (events.last as InstallSucceeded).server;
      final issued = server.containers
          .firstWhere((entry) => entry.containerName == 'verqis-awg-alt')
          .protocolConfig;
      expect(
        readString(issued.client, ConfigKeys.clientIp),
        startsWith('10.8.2.'),
      );
    });

    test('is built and run under a name of its own', () async {
      final session = serverWithFirstEntrance();

      await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awgAlt,
          serverConfig: await secondEntranceConfig(),
        ),
      );

      final everything = [...session.commands, ...session.scripts].join('\n');
      expect(everything, contains('--name verqis-awg-alt'));
      expect(everything, contains('-p 55425:55425/udp'));
      expect(
        session.uploadedFiles.keys,
        contains('/opt/amnezia/verqis-awg-alt/Dockerfile'),
      );
    });

    test('does not reissue on the entrance already held', () async {
      final session = serverWithFirstEntrance()
        ..answer(
          'docker ps',
          stdout:
              'amnezia-awg2\tUp 3 hours\t0.0.0.0:55424->55424/udp\n'
              'verqis-awg-alt\tUp 2 hours\t0.0.0.0:55425->55425/udp\n',
        );

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awgAlt,
          serverConfig: await secondEntranceConfig(),
          alreadyIssued: const {DockerContainer.awg2},
        ),
      );

      final server = (events.last as InstallSucceeded).server;
      expect(server.containers.map((entry) => entry.containerName), [
        'verqis-awg-alt',
      ]);
    });
  });

  group('issuing an access key on the way in', () {
    test('the step is left out of a run that was not asked for one', () async {
      final session = _fakeServer();

      final events = await _run(
        _installer(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
        ),
      );

      expect(_stepsOf(events), isNot(contains(InstallStep.issueAccessKey)));
    });

    test('a key that proves itself replaces the password', () async {
      final session = _fakeServer();

      final events = await _run(
        _withKey(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
          issueAccessKey: true,
        ),
      );

      expect(_stepsOf(events), contains(InstallStep.issueAccessKey));
      final succeeded = events.last as InstallSucceeded;
      expect(succeeded.accessKeyFailure, isNull);
      expect(succeeded.server.accessKey, startsWith('ssh-ed25519 '));
      expect(succeeded.server.accessKey, contains(accessKeyCommentPrefix));
      expect(
        succeeded.server.credentials?.secretData,
        contains('OPENSSH PRIVATE KEY'),
      );
    });

    test('a machine that refuses the key keeps the password', () async {
      final session = _fakeServer()
        ..answer(
          'authorized_keys',
          stderr: 'Read-only file system',
          exitCode: 1,
        );

      final events = await _run(
        _withKey(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
          issueAccessKey: true,
        ),
      );

      final succeeded = events.last as InstallSucceeded;
      expect(
        succeeded.accessKeyFailure,
        const SshFailure(SshFailureReason.accessKeyRefused),
      );
      expect(succeeded.server.accessKey, isNull);
      expect(succeeded.server.credentials, _root);
    });

    test(
      'a machine already reached by a key is not given a second one',
      () async {
        final session = _fakeServer();

        final events = await _run(
          _withKey(session).installServer(
            hostName: '203.0.113.10',
            credentials: const ServerCredentials(
              userName: 'root',
              secretData: _somePrivateKey,
            ),
            container: DockerContainer.awg2,
            serverConfig: await newContainerConfig(DockerContainer.awg2),
            issueAccessKey: true,
          ),
        );

        expect(_stepsOf(events), isNot(contains(InstallStep.issueAccessKey)));
        expect(session.commands.join('\n'), isNot(contains('authorized_keys')));
      },
    );

    test('a server that already runs the container is still keyed', () async {
      final session = _fakeServer()
        ..answer(
          'docker ps',
          stdout: 'amnezia-awg2 0.0.0.0:55424->55424/udp\n',
        );
      session.containerFiles['/opt/amnezia/awg/awg0.conf'] =
          _installedAwgConfig;

      final events = await _run(
        _withKey(session).installServer(
          hostName: '203.0.113.10',
          credentials: _root,
          container: DockerContainer.awg2,
          serverConfig: await newContainerConfig(DockerContainer.awg2),
          issueAccessKey: true,
        ),
      );

      expect(_stepsOf(events), clientOnlyPlanWith(accessKey: true));
      final succeeded = events.last as InstallSucceeded;
      expect(succeeded.server.accessKey, startsWith('ssh-ed25519 '));
      expect(
        [...session.commands, ...session.scripts].join('\n'),
        isNot(contains('docker build')),
      );
    });

    test(
      'a pipeline with no second session to open leaves the step out',
      () async {
        final session = _fakeServer();

        final events = await _run(
          _installer(session).installServer(
            hostName: '203.0.113.10',
            credentials: _root,
            container: DockerContainer.awg2,
            serverConfig: await newContainerConfig(DockerContainer.awg2),
            issueAccessKey: true,
          ),
        );

        expect(_stepsOf(events), isNot(contains(InstallStep.issueAccessKey)));
      },
    );
  });

  group('adding a server as it stands', () {
    test('every protocol on it is issued for and nothing is built', () async {
      final session = _fakeServer()
        ..answer(
          'docker ps',
          stdout:
              'amnezia-wireguard 0.0.0.0:51820->51820/udp\n'
              'amnezia-awg2 0.0.0.0:55424->55424/udp\n',
        );
      session.containerFiles['/opt/amnezia/awg/awg0.conf'] =
          _installedAwgConfig;
      session.containerFiles['/opt/amnezia/wireguard/wg0.conf'] =
          '[Interface]\nAddress = 10.8.1.0/24\nListenPort = 51820\n';

      final events = await _run(
        _installer(session)
            .adoptServer(hostName: '203.0.113.10', credentials: _root),
      );

      expect(_stepsOf(events), clientOnlyPlan);
      final server = (events.last as InstallSucceeded).server;
      expect(server.containers.map((container) => container.containerName), [
        'amnezia-wireguard',
        'amnezia-awg2',
      ]);
      expect(server.containers.every((entry) => entry.isConnectable), isTrue);
      expect(server.defaultContainerName, 'amnezia-wireguard');
      expect(
        [...session.commands, ...session.scripts].join('\n'),
        isNot(contains('docker build')),
      );
    });

    test('a machine running nothing is added empty', () async {
      final session = _fakeServer();

      final events = await _run(
        _installer(session)
            .adoptServer(hostName: '203.0.113.10', credentials: _root),
      );

      expect(events.whereType<InstallRunning>().last.plan, [
        InstallStep.checkAccess,
        InstallStep.checkServer,
      ]);
      final server = (events.last as InstallSucceeded).server;
      expect(server.containers, isEmpty);
      expect(server.defaultContainerName, isNull);
      expect(server.credentials, _root);
      expect(session.containerUploads, isEmpty);
    });

    test('a container without its server config is not handed out', () async {
      final session = _fakeServer()
        ..answer(
          'docker ps',
          stdout: 'amnezia-awg2 0.0.0.0:55424->55424/udp\n',
        );

      final events = await _run(
        _installer(session)
            .adoptServer(hostName: '203.0.113.10', credentials: _root),
      );

      expect((events.last as InstallSucceeded).server.containers, isEmpty);
    });

    test('a service on it is read in with its settings', () async {
      final session = _fakeServer()
        ..answer('docker ps', stdout: 'amnezia-torwebsite\tUp 3 hours\t\n');
      session.containerFiles[ServicePaths.torHostname] = 'xyz.onion\n';

      final events = await _run(
        _installer(session)
            .adoptServer(hostName: '203.0.113.10', credentials: _root),
      );

      expect(_stepsOf(events), clientOnlyPlan);
      final server = (events.last as InstallSucceeded).server;
      expect(
        server.serviceContainers.single.containerName,
        'amnezia-torwebsite',
      );
    });

    test('the password is traded for a key of its own', () async {
      final session = _fakeServer();

      final events = await _run(
        _withKey(session).adoptServer(
          hostName: '203.0.113.10',
          credentials: _root,
          issueAccessKey: true,
        ),
      );

      expect(_stepsOf(events), contains(InstallStep.issueAccessKey));
      final server = (events.last as InstallSucceeded).server;
      expect(server.accessKey, startsWith('ssh-ed25519 '));
      expect(server.credentials?.secretData, contains('OPENSSH PRIVATE KEY'));
    });

    test('the access check tells a serving machine from a bare one', () async {
      final serving = _fakeServer()
        ..answer(
          'docker ps',
          stdout: 'amnezia-awg2 0.0.0.0:55424->55424/udp\n',
        );
      serving.containerFiles['/opt/amnezia/awg/awg0.conf'] =
          _installedAwgConfig;
      final unfinished = _fakeServer()
        ..answer(
          'docker ps',
          stdout: 'amnezia-awg2 0.0.0.0:55424->55424/udp\n',
        );

      expect((await findServing(serving)).protocols, [DockerContainer.awg2]);
      expect((await findServing(unfinished)).isEmpty, isTrue);
      expect((await findServing(_fakeServer())).isEmpty, isTrue);
    });
  });
}

/// An installer that can open the second session the key is proved over.
ServerInstaller _withKey(FakeSshSession session) => ServerInstaller(
  session,
  retryDelay: Duration.zero,
  login: (_) async => FakeSshSession(),
);

/// Any key at all: what is read out of it is only that the secret is one.
const String _somePrivateKey =
    '-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n'
    '-----END OPENSSH PRIVATE KEY-----\n';

/// Answers with what it was given, so the settings are what the test reads.
final class _SettingsPatch implements ServerPatch {
  final List<Map<String, Object?>> given = <Map<String, Object?>>[];

  @override
  ServerPatchId get id => ServerPatchId.portRange;

  @override
  PatchControl get control => PatchControl.toggle;

  @override
  Set<DockerContainer> get containers => const {DockerContainer.awg2};

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async =>
      const PatchPrecheck.ready();

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    given.add(context.settings);
    return PatchApplication(settings: context.settings);
  }

  @override
  Future<void> remove(ServerPatchContext context) async {}

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async =>
      ServerPatchState.applied;
}
