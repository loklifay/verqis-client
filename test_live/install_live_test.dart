// Installs containers on a throwaway VPS, taking it apart on the way. Each group
// runs under its own flag (LIVE_CLEAN, LIVE_INSTALL, ...) in file order:
//   VPS_HOST=... VPS_PORT=... VPS_USER=root VPS_SECRET=... LIVE_CLEAN=1 LIVE_INSTALL=1 flutter test test_live/install_live_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/container_defaults.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/host_tuning.dart';
import 'package:verqis_client/data/install/install_step.dart';
import 'package:verqis_client/data/install/patch_host_hooks.dart';
import 'package:verqis_client/data/install/server_installer.dart';
import 'package:verqis_client/data/install/server_maintenance.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/install/service_installer.dart';
import 'package:verqis_client/data/install/wireguard_configurator.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/host_checks.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/service/service_container.dart';
import 'package:flutter_test/flutter_test.dart';

import 'live_support.dart';

const ScriptRegistry _scripts = ScriptRegistry();
const DockerContainer _container = DockerContainer.awg2;

List<InstallStep> _stepsOf(List<InstallProgress> events) => [
  for (final event in events)
    if (event case InstallRunning(:final step)) step,
];

Future<(List<InstallProgress>, Map<InstallStep, Duration>)> _timed(
  Stream<InstallProgress> events,
) async {
  final collected = <InstallProgress>[];
  final took = <InstallStep, Duration>{};
  InstallStep? current;
  var since = DateTime.now();

  await for (final event in events) {
    collected.add(event);
    if (event case InstallRunning(:final step) when step != current) {
      final previous = current;
      if (previous != null) took[previous] = DateTime.now().difference(since);
      current = step;
      since = DateTime.now();
    }
  }
  if (current != null) took[current] = DateTime.now().difference(since);
  return (collected, took);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final hostName = liveSetting('VPS_HOST');

  late SshSession session;

  Future<SshSession> connect() => DartSshSession.connect(
    hostName: hostName,
    credentials: vpsCredentials(),
    checkHostKey: const AnyHostKey(),
  );

  Future<String> ask(String command) async =>
      (await session.run(command)).output;

  Future<String> inContainer(String command) =>
      ask('sudo docker exec -i ${_container.wireName} sh -c "$command"');

  Future<int> ruleCount() async {
    final filter = await inContainer('iptables -S');
    final nat = await inContainer('iptables -t nat -S');
    return const LineSplitter()
        .convert('$filter\n$nat')
        .where((String line) => line.startsWith('-'))
        .length;
  }

  /// So a count after a restart is taken once `start.sh` has finished.
  Future<void> waitForInterface() async {
    final name = containerPathsOf(_container).interface;
    for (var attempt = 0; attempt < 60; attempt++) {
      final up = await inContainer(
        'ip link show $name > /dev/null 2>&1; echo \$?',
      );
      if (up.trim() == '0') return;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    fail('$name never came up');
  }

  setUp(() async => session = await connect());
  tearDown(() async => session.close());

  group('an account whose login shell is not POSIX', () {
    test(
      'is still read by the host checks',
      () async {
        final userName = liveSetting('VPS_USER');
        final was = (await ask('getent passwd $userName | cut -d: -f7')).trim();
        stdout.writeln('login shell before: $was');

        await session.run(
          'sudo DEBIAN_FRONTEND=noninteractive apt-get install -y fish',
        );
        final fish = (await ask('command -v fish')).trim();
        expect(fish, isNotEmpty, reason: 'fish did not install');
        await session.run('sudo chsh -s $fish $userName');
        expect(
          (await ask('getent passwd $userName | cut -d: -f7')).trim(),
          fish,
          reason: 'the login shell did not change',
        );

        // The shell is chosen when the session opens.
        final under = await connect();
        try {
          await checkConnection(under, _scripts);
          await checkUserInSudo(under, _scripts, userName: userName);
          final state = await checkPackageManager(under, _scripts);
          stdout.writeln('package manager under fish: $state');
          expect(state, PackageManagerState.free);
        } finally {
          await under.close();
          await session.run('sudo chsh -s $was $userName');
        }
      },
      timeout: const Timeout(Duration(minutes: 10)),
      skip: !liveAsked('LIVE_SHELL'),
    );
  });

  group('a machine put back to bare', () {
    test(
      'every amnezia container is taken off',
      () async {
        final before = await ask('sudo docker ps -a --format "{{.Names}}"');
        stdout.writeln('containers before the wipe: ${before.trim()}');

        await session.runScript(
          await _scripts.shared(SharedScript.removeAllContainers),
        );

        final after = await ask('sudo docker ps -a --format "{{.Names}}"');
        stdout.writeln('containers after the wipe: ${after.trim()}');
        expect(after, isNot(contains('amnezia')));
      },
      timeout: const Timeout(Duration(minutes: 10)),
      skip: !liveAsked('LIVE_CLEAN'),
    );
  });

  group('a machine without Docker', () {
    test(
      'gives the step that installs it something to do',
      () async {
        await session.run('sudo systemctl stop docker || true');
        // One package per command: `apt-get remove` aborts on an unknown one.
        for (final package in const [
          'docker.io',
          'docker-ce',
          'docker-ce-cli',
          'containerd.io',
          'containerd',
        ]) {
          await session.run(
            'sudo DEBIAN_FRONTEND=noninteractive apt-get remove --purge -y '
            '$package || true',
          );
        }
        await session.run('sudo rm -rf /var/lib/docker /etc/docker');

        final left = await ask('command -v docker || echo none');
        stdout.writeln('docker after the purge: ${left.trim()}');
        expect(left.trim(), 'none');
      },
      timeout: const Timeout(Duration(minutes: 20)),
      skip: !liveAsked('LIVE_UNDOCKER'),
    );
  });

  group('a cold install', () {
    test(
      'walks the whole plan, and how long each step took',
      () async {
        final (events, took) = await _timed(
          ServerInstaller(
            session,
            // The installer issues a key only through a session opened with it.
            login: (ServerCredentials credentials) => DartSshSession.connect(
              hostName: hostName,
              credentials: credentials,
              checkHostKey: const AnyHostKey(),
            ),
          ).installServer(
            hostName: hostName,
            credentials: vpsCredentials(),
            container: _container,
            serverConfig: await newContainerConfig(_container),
            // Defaults to false on the installer but true on the screen.
            issueAccessKey: true,
            requestedPatches: defaultPatches,
          ),
        );

        for (final step in _stepsOf(events).toSet()) {
          stdout.writeln('${step.name}: ${took[step]?.inSeconds}s');
        }

        if (events.last case InstallFailed(:final step, :final failure)) {
          fail('the install stopped on ${step.name}: $failure');
        }
        expect(events.last, isA<InstallSucceeded>());
        expect(_stepsOf(events), fullInstallPlan);

        final issued =
            (events.last as InstallSucceeded).server.defaultContainer!;
        expect(issued.isConnectable, isTrue);
        expect(
          readString(issued.protocolConfig.client, ConfigKeys.serverPubKey),
          isNotEmpty,
        );
        expect(
          readString(issued.protocolConfig.client, ConfigKeys.clientIp),
          '10.8.1.1',
        );

        final table = await session.readTextFromContainer(
          _container.wireName,
          clientsTablePath(_container),
        );
        stdout.writeln('clientsTable after the install: ${table.trim()}');
        expect(table, contains(clientIdOf(issued.protocolConfig)!));

        // A patch failing during install is logged, not raised.
        expect(
          issued.patches.keys,
          containsAll([ServerPatchId.pingQuiet, ServerPatchId.innerNetwork]),
        );
        final agent = await session.run(PatchHostHooks.agentStateCommand);
        expect(agent.stdout.trim(), 'true ${PatchHostHooks.agentRevision}');
      },
      timeout: const Timeout(Duration(minutes: 40)),
      skip: !liveAsked('LIVE_INSTALL'),
    );
  });

  group('a container left over from a run that did not finish', () {
    test(
      'is installed again rather than issued for',
      () async {
        await inContainer('rm -rf ${containerDirectoryOf(_container)}');
        expect(
          await ask('sudo docker ps --format "{{.Names}}"'),
          contains(_container.wireName),
        );

        final (events, _) = await _timed(
          ServerInstaller(session).installServer(
            hostName: hostName,
            credentials: vpsCredentials(),
            container: _container,
            serverConfig: await newContainerConfig(_container),
          ),
        );

        expect(
          _stepsOf(events),
          installPlanFor(_container, withAccessKey: false),
        );
        expect(events.last, isA<InstallSucceeded>());

        final issued =
            (events.last as InstallSucceeded).server.defaultContainer!;
        expect(
          readString(issued.protocolConfig.client, ConfigKeys.serverPubKey),
          isNotEmpty,
        );
      },
      timeout: const Timeout(Duration(minutes: 40)),
      skip: !liveAsked('LIVE_LEFTOVER'),
    );
  });

  group('the rules the startup script lays down', () {
    test(
      'do not pile up when the container restarts',
      () async {
        await waitForInterface();
        final first = await ruleCount();

        await ask('sudo docker restart ${_container.wireName}');
        await waitForInterface();
        final second = await ruleCount();

        await ask('sudo docker restart ${_container.wireName}');
        await waitForInterface();
        final third = await ruleCount();

        stdout.writeln(
          'rules after install / one restart / two: '
          '$first / $second / $third',
        );
        expect(second, first);
        expect(third, first);
      },
      timeout: const Timeout(Duration(minutes: 10)),
      skip: !liveAsked('LIVE_RESTART'),
    );
  });

  group('a service installed a second time', () {
    test(
      'is not stopped by the port its own container holds',
      () async {
        final server = Server(
          id: 'live',
          name: hostName,
          hostName: hostName,
          containers: const [],
          credentials: vpsCredentials(),
        );

        final first = await ServiceInstaller(session)
            .install(
              server: server,
              service: ServiceContainer.socks5Proxy,
              settings: const {},
            )
            .toList();
        expect(
          first.last,
          isA<InstallSucceeded>(),
          reason: 'the first install',
        );

        final second = await ServiceInstaller(session)
            .install(
              server: server,
              service: ServiceContainer.socks5Proxy,
              settings: const {},
            )
            .toList();

        if (second.last case InstallFailed(:final step, :final failure)) {
          fail('the second install stopped on ${step.name}: $failure');
        }
        expect(second.last, isA<InstallSucceeded>());
      },
      timeout: const Timeout(Duration(minutes: 30)),
      skip: !liveAsked('LIVE_SERVICE'),
    );
  });

  group('AmneziaDNS taken off', () {
    test(
      "takes the server's resolver along with it",
      () async {
        final server = Server(
          id: 'live',
          name: hostName,
          hostName: hostName,
          containers: const [],
          credentials: vpsCredentials(),
        );

        final installed = await ServiceInstaller(session)
            .install(
              server: server,
              service: ServiceContainer.amneziaDns,
              settings: const {},
            )
            .toList();
        final done = installed.last;
        if (done is InstallFailed) {
          fail('the install failed at ${done.step}: ${done.failure}');
        }
        if (done is! InstallSucceeded) fail('the install ended in $done');
        expect(
          await ask('sudo docker ps --format "{{.Names}}"'),
          contains(AmneziaDns.containerName),
        );

        final removed = await removeService(
          session: session,
          scripts: _scripts,
          server: done.server.copyWith(dns1: AmneziaDns.address),
          service: ServiceContainer.amneziaDns,
        );

        expect(removed.dns1, isNot(AmneziaDns.address));
        expect(
          await ask('sudo docker ps -a --format "{{.Names}}"'),
          isNot(contains(AmneziaDns.containerName)),
        );
      },
      timeout: const Timeout(Duration(minutes: 30)),
      skip: !liveAsked('LIVE_DNS'),
    );
  });

  // Runs last: the machine does not recover from a full subnet.
  group('a subnet with no room left', () {
    Future<void> fillSubnet({Set<int> without = const {}}) async {
      final paths = containerPathsOf(_container);
      final interface = (await session.readTextFromContainer(
        _container.wireName,
        paths.config,
      )).split('[Peer]').first.trimRight();

      final peers = StringBuffer(interface)..write('\n\n');
      for (var host = 1; host <= 254; host++) {
        if (without.contains(host)) continue;
        peers
          ..write('[Peer]\n')
          ..write(
            'PublicKey = ${'A' * 40}${host.toString().padLeft(3, '0')}=\n',
          )
          ..write('AllowedIPs = 10.8.1.$host/32\n\n');
      }
      await session.uploadTextToContainer(
        _container.wireName,
        peers.toString(),
        paths.config,
      );
    }

    Future<Object?> issue() async {
      try {
        return await issueClientConfig(
          session: session,
          scripts: _scripts,
          container: _container,
          hostName: hostName,
          serverConfig: await newContainerConfig(_container),
        );
      } on Object catch (error) {
        return error;
      }
    }

    test(
      'is refused by name rather than left silently',
      () async {
        await fillSubnet();

        final answer = await issue();
        stdout.writeln('a full subnet answered with: $answer');
        expect(
          answer,
          const ServerFailure(ServerFailureReason.subnetExhausted),
        );
      },
      timeout: const Timeout(Duration(minutes: 20)),
      skip: !liveAsked('LIVE_SUBNET'),
    );

    test(
      'hands out the address a revoked access left behind',
      () async {
        await fillSubnet(without: const {7});

        final answer = await issue();
        expect(answer, isA<ProtocolConfig>());
        final address = readString(
          (answer! as ProtocolConfig).client,
          ConfigKeys.clientIp,
        );
        stdout.writeln('the gap at .7 was handed out as: $address');
        expect(address, '10.8.1.7');
      },
      timeout: const Timeout(Duration(minutes: 20)),
      skip: !liveAsked('LIVE_SUBNET'),
    );
  });

  group('a machine cleared from the card', () {
    test(
      'keeps nothing of Amnezia, the patch agent and the host tuning included',
      () async {
        await clearServer(
          session: session,
          scripts: _scripts,
          server: Server(
            id: 'live',
            name: hostName,
            hostName: hostName,
            containers: [
              ContainerConfig(
                containerName: _container.wireName,
                protocolConfig: await newContainerConfig(_container),
              ).withPatch(ServerPatchId.pingQuiet),
            ],
          ),
        );

        expect(
          await ask('sudo docker ps -a --format "{{.Names}}"'),
          isNot(contains('amnezia')),
        );
        expect(
          await ask(
            'for path in /opt/amnezia $hostTuningSysctlPath; do '
            '[ -e "\$path" ] && echo "left: \$path"; done; true',
          ),
          isNot(contains('left:')),
        );
        expect(
          await ask('sudo iptables -S INPUT'),
          isNot(contains('icmp-type 8')),
        );
      },
      timeout: const Timeout(Duration(minutes: 10)),
      skip: !liveAsked('LIVE_CLEAR'),
    );
  });
}
