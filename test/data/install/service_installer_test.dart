import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/service_settings.dart';
import 'package:verqis_client/data/install/install_step.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/service_installer.dart';
import 'package:verqis_client/data/ssh/host_checks.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/service/service_container.dart';
import 'package:verqis_client/data/tunnel/tunnel_config_codec.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:flutter_test/flutter_test.dart';

import '../server_script_sandbox.dart';
import '../ssh/fake_ssh_session.dart';

const ServerCredentials _root = ServerCredentials(
  userName: 'root',
  secretData: 'secret',
);

const Server _server = Server(
  id: 'server-1',
  name: 'vpn.example.com',
  hostName: 'vpn.example.com',
  containers: [],
  credentials: _root,
);

/// What the Telegram proxies print while they are being configured.
const String _mtProxyReport = '''
[*] Generating secret...
[*] Secret: 0123456789abcdef0123456789abcdef
[*] tg:// link: tg://proxy?server=vpn.example.com&port=443&secret=ee01
[*] t.me link: https://t.me/proxy?server=vpn.example.com&port=443&secret=ee01
''';

const Map<String, Object?> _tProxySettings = {
  ServiceSettingKeys.tProxyHostname: 'proxy.example.com',
  ServiceSettingKeys.tProxyAcmeEmail: 'admin@example.com',
};

/// What TProxy prints once it is configured.
const String _tProxyReport = '''
[*] Secret:    0123456789abcdef0123456789abcdef
[*] Hostname:  proxy.example.com
[*] tg:// link:   tg://webproxy?server=proxy.example.com&secret=0123456789abcdef0123456789abcdef
[*] t.me link:    https://t.me/webproxy?server=proxy.example.com&secret=0123456789abcdef0123456789abcdef
''';

ServiceInstaller _installer(FakeSshSession session) => ServiceInstaller(
  session,
  retryDelay: Duration.zero,
  listenCheckDelay: Duration.zero,
);

/// The `configure_container.sh` the installer sent, variables already
/// substituted.
String _configureScript(FakeSshSession session) =>
    session.scripts.firstWhere((script) => script.contains('proxy-secret'));

const String _savedSecret = '00112233445566778899aabbccddeeff';

/// Runs a script the installer sent into a container, its `/data` in the
/// sandbox. `curl` fetches Telegram's files and names the outside address,
/// and the container's first address is IPv6.
Future<ScriptRun> _inSandbox(String script, {ScriptSandbox? sandbox}) {
  final machine = (sandbox ?? ScriptSandbox.create())
    ..instantSleep()
    ..stub('hostname', r'[ "$1" = -i ] && echo "fd00::5 172.18.0.4"')
    ..stub('openssl', r'sha256sum | sed "s/ .*/ *stdin/"')
    ..stub(
      'curl',
      r'''
out=
while [ $# -gt 0 ]; do
  [ "$1" = -o ] && out=$2
  shift
done
if [ -n "$out" ]; then echo "proxy_for 1 149.154.175.50:8888;" > "$out"; else echo 198.51.100.4; fi''',
    );
  return machine.runFile(script.replaceAll('/data', 'data'));
}

/// The secret a configure script settles on over [saved].
Future<String> _configuredSecret(String script, {required String saved}) async {
  final sandbox = ScriptSandbox.create()..write('data/secret', '$saved\n');
  await _inSandbox(script, sandbox: sandbox);
  return sandbox.read('data/secret').trim();
}

/// The `--nat-info` a TProxy `start.sh` hands `mtproto-proxy`.
Future<String> _natInfoOf(String script) async {
  final sandbox = ScriptSandbox.create()
    ..stub(
      'mtproto-proxy',
      r'printf "%s\n" "$@" > "$SANDBOX/proxy.new"; mv "$SANDBOX/proxy.new" "$SANDBOX/proxy"',
    )
    ..stub('tproxy-server', 'exit 0')
    ..stub('caddy', 'exit 0')
    ..write('data/secret', '$_savedSecret\n');
  await _inSandbox(script, sandbox: sandbox);
  // Git's shell for Windows may return from `wait` before its children finish.
  for (var attempt = 0; attempt < 50 && !sandbox.exists('proxy'); attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  final arguments = sandbox.read('proxy').trimRight().split('\n');
  return arguments[arguments.indexOf('--nat-info') + 1];
}

List<InstallStep> _stepsOf(List<InstallProgress> events) => [
  for (final event in events)
    if (event case InstallRunning(:final step)) step,
];

Server? _serverOf(List<InstallProgress> events) {
  for (final event in events) {
    if (event case InstallSucceeded(:final server)) return server;
  }
  return null;
}

Map<String, Object?> _settingsOf(Server server, ServiceContainer service) =>
    server.containers
        .firstWhere((entry) => entry.containerName == service.wireName)
        .serviceSettings;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;

  // The default: the started service is listening.
  setUp(
    () => session = FakeSshSession()..answer('/proc/net/tcp', stdout: 'UP'),
  );

  group('the plan', () {
    test('the Tor site is not asked which port is free', () {
      final plan = serviceInstallPlan(ServiceContainer.torWebsite);

      expect(plan, isNot(contains(InstallStep.checkPort)));
    });

    test('only the containers with a start script get the start step', () {
      expect(
        serviceInstallPlan(ServiceContainer.sftp),
        isNot(contains(InstallStep.startContainer)),
      );
      expect(
        serviceInstallPlan(ServiceContainer.telemt),
        contains(InstallStep.startContainer),
      );
    });

    test('the steps that run are the steps the plan named', () async {
      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.sftp,
            settings: const {},
          )
          .toList();

      expect(_stepsOf(events), serviceInstallPlan(ServiceContainer.sftp));
    });

    test('nothing issues a client config: a service hands out none', () {
      for (final service in ServiceContainer.values) {
        expect(
          serviceInstallPlan(service),
          isNot(contains(InstallStep.issueClientConfig)),
          reason: service.name,
        );
      }
    });
  });

  // A leftover container of its own holds the port the next attempt asks about.
  group('a container left over from an attempt that did not finish', () {
    test('does not make its own port a taken one', () async {
      session
        ..answer(
          'docker ps',
          stdout: 'amnezia-sftp\tUp 3 hours\t0.0.0.0:222->22/tcp\n',
        )
        ..answer(
          'lsof',
          stdout: 'docker-pr 812 root 4u IPv4 TCP *:222 (LISTEN)\n',
        );

      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.sftp,
            settings: const {},
          )
          .toList();

      expect(events.last, isA<InstallSucceeded>());
    });

    test('a port somebody else holds still stops it', () async {
      session.answer(
        'lsof',
        stdout: 'sshd 700 root 3u IPv4 TCP *:222 (LISTEN)\n',
      );

      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.sftp,
            settings: const {},
          )
          .toList();

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.checkPort);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.portInUse),
      );
    });
  });

  group('a NixOS machine', () {
    test('Docker the system does not declare stops at its step', () async {
      session
        ..answer('/etc/os-release', stdout: 'host=nixos\n')
        ..answer('docker info', stdout: 'docker=down\n');

      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.sftp,
            settings: const {},
          )
          .toList();

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.installDocker);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.dockerNotDeclared),
      );
      expect(
        session.scripts.join('\n'),
        isNot(contains(packageManagerFreeMarker)),
      );
    });
  });

  test('an account without sudo stops at the first step', () async {
    session.answer('groups', stdout: 'user : user\n');
    const user = ServerCredentials(userName: 'user', secretData: 'secret');

    final events = await _installer(session)
        .install(
          server: _server.copyWith(credentials: user),
          service: ServiceContainer.sftp,
          settings: const {},
        )
        .toList();

    final failed = events.last as InstallFailed;
    expect(failed.step, InstallStep.checkAccess);
    expect(failed.failure, const SshFailure(SshFailureReason.sudoRequired));
  });

  test('a package manager that stays busy fails the step', () async {
    session.answer(packageManagerFreeMarker, stdout: 'SERVER_BUSY\n');

    final events =
        await ServiceInstaller(
              session,
              retryDelay: Duration.zero,
              packageManagerAttempts: 2,
            )
            .install(
              server: _server,
              service: ServiceContainer.sftp,
              settings: const {},
            )
            .toList();

    final failed = events.last as InstallFailed;
    expect(failed.step, InstallStep.checkServer);
    expect(
      failed.failure,
      const SshFailure(SshFailureReason.packageManagerBusy),
    );
  });

  group('SFTP', () {
    test('a user and a password are made up and reach the container', () async {
      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.sftp,
            settings: const {},
          )
          .toList();

      final settings = _settingsOf(_serverOf(events)!, ServiceContainer.sftp);
      final password = settings[ConfigKeys.password]! as String;

      expect(settings[ConfigKeys.userName], ServiceDefaults.sftpUserName);
      expect(password, hasLength(16));
      expect(
        session.scripts.any(
          (script) =>
              script.contains('${ServiceDefaults.sftpUserName}:$password'),
        ),
        isTrue,
      );
    });

    test('a password that was already there is kept', () async {
      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.sftp,
            settings: const {
              ConfigKeys.userName: 'archive',
              ConfigKeys.password: 'kept',
            },
          )
          .toList();

      final settings = _settingsOf(_serverOf(events)!, ServiceContainer.sftp);

      expect(settings[ConfigKeys.userName], 'archive');
      expect(settings[ConfigKeys.password], 'kept');
    });
  });

  group('SOCKS5', () {
    test('credentials become a 3proxy user line and strong auth', () async {
      await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.socks5Proxy,
            settings: const {
              ConfigKeys.userName: 'proxy_user',
              ConfigKeys.password: 'hunter2',
            },
          )
          .toList();

      final sandbox = ScriptSandbox.create();
      await sandbox.runFile(
        session.scripts
            .firstWhere((script) => script.contains('3proxy.cfg'))
            .replaceAll('/usr/local/3proxy', 'usr/local/3proxy'),
      );
      final config = sandbox.read('usr/local/3proxy/conf/3proxy.cfg');

      expect(config, contains('\nusers proxy_user:CL:hunter2\n'));
      expect(config, contains('\nauth strong\n'));
    }, skip: sandboxSkip);
  });

  group('the Telegram proxies', () {
    // The images carry `sh`, and a script under a missing shell configures nothing.
    test('are configured with sh, and SFTP still with bash', () async {
      await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.mtProxy,
            settings: const {},
          )
          .toList();
      await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.sftp,
            settings: const {},
          )
          .toList();

      expect(session.containerShells, ['sh', 'bash']);
    });

    test('an empty secret asks the container to make one', () async {
      await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.mtProxy,
            settings: const {},
          )
          .toList();

      final secret = await _configuredSecret(
        _configureScript(session),
        saved: _savedSecret,
      );
      expect(secret, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(secret, isNot(_savedSecret));
    }, skip: sandboxSkip);

    test('a secret that was already there is handed over as it is', () async {
      await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.mtProxy,
            settings: const {
              ServiceSettingKeys.mtProxySecret:
                  'fedcba9876543210fedcba9876543210',
            },
          )
          .toList();
      expect(
        await _configuredSecret(_configureScript(session), saved: _savedSecret),
        'fedcba9876543210fedcba9876543210',
      );
    }, skip: sandboxSkip);

    test('the secret and both links are read out of what it printed', () async {
      session.answer('proxy-secret', stdout: _mtProxyReport);

      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.mtProxy,
            settings: const {},
          )
          .toList();

      final settings = _settingsOf(
        _serverOf(events)!,
        ServiceContainer.mtProxy,
      );

      expect(
        settings[ServiceSettingKeys.mtProxySecret],
        '0123456789abcdef0123456789abcdef',
      );
      expect(
        settings[ServiceSettingKeys.mtProxyTgLink],
        startsWith('tg://proxy?'),
      );
      expect(
        settings[ServiceSettingKeys.mtProxyTmeLink],
        startsWith('https://telegram.me/proxy?'),
      );
    });

    test('Telemt prints links for its own host, port and mode', () async {
      await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.telemt,
            settings: const {
              ConfigKeys.port: '8443',
              ServiceSettingKeys.telemtTransportMode:
                  ServiceDefaults.transportModeFakeTls,
            },
          )
          .toList();
      final configure = session.scripts.firstWhere(
        (script) => script.contains('[general.modes]'),
      );

      final link = readServiceReport(
        ServiceContainer.telemt,
        (await _inSandbox(configure)).stdout,
      )[ServiceSettingKeys.telemtTgLink];
      expect(link, startsWith('tg://proxy?server=vpn.example.com&port=8443&'));
      expect(link, contains('&secret=ee'));
    }, skip: sandboxSkip);

    test('a report that says nothing leaves the settings alone', () {
      expect(
        readServiceReport(ServiceContainer.telemt, 'no such line'),
        isEmpty,
      );
    });
  });

  group('TProxy', () {
    test('without an e-mail nothing is built', () async {
      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.tProxy,
            settings: const {
              ServiceSettingKeys.tProxyHostname: 'proxy.example.com',
            },
          )
          .toList();

      final failed = events.last as InstallFailed;
      expect(failed.failure, const ConfigFailure(ConfigFailureReason.missing));
      expect(session.uploadedFiles, isEmpty);
    });

    test('a configure script that refused stops the install', () async {
      session.answer(
        'profiles.json',
        stdout:
            '[!] ERROR: TPROXY_HOSTNAME and TPROXY_ACME_EMAIL are required\n',
      );

      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.tProxy,
            settings: _tProxySettings,
          )
          .toList();

      expect(
        (events.last as InstallFailed).failure,
        const ServerFailure(ServerFailureReason.containerRefused),
      );
    });

    test('the domain, the e-mail and both ports reach the container', () async {
      await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.tProxy,
            settings: _tProxySettings,
          )
          .toList();
      final host = ScriptSandbox.create()
        ..passwordlessSudo()
        ..recorder('docker');
      await host.runHost(
        session.scripts.firstWhere(
          (script) => script.startsWith('sudo docker run'),
        ),
      );

      expect(
        host.calls('docker').single,
        contains('-p 80:80/tcp -p 443:443/tcp -v amnezia-tproxy-data:/data'),
      );
      final sandbox = ScriptSandbox.create();
      await _inSandbox(_configureScript(session), sandbox: sandbox);
      expect(
        sandbox.read('data/tproxy-meta'),
        startsWith('hostname=proxy.example.com\nemail=admin@example.com\n'),
      );
    }, skip: sandboxSkip);

    test('port 80 held by somebody else stops it', () async {
      session.answer(
        'lsof',
        stdout: 'nginx 700 root 6u IPv4 TCP *:80 (LISTEN)\n',
      );

      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.tProxy,
            settings: _tProxySettings,
          )
          .toList();

      final failed = events.last as InstallFailed;
      expect(failed.step, InstallStep.checkPort);
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.portInUse),
      );
    });

    test('both ports held by its own leftover stop nothing', () async {
      session
        ..answer(
          'docker ps',
          stdout:
              'amnezia-tproxy\tUp 3 hours\t'
              '0.0.0.0:80->80/tcp, 0.0.0.0:443->443/tcp\n',
        )
        ..answer(
          'lsof',
          stdout:
              'docker-pr 812 root 4u IPv4 TCP *:80 (LISTEN)\n'
              'docker-pr 813 root 4u IPv4 TCP *:443 (LISTEN)\n',
        );

      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.tProxy,
            settings: _tProxySettings,
          )
          .toList();

      expect(events.last, isA<InstallSucceeded>());
    });

    test('the secret and both web proxy links are read back', () async {
      session.answer('tproxy-meta', stdout: _tProxyReport);

      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.tProxy,
            settings: _tProxySettings,
          )
          .toList();

      final settings = _settingsOf(_serverOf(events)!, ServiceContainer.tProxy);

      expect(
        settings[ServiceSettingKeys.tProxySecret],
        '0123456789abcdef0123456789abcdef',
      );
      expect(
        settings[ServiceSettingKeys.tProxyTgLink],
        startsWith('tg://webproxy?server=proxy.example.com&'),
      );
      expect(
        settings[ServiceSettingKeys.tProxyTmeLink],
        startsWith('https://telegram.me/webproxy?'),
      );
      expect(settings[ServiceSettingKeys.tProxyHttpPort], '80');
    });

    test('the NAT address is an address or nothing', () async {
      String startScript(FakeSshSession session) => session.containerUploads
          .firstWhere((upload) => upload.path == '/opt/amnezia/start.sh')
          .text;

      await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.tProxy,
            settings: _tProxySettings,
          )
          .toList();
      final byAddress = FakeSshSession();
      await _installer(byAddress)
          .install(
            server: _server.movedTo(
              hostName: '203.0.113.7',
              credentials: _root,
            ),
            service: ServiceContainer.tProxy,
            settings: _tProxySettings,
          )
          .toList();

      expect(await _natInfoOf(startScript(session)), '172.18.0.4:198.51.100.4');
      expect(
        await _natInfoOf(startScript(byAddress)),
        '172.18.0.4:203.0.113.7',
      );
    }, skip: sandboxSkip);
  });

  group('the Tor site', () {
    test('the whole output is the onion address', () {
      final report = readServiceReport(
        ServiceContainer.torWebsite,
        'abcdefghij0123456789.onion\n',
      );

      expect(report[ServiceSettingKeys.site], 'abcdefghij0123456789.onion');
    });
  });

  group('what the server ends up with', () {
    test('the service is added and does not become the default', () async {
      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.sftp,
            settings: const {},
          )
          .toList();
      final server = _serverOf(events)!;

      expect(server.serviceContainers, hasLength(1));
      expect(server.tunnelContainers, isEmpty);
      expect(server.defaultContainer, isNull);
    });

    test('installing the same service twice leaves one entry', () async {
      var server = _server;
      for (var attempt = 0; attempt < 2; attempt++) {
        final events =
            await _installer(
                  FakeSshSession()..answer('/proc/net/tcp', stdout: 'UP'),
                )
                .install(
                  server: server,
                  service: ServiceContainer.socks5Proxy,
                  settings: const {},
                )
                .toList();
        server = _serverOf(events)!;
      }

      expect(server.serviceContainers, hasLength(1));
    });

    test(
      'an installed AmneziaDNS becomes the resolver of the server',
      () async {
        final events = await _installer(session)
            .install(
              server: _server,
              service: ServiceContainer.amneziaDns,
              settings: const {},
            )
            .toList();

        expect(
          effectiveResolver(_serverOf(events), TrafficPolicy.empty).address,
          AmneziaDns.address,
        );
      },
    );

    for (final said in ['closed', 'unanswered', 'silent']) {
      test(
        'an AmneziaDNS whose upstream is $said fails and is nobody\'s resolver',
        () async {
          session.answer('echo $amneziaDnsReady', stdout: 'verqis_dns=$said\n');

          final events = await _installer(session)
              .install(
                server: _server,
                service: ServiceContainer.amneziaDns,
                settings: const {},
              )
              .toList();

          final failed = events.last as InstallFailed;
          expect(failed.step, InstallStep.startContainer);
          expect(
            failed.failure,
            const ServerFailure(
              ServerFailureReason.resolverUpstreamUnreachable,
            ),
          );
          expect(_serverOf(events), isNull);
        },
      );
    }

    for (final said in ['roots_closed', 'roots_silent']) {
      test('an AmneziaDNS that kept recursion and whose roots are '
          '${said.substring(6)} fails as such', () async {
        session.answer('echo $amneziaDnsReady', stdout: 'verqis_dns=$said\n');

        final events = await _installer(session)
            .install(
              server: _server,
              service: ServiceContainer.amneziaDns,
              settings: const {},
            )
            .toList();

        expect(
          (events.last as InstallFailed).failure,
          const ServerFailure(ServerFailureReason.resolverRecursionUnreachable),
        );
        expect(_serverOf(events), isNull);
      });
    }

    test('an AmneziaDNS that refuses what upstream answers by DNSSEC fails '
        'as such', () async {
      session.answer(
        'echo $amneziaDnsReady',
        stdout: 'verqis_dns_ede=6\nverqis_dns=unanswered\n',
      );

      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.amneziaDns,
            settings: const {},
          )
          .toList();

      expect(
        (events.last as InstallFailed).failure,
        const ServerFailure(ServerFailureReason.resolverDnssecRejected),
      );
      expect(_serverOf(events), isNull);
    });

    test('an AmneziaDNS that answers nothing fails as down', () async {
      session.answer('echo $amneziaDnsReady', stdout: 'verqis_dns=down\n');

      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.amneziaDns,
            settings: const {},
          )
          .toList();

      expect(
        (events.last as InstallFailed).failure,
        const ServerFailure(ServerFailureReason.resolverDown),
      );
    });

    test('the port the container listens on is stored', () async {
      final events = await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.telemt,
            settings: const {ConfigKeys.port: '8443'},
          )
          .toList();

      final settings = _settingsOf(_serverOf(events)!, ServiceContainer.telemt);

      expect(settings[ConfigKeys.port], '8443');
    });
  });

  group('the worker count', () {
    test('fake TLS runs without workers, and a worker breaks it', () {
      expect(
        mtProxyWorkerCount(const {
          ServiceSettingKeys.mtProxyTransportMode:
              ServiceDefaults.transportModeFakeTls,
        }),
        '0',
      );
    });

    test('the standard transport gets two', () {
      expect(mtProxyWorkerCount(const {}), '2');
    });

    test('a number set by hand is used as it is', () {
      expect(
        mtProxyWorkerCount(const {
          ServiceSettingKeys.mtProxyWorkersMode:
              ServiceDefaults.workersModeManual,
          ServiceSettingKeys.mtProxyWorkers: '7',
        }),
        '7',
      );
    });
  });

  group('the start health check', () {
    test('a service that binds no listener fails the install', () async {
      final dead = FakeSshSession()..answer('/proc/net/tcp', stdout: 'DOWN');

      final events = await _installer(dead)
          .install(
            server: _server,
            service: ServiceContainer.socks5Proxy,
            settings: const {},
          )
          .toList();

      expect(
        events.last,
        isA<InstallFailed>().having(
          (failed) => failed.failure,
          'failure',
          const ServerFailure(ServerFailureReason.serviceNotListening),
        ),
      );
    });

    test('it looks for the port as four-digit hex', () async {
      await _installer(session)
          .install(
            server: _server,
            service: ServiceContainer.socks5Proxy,
            settings: const {},
          )
          .toList();

      // The default SOCKS5 port 38080 is 0x94C0 in /proc/net/tcp.
      expect(
        session.commands,
        contains(predicate<String>((command) => command.contains(':94C0 '))),
      );
    });

    test(
      'the Tor site has no listen check: it serves from its image',
      () async {
        final events = await _installer(session)
            .install(
              server: _server,
              service: ServiceContainer.torWebsite,
              settings: const {},
            )
            .toList();

        expect(events.last, isA<InstallSucceeded>());
        expect(
          session.commands,
          isNot(
            contains(predicate<String>((command) => command.contains('0A '))),
          ),
        );
      },
    );
  });
}
