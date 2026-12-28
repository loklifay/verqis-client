@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/service_settings.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/docker_output.dart';
import 'package:verqis_client/data/install/service_installer.dart';
import 'package:verqis_client/data/ssh/script_vars.dart';
import 'package:verqis_client/domain/service/service_container.dart';

import '../server_script_sandbox.dart';

const String _saved = '00112233445566778899aabbccddeeff';
const String _given = 'fedcba9876543210fedcba9876543210';

/// The vars the installer gives [service] on a server reached as [host].
Map<String, String> _varsOf(
  ServiceContainer service,
  Map<String, Object?> settings, {
  String host = 'vpn.example.com',
}) => {
  ...baseVarsFor(hostName: host, containerName: service.wireName),
  ...serviceVars(service, settings),
};

/// A script of [service] with its vars in and its absolute paths made
/// relative to the sandbox.
String _script(
  ServiceContainer service,
  String name,
  Map<String, String> vars,
) =>
    replaceVars(
          File('assets/server_scripts/${service.scriptFolder}/$name')
              .readAsStringSync(),
          vars,
        )
        .replaceAll('/data', 'data')
        .replaceAll('/usr/local/3proxy', 'usr/local/3proxy')
        .replaceAll('/var/lib/tor', 'var/lib/tor')
        .replaceAll('/opt/amnezia', 'opt/amnezia');

/// `curl` that writes a Telegram file wherever `-o` points, unless
/// `telegram-down` exists, and answers an address otherwise.
const String _curl = r'''
out=
while [ $# -gt 0 ]; do
  [ "$1" = -o ] && out=$2
  shift
done
if [ -n "$out" ]; then
  [ -f "$SANDBOX/telegram-down" ] && exit 22
  echo "proxy_for 1 149.154.175.50:8888;" > "$out"
else
  echo 198.51.100.4
fi''';

ScriptSandbox _proxy() => ScriptSandbox.create()
  ..instantSleep()
  ..stub('curl', _curl)
  ..stub('hostname', r'[ "$1" = -i ] && echo "fd00::5 172.18.0.4"');

/// Put in `at[1]`: the clock leaves one hour short of a day at hour 1, so the
/// day is over at hour 2 and not at hour 24.
const String _almostADay =
    r'echo $(($(cat "$SANDBOX/clock") + 79200)) > "$SANDBOX/clock"';

/// A simulated hour forks several shells, slow in Git's shell for Windows.
const _simulatedDay = Timeout.factor(4);

/// Shell that holds its stub until [condition], for at most ten seconds.
String _until(String condition) =>
    'tries=0; until $condition || [ \$tries -ge 200 ]; '
    'do tries=\$((tries + 1)); /bin/sleep 0.05; done';

/// What a proxy watcher did: each launch of `mtproto-proxy` with its
/// arguments, how often a running proxy was stopped, how often the list was
/// asked for, and the list it ended on.
typedef _Watched = ({
  ScriptRun run,
  List<String> launches,
  int stopped,
  int listRequests,
  String list,
  ScriptSandbox sandbox,
});

/// Runs a `start.sh` through [hours] of a clock each `sleep` moves on by one,
/// with the shell in [at]`[n]` before the checks of hour `n`. The last hour
/// stops the container once [launches] proxies have come up.
Future<_Watched> _watch(
  String script, {
  required int hours,
  required int launches,
  Map<int, String> at = const {},
  String list = '',
  bool crash = false,
}) async {
  final sandbox = ScriptSandbox.create()
    ..stub('hostname', r'[ "$1" = -i ] && echo "fd00::5 172.18.0.4"')
    ..stub('date', r'cat "$SANDBOX/clock"')
    ..stub('sleep', '''
n=\$((\$(cat "\$SANDBOX/ticks" 2> /dev/null || echo 0) + 1))
echo \$n > "\$SANDBOX/ticks"
echo \$((\$(cat "\$SANDBOX/clock") + 3600)) > "\$SANDBOX/clock"
if [ -f "\$SANDBOX/at-\$n" ]; then . "\$SANDBOX/at-\$n"; fi
if [ "\$n" -ge $hours ]; then
  ${_until('[ "\$(cat "\$SANDBOX/launches" 2> /dev/null | wc -l)" -ge $launches ]')}
  kill -TERM \$PPID
fi
exit 0''')
    ..stub('mtproto-proxy', r'''
[ -f "$SANDBOX/crash" ] && echo "$*" >> "$SANDBOX/launches" && exit 3
trap 'echo stopped >> "$SANDBOX/stopped"; kill $idle 2> /dev/null; exit 0' TERM
tail -f /dev/null &
idle=$!
echo "$*" >> "$SANDBOX/launches"
wait $idle''')
    ..stub('curl', r'''
out=
while [ $# -gt 0 ]; do
  [ "$1" = -o ] && out=$2
  shift
done
if [ -z "$out" ]; then cat "$SANDBOX/external"; exit 0; fi
echo asked >> "$SANDBOX/list-requests"
[ -s "$SANDBOX/telegram-list" ] || exit 22
cp "$SANDBOX/telegram-list" "$out"''')
    ..recorder('tproxy-server')
    ..recorder('caddy')
    ..write('clock', '1000000\n')
    ..write('external', '198.51.100.4\n')
    ..write('data/secret', '$_given\n')
    ..write('data/proxy-multi.conf', 'proxy_for 1 149.154.175.50:8888;\n');
  if (list.isNotEmpty) sandbox.write('telegram-list', list);
  if (crash) sandbox.write('crash', '');
  at.forEach((hour, shell) => sandbox.write('at-$hour', '$shell\n'));

  // The output ends with the last stub that holds it, so none runs past this.
  final run = await sandbox.runFile(script);

  List<String> lines(String path) => sandbox.exists(path)
      ? sandbox.read(path).trimRight().split('\n')
      : const <String>[];
  return (
    run: run,
    launches: lines('launches'),
    stopped: lines('stopped').length,
    listRequests: lines('list-requests').length,
    list: sandbox.read('data/proxy-multi.conf'),
    sandbox: sandbox,
  );
}

String _hexOf(String text) => [
  for (final unit in utf8.encode(text)) unit.toRadixString(16).padLeft(2, '0'),
].join();

void main() {
  group('MTProxy', () {
    Future<(ScriptSandbox, ScriptRun)> configured(
      Map<String, Object?> settings, {
      String? saved,
      bool telegramDown = false,
    }) async {
      final sandbox = _proxy();
      if (saved != null) sandbox.write('data/secret', '$saved\n');
      if (telegramDown) sandbox.write('telegram-down', '');
      final run = await sandbox.runFile(
        _script(
          ServiceContainer.mtProxy,
          'configure_container.sh',
          _varsOf(ServiceContainer.mtProxy, settings),
        ),
      );
      return (sandbox, run);
    }

    String secretOf(ScriptRun run) =>
        readServiceReport(
              ServiceContainer.mtProxy,
              run.stdout,
            )[ServiceSettingKeys.mtProxySecret]!
            as String;

    test('without a secret, makes a new one over the saved one', () async {
      final (sandbox, run) = await configured(const {}, saved: _saved);

      final secret = secretOf(run);
      expect(secret, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(secret, isNot(_saved));
      expect(sandbox.read('data/secret'), '$secret\n');
    }, skip: sandboxSkip);

    test('a secret it is given is the one it keeps', () async {
      final (sandbox, run) = await configured(const {
        ServiceSettingKeys.mtProxySecret: _given,
      }, saved: _saved);

      expect(secretOf(run), _given);
      expect(sandbox.read('data/secret'), '$_given\n');
    }, skip: sandboxSkip);

    test('a secret that is not one is replaced', () async {
      final (_, run) = await configured(const {
        ServiceSettingKeys.mtProxySecret: 'not-a-secret',
      });

      expect(secretOf(run), matches(RegExp(r'^[0-9a-f]{32}$')));
    }, skip: sandboxSkip);

    test('reports links to the address the machine is seen at', () async {
      final (sandbox, run) = await configured(const {
        ServiceSettingKeys.mtProxySecret: _given,
      });

      final report = readServiceReport(ServiceContainer.mtProxy, run.stdout);
      expect(
        report[ServiceSettingKeys.mtProxyTgLink],
        'tg://proxy?server=198.51.100.4&port=443&secret=dd$_given',
      );
      expect(
        report[ServiceSettingKeys.mtProxyTmeLink],
        'https://telegram.me/proxy?server=198.51.100.4&port=443&secret=dd$_given',
      );
      expect(sandbox.read('data/proxy-multi.conf'), startsWith('proxy_for'));
      expect(containerScriptError(run.output), isNull);
    }, skip: sandboxSkip);

    test('fake TLS links carry the domain, and a public host wins', () async {
      final (sandbox, run) = await configured(const {
        ServiceSettingKeys.mtProxySecret: _given,
        ServiceSettingKeys.mtProxyTransportMode:
            ServiceDefaults.transportModeFakeTls,
        ServiceSettingKeys.mtProxyTlsDomain: 'example.org',
        ServiceSettingKeys.mtProxyPublicHost: 'proxy.example.com',
      });

      final secret = 'ee$_given${_hexOf('example.org')}';
      expect(run.stdout, contains('[*] FakeTLS: $secret\n'));
      expect(
        readServiceReport(
          ServiceContainer.mtProxy,
          run.stdout,
        )[ServiceSettingKeys.mtProxyTgLink],
        'tg://proxy?server=proxy.example.com&port=443&secret=$secret',
      );
      expect(sandbox.read('data/mtproxy-meta'), contains('mode=faketls\n'));
    }, skip: sandboxSkip);

    test('keeps every setting in its meta file', () async {
      final (sandbox, _) = await configured(const {});

      expect(
        sandbox
            .read('data/mtproxy-meta')
            .split('\n')
            .where((line) => line.isNotEmpty)
            .map((line) => line.substring(0, line.indexOf('='))),
        [
          'mode',
          'domain',
          'tag',
          'additional',
          'workers_mode',
          'workers',
          'nat_enabled',
          'nat_internal',
          'nat_external',
          'public_host',
        ],
      );
    }, skip: sandboxSkip);

    test('says so, without refusing, when Telegram gave nothing', () async {
      final (_, run) = await configured(const {}, telegramDown: true);

      expect(run.stdout, contains('[!] WARNING:'));
      expect(containerScriptError(run.output), isNull);
    }, skip: sandboxSkip);

    group('starting', () {
      Future<List<String>> proxyArguments(
        Map<String, Object?> settings, {
        bool secret = true,
      }) async {
        final sandbox = _proxy()
          ..stub('mtproto-proxy', r'printf "%s\n" "$@" > "$SANDBOX/proxy"');
        if (secret) sandbox.write('data/secret', '$_given\n');
        await sandbox.runFile(
          _script(
            ServiceContainer.mtProxy,
            'start.sh',
            _varsOf(ServiceContainer.mtProxy, settings),
          ),
        );
        return sandbox.exists('proxy')
            ? sandbox.read('proxy').trimRight().split('\n')
            : const <String>[];
      }

      test('serves every secret with two workers', () async {
        final arguments = await proxyArguments(const {
          ServiceSettingKeys.mtProxyAdditionalSecrets: _saved,
        });

        expect(arguments.take(10), [
          '-u', 'root', '-p', '2398', '-H', '443', //
          '-S', _given, '-S', _saved,
        ]);
        expect(arguments.join(' '), contains('-M 2'));
        expect(arguments.last, 'data/proxy-multi.conf');
      }, skip: sandboxSkip);

      test('names the first IPv4 of the container for NAT', () async {
        final arguments = await proxyArguments(const {});

        expect(
          arguments.join(' '),
          contains('--nat-info 172.18.0.4:198.51.100.4'),
        );
      }, skip: sandboxSkip);

      test('takes the NAT addresses it is given', () async {
        final arguments = await proxyArguments(const {
          ServiceSettingKeys.mtProxyNatEnabled: true,
          ServiceSettingKeys.mtProxyNatInternalIp: '10.0.0.5',
          ServiceSettingKeys.mtProxyNatExternalIp: '203.0.113.7',
        });

        expect(
          arguments.join(' '),
          contains('--nat-info 10.0.0.5:203.0.113.7'),
        );
      }, skip: sandboxSkip);

      test('fake TLS masks as its domain, and workers stop at 19', () async {
        final arguments = await proxyArguments(const {
          ServiceSettingKeys.mtProxyTransportMode:
              ServiceDefaults.transportModeFakeTls,
          ServiceSettingKeys.mtProxyTlsDomain: 'example.org',
          ServiceSettingKeys.mtProxyWorkersMode:
              ServiceDefaults.workersModeManual,
          ServiceSettingKeys.mtProxyWorkers: '64',
        });

        expect(arguments.join(' '), contains('--domain example.org'));
        expect(arguments.join(' '), contains('-M 19'));
      }, skip: sandboxSkip);

      test('without a secret it waits instead of failing', () async {
        expect(await proxyArguments(const {}, secret: false), isEmpty);
      }, skip: sandboxSkip);

      test('fake TLS on its own runs single-process, and says so', () async {
        final arguments = await proxyArguments(const {
          ServiceSettingKeys.mtProxyTransportMode:
              ServiceDefaults.transportModeFakeTls,
        });

        expect(arguments.join(' '), contains('-M 0'));
      }, skip: sandboxSkip);
    });

    group('watching the proxy', () {
      Future<_Watched> watched({
        required int launches,
        int hours = 3,
        Map<int, String> at = const {},
        String list = '',
        bool crash = false,
      }) => _watch(
        _script(
          ServiceContainer.mtProxy,
          'start.sh',
          _varsOf(ServiceContainer.mtProxy, const {}),
        ),
        hours: hours,
        launches: launches,
        at: at,
        list: list,
        crash: crash,
      );

      test(
        'an address that stays leaves the proxy alone',
        () async {
          final watch = await watched(launches: 1);

          expect(watch.launches, hasLength(1));
          expect(watch.run.exitCode, 0);
        },
        skip: sandboxSkip,
        timeout: _simulatedDay,
      );

      test(
        'a new outside address restarts the proxy with it',
        () async {
          final watch = await watched(
            launches: 2,
            at: {2: r'echo 203.0.113.99 > "$SANDBOX/external"'},
          );

          expect(watch.launches, hasLength(2));
          expect(
            watch.launches.first,
            contains('--nat-info 172.18.0.4:198.51.100.4'),
          );
          expect(
            watch.launches.last,
            contains('--nat-info 172.18.0.4:203.0.113.99'),
          );
          expect(watch.stopped, 2);
        },
        skip: sandboxSkip,
        timeout: _simulatedDay,
      );

      test(
        'a day on, a fresh list replaces the old and restarts',
        () async {
          final watch = await watched(
            hours: 3,
            launches: 2,
            list: 'proxy_for 2 149.154.161.144:8888;\n',
            at: {1: _almostADay},
          );

          expect(watch.listRequests, 1);
          expect(watch.list, 'proxy_for 2 149.154.161.144:8888;\n');
          expect(watch.launches, hasLength(2));
        },
        skip: sandboxSkip,
        timeout: _simulatedDay,
      );

      test(
        'a download that is no list is tried again an hour on',
        () async {
          final watch = await watched(
            hours: 4,
            launches: 2,
            list: '<html>rate limited</html>\n',
            at: {
              1: _almostADay,
              3: r'echo "proxy_for 4 91.108.4.1:8888;" > "$SANDBOX/telegram-list"',
            },
          );

          expect(watch.listRequests, 2);
          expect(watch.list, 'proxy_for 4 91.108.4.1:8888;\n');
          expect(watch.launches, hasLength(2));
        },
        skip: sandboxSkip,
        timeout: _simulatedDay,
      );

      test(
        'a proxy that exits takes the script with its code',
        () async {
          final watch = await watched(hours: 100, launches: 1, crash: true);

          expect(watch.run.exitCode, 3);
          expect(watch.launches, hasLength(1));
        },
        skip: sandboxSkip,
        timeout: _simulatedDay,
      );
    });
  });

  group('Telemt', () {
    const fakeTls = <String, Object?>{
      ConfigKeys.port: '8443',
      ServiceSettingKeys.telemtTransportMode:
          ServiceDefaults.transportModeFakeTls,
      ServiceSettingKeys.telemtSecret: _given,
      ServiceSettingKeys.telemtAdditionalSecrets: '$_saved,short',
    };

    Future<(ScriptSandbox, ScriptRun)> configured(
      Map<String, Object?> settings,
    ) async {
      final sandbox = _proxy();
      final run = await sandbox.runFile(
        _script(
          ServiceContainer.telemt,
          'configure_container.sh',
          _varsOf(ServiceContainer.telemt, settings),
        ),
      );
      return (sandbox, run);
    }

    test('links to the host the server is known by, in its mode', () async {
      final (_, run) = await configured(fakeTls);

      final secret = 'ee$_given${_hexOf(ServiceDefaults.tlsDomain)}';
      expect(
        readServiceReport(
          ServiceContainer.telemt,
          run.stdout,
        )[ServiceSettingKeys.telemtTgLink],
        'tg://proxy?server=vpn.example.com&port=8443&secret=$secret',
      );
    }, skip: sandboxSkip);

    test('a standard proxy links with dd', () async {
      final (_, run) = await configured(const {
        ServiceSettingKeys.telemtSecret: _given,
      });

      expect(run.stdout, contains('&port=443&secret=dd$_given\n'));
    }, skip: sandboxSkip);

    test('writes its config with the users that are secrets', () async {
      final (sandbox, _) = await configured(fakeTls);
      final config = sandbox.read('data/config.toml');

      expect(config, contains('[general.modes]\nclassic = false\n'));
      expect(config, contains('secure = false\ntls = true\n'));
      expect(config, contains('port = 8443\n'));
      expect(config, contains('"amnezia" = "$_given"\n'));
      expect(config, contains('extra_1 = "$_saved"\n'));
      expect(config, isNot(contains('short')));
      expect(config, contains('tls_front_dir = "data/tlsfront"'));
      expect(sandbox.read('data/secret'), '$_given\n');
      expect(sandbox.exists('data/tlsfront'), isTrue);
    }, skip: sandboxSkip);

    test('starts telemt on its config, or waits for one', () async {
      final sandbox = _proxy()
        ..stub('telemt', r'echo "$@" > "$SANDBOX/telemt"');
      final script = _script(ServiceContainer.telemt, 'start.sh', const {});

      await sandbox.runFile(script);
      expect(sandbox.exists('telemt'), isFalse);

      sandbox.write('data/config.toml', '[general]\n');
      await sandbox.runFile(script);
      expect(sandbox.read('telemt').trim(), 'data/config.toml');
    }, skip: sandboxSkip);
  });

  group('TProxy', () {
    const settings = <String, Object?>{
      ServiceSettingKeys.tProxyHostname: 'proxy.example.com',
      ServiceSettingKeys.tProxyAcmeEmail: 'admin@example.com',
      ServiceSettingKeys.tProxySecret: _given,
    };

    Future<(ScriptSandbox, ScriptRun)> configured(
      Map<String, Object?> settings,
    ) async {
      final sandbox = _proxy()
        ..stub('openssl', r'sha256sum | sed "s/ .*/ *stdin/"');
      final run = await sandbox.runFile(
        _script(
          ServiceContainer.tProxy,
          'configure_container.sh',
          _varsOf(ServiceContainer.tProxy, settings),
        ),
      );
      return (sandbox, run);
    }

    test('without an e-mail it refuses before writing anything', () async {
      final (sandbox, run) = await configured(const {
        ServiceSettingKeys.tProxyHostname: 'proxy.example.com',
      });

      expect(run.exitCode, 1);
      expect(containerScriptError(run.output), startsWith('[!] ERROR:'));
      expect(sandbox.exists('data/secret'), isFalse);
    }, skip: sandboxSkip);

    test('reports the web proxy links for its host', () async {
      final (_, run) = await configured(settings);

      final report = readServiceReport(ServiceContainer.tProxy, run.stdout);
      expect(report[ServiceSettingKeys.tProxySecret], _given);
      expect(
        report[ServiceSettingKeys.tProxyTgLink],
        'tg://webproxy?server=proxy.example.com&secret=$_given',
      );
      expect(containerScriptError(run.output), isNull);
    }, skip: sandboxSkip);

    test('writes the meta, the profiles, the server and Caddy', () async {
      final (sandbox, _) = await configured(settings);

      expect(
        sandbox.read('data/tproxy-meta'),
        'hostname=proxy.example.com\nemail=admin@example.com\n'
        'carrier=https\nworkers=1\nhttp_port=80\nhttps_port=443\n',
      );
      final profiles = jsonDecode(sandbox.read('data/profiles.json')) as Map;
      expect(profiles['profiles'], [
        {
          'name': 'default',
          'secret': _given,
          'backend': '127.0.0.1:2398',
          'carrier_mode': 'https',
        },
      ]);
      expect(jsonDecode(sandbox.read('data/config.json')), {
        'public_hostname': 'proxy.example.com',
        'listen': '127.0.0.1:8080',
        'admin_listen': '127.0.0.1:8081',
        'public_dir': 'data/site',
        'profiles_file': 'data/profiles.json',
        'enable_pprof': false,
      });
      final caddy = sandbox.read('data/Caddyfile');
      expect(caddy, contains('\ttls admin@example.com\n'));
      expect(caddy, contains('proxy.example.com {\n'));
      expect(caddy, contains('reverse_proxy 127.0.0.1:8080'));
    }, skip: sandboxSkip);

    test('marks its decoy page with this install\'s own mark', () async {
      final (first, _) = await configured(settings);
      final (second, _) = await configured({
        ...settings,
        ServiceSettingKeys.tProxySecret: _saved,
      });

      String markOf(ScriptSandbox sandbox) =>
          RegExp(r'ref ([0-9a-f]{12})<')
              .firstMatch(sandbox.read('data/site/index.html'))!
              .group(1)!;
      expect(markOf(first), isNot(markOf(second)));
      expect(
        first.read('data/site/index.html'),
        contains('<h2>proxy.example.com</h2>'),
      );
    }, skip: sandboxSkip);

    group('starting', () {
      /// [natAddress] is what the installer gives TProxy for the server's
      /// address: the IPv4 address it was given, or nothing for a name.
      Future<ScriptSandbox> started(String natAddress) async {
        final sandbox = _proxy()
          // Its exit stops the other two, so it outlasts their calls.
          ..stub('mtproto-proxy', '''
printf "%s\\n" "\$@" > "\$SANDBOX/proxy"
${_until(r'[ -s "$SANDBOX/tproxy-server.calls" ] && [ -s "$SANDBOX/caddy.calls" ]')}''')
          ..recorder('tproxy-server')
          ..recorder('caddy')
          ..write('data/secret', '$_given\n')
          ..write('data/tproxy-meta', 'workers=3\n');
        await sandbox.runFile(
          _script(ServiceContainer.tProxy, 'start.sh', {
            ..._varsOf(ServiceContainer.tProxy, settings),
            r'$SERVER_IP_ADDRESS': natAddress,
          }),
        );
        return sandbox;
      }

      test('the server\'s own address is the outside of the NAT', () async {
        final sandbox = await started('203.0.113.7');

        final arguments = sandbox.read('proxy').trimRight().split('\n');
        expect(
          arguments.join(' '),
          contains('--nat-info 172.18.0.4:203.0.113.7'),
        );
        expect(arguments.join(' '), contains('-M 3'));
        expect(sandbox.calls('tproxy-server'), ['-config data/config.json']);
        expect(sandbox.calls('caddy'), [
          'run --config data/Caddyfile --adapter caddyfile',
        ]);
      }, skip: sandboxSkip);

      test('a server known by name asks the outside', () async {
        final sandbox = await started('');

        expect(sandbox.read('proxy'), contains('172.18.0.4:198.51.100.4'));
      }, skip: sandboxSkip);
    });

    group('watching the proxy', () {
      Future<_Watched> watched({
        required int launches,
        int hours = 3,
        Map<int, String> at = const {},
        String list = '',
      }) => _watch(
        _script(ServiceContainer.tProxy, 'start.sh', {
          ..._varsOf(ServiceContainer.tProxy, settings),
          r'$SERVER_IP_ADDRESS': '',
        }),
        hours: hours,
        launches: launches,
        at: at,
        list: list,
      );

      test(
        'a new outside address restarts the proxy alone',
        () async {
          final watch = await watched(
            launches: 2,
            at: {2: r'echo 203.0.113.99 > "$SANDBOX/external"'},
          );

          expect(watch.launches, hasLength(2));
          expect(
            watch.launches.last,
            contains('--nat-info 172.18.0.4:203.0.113.99'),
          );
          expect(watch.sandbox.calls('tproxy-server'), hasLength(1));
          expect(watch.sandbox.calls('caddy'), hasLength(1));
          expect(watch.stopped, 2);
          expect(watch.run.exitCode, 0);
        },
        skip: sandboxSkip,
        timeout: _simulatedDay,
      );

      test(
        'a day on, a fresh list replaces the old and restarts',
        () async {
          final watch = await watched(
            hours: 3,
            launches: 2,
            list: 'proxy_for 2 149.154.161.144:8888;\n',
            at: {1: _almostADay},
          );

          expect(watch.list, 'proxy_for 2 149.154.161.144:8888;\n');
          expect(watch.launches, hasLength(2));
        },
        skip: sandboxSkip,
        timeout: _simulatedDay,
      );
    });
  });

  group('SOCKS5', () {
    Future<String> configWith(Map<String, Object?> settings) async {
      final sandbox = ScriptSandbox.create();
      await sandbox.runFile(
        _script(
          ServiceContainer.socks5Proxy,
          'configure_container.sh',
          _varsOf(ServiceContainer.socks5Proxy, settings),
        ),
      );
      return sandbox.read('usr/local/3proxy/conf/3proxy.cfg');
    }

    test('an account becomes a user line and strong auth', () async {
      final config = await configWith(const {
        ConfigKeys.userName: 'proxy_user',
        ConfigKeys.password: 'hunter2',
      });

      expect(config, contains('\nusers proxy_user:CL:hunter2\n'));
      expect(config, contains('\nauth strong\n'));
      expect(config, contains('\nsocks -p38080\n'));
    }, skip: sandboxSkip);

    test('keeps no connection log and removes one kept before', () async {
      const logs = 'usr/local/3proxy/logs';
      final sandbox = ScriptSandbox.create()
        ..write('$logs/3proxy.log', 'user client host\n')
        ..write('$logs/3proxy.log.20261201', 'user client host\n');
      await sandbox.runFile(
        _script(
          ServiceContainer.socks5Proxy,
          'configure_container.sh',
          _varsOf(ServiceContainer.socks5Proxy, const {}),
        ),
      );

      final config = sandbox.read('usr/local/3proxy/conf/3proxy.cfg');
      expect(config, isNot(contains('\nlog')));
      expect(sandbox.exists('$logs/3proxy.log'), isFalse);
      expect(sandbox.exists('$logs/3proxy.log.20261201'), isFalse);
    }, skip: sandboxSkip);

    test('no account is no password, and the deny lines still hold', () async {
      final config = await configWith(const {});

      expect(config, isNot(contains('users')));
      expect(config, contains('\nauth iponly\n'));
    }, skip: sandboxSkip);

    test('private networks are denied before the rest is allowed', () async {
      final lines = (await configWith(const {})).trim().split('\n');
      final auth = lines.indexWhere((line) => line.startsWith('auth '));

      expect(lines[auth + 1], startsWith('deny * * '));
      expect(lines[auth + 1], contains('169.254.0.0/16,172.16.0.0/12'));
      expect(lines[auth + 2], startsWith('deny * * '));
      expect(lines[auth + 2], contains('fc00::/7'));
      expect(lines[auth + 3], 'allow *');
      expect(lines[auth + 4], startsWith('socks '));
    }, skip: sandboxSkip);

    test('starts 3proxy on its config', () async {
      final sandbox = ScriptSandbox.create()
        ..stub('3proxy', r'echo "$@" > "$SANDBOX/proxy"');

      await sandbox.runFile(
        _script(ServiceContainer.socks5Proxy, 'start.sh', const {}),
      );

      expect(sandbox.read('proxy').trim(), 'usr/local/3proxy/conf/3proxy.cfg');
    }, skip: sandboxSkip);
  });

  group('the Tor site', () {
    final script = _script(
      ServiceContainer.torWebsite,
      'configure_container.sh',
      const {},
    );

    test('waits for the address and prints only it', () async {
      final sandbox = ScriptSandbox.create()
        ..stub('sleep', r'''
echo x >> "$SANDBOX/slept"
if [ "$(wc -l < "$SANDBOX/slept")" -ge 3 ]; then
  mkdir -p "$SANDBOX/var/lib/tor/hidden_service"
  echo abcdefghijklmnopqrstuvwxyz234567abcdefghijklmnopqrstuvwx.onion > "$SANDBOX/var/lib/tor/hidden_service/hostname"
fi''');

      final run = await sandbox.runFile(script, interpreter: 'bash');

      expect(readServiceReport(ServiceContainer.torWebsite, run.output), {
        ServiceSettingKeys.site:
            'abcdefghijklmnopqrstuvwxyz234567abcdefghijklmnopqrstuvwx.onion',
      });
    }, skip: sandboxSkip);

    test('gives up after a minute with nothing printed', () async {
      final sandbox = ScriptSandbox.create()..recorder('sleep');

      final run = await sandbox.runFile(script, interpreter: 'bash');

      expect(run.output, isEmpty);
      expect(sandbox.calls('sleep'), hasLength(60));
    }, skip: sandboxSkip);
  });

  group('the resolver', () {
    final dockerfile = File('assets/server_scripts/dns/Dockerfile')
        .readAsStringSync();
    final command = (jsonDecode(
      RegExp(
        r'^CMD (\[.*\])$',
        multiLine: true,
      ).firstMatch(dockerfile)!.group(1)!,
    ) as List).cast<String>();
    const data = 'opt/unbound/etc/unbound/verqis';

    Future<ScriptSandbox> started({
      bool forward = false,
      bool serve = false,
    }) async {
      final sandbox = ScriptSandbox.create()
        ..recorder('unbound')
        ..recorder('nc')
        ..write(
          'opt/unbound/etc/unbound/upstream.default',
          forwardingToCloudflare,
        );
      if (forward) sandbox.write('$data/forward/upstream.conf', '');
      if (serve) {
        sandbox.write(
          '$data/managed-rules/serve',
          '#!/bin/sh\necho rules\n',
          executable: true,
        );
      }
      await sandbox.runHost(
        command[2].replaceAll('/opt/unbound', 'opt/unbound'),
      );
      return sandbox;
    }

    test('is started by tini', () {
      expect(dockerfile, contains('ENTRYPOINT ["tini", "--"]'));
      expect(command.take(2), ['/bin/sh', '-c']);
    });

    test('a volume without forward/ gets the default forwarding', () async {
      final sandbox = await started();

      expect(
        sandbox.read('$data/forward/upstream.conf'),
        forwardingToCloudflare,
      );
      expect(sandbox.calls('unbound'), [
        '-d -c opt/unbound/etc/unbound/unbound.conf',
      ]);
    }, skip: sandboxSkip);

    test('recursion chosen before is left as it is', () async {
      final sandbox = await started(forward: true);

      expect(sandbox.read('$data/forward/upstream.conf'), isEmpty);
    }, skip: sandboxSkip);

    test('the rule set is answered where the volume has a server', () async {
      final sandbox = await started(serve: true);

      expect(sandbox.calls('nc'), [
        '-lk -s 172.29.172.254 -p 8453 -e $data/managed-rules/serve',
      ]);
      expect(sandbox.calls('unbound'), hasLength(1));
    }, skip: sandboxSkip);

    test('and nothing listens for it where there is none', () async {
      expect((await started()).calls('nc'), isEmpty);
    }, skip: sandboxSkip);
  });

  group('running the service containers', () {
    /// The resolver first asks after an older client's volume, which these
    /// leave out: a recorder answers that both are there.
    Future<List<String>> dockerCalls(
      ServiceContainer service,
      Map<String, Object?> settings,
    ) async {
      final sandbox = ScriptSandbox.create()
        ..passwordlessSudo()
        ..recorder('docker');
      await sandbox.runHost(
        replaceVars(
          File('assets/server_scripts/${service.scriptFolder}/run_container.sh')
              .readAsStringSync(),
          _varsOf(service, settings),
        ),
      );
      return [
        for (final call in sandbox.calls('docker'))
          if (!call.startsWith('volume inspect ')) call,
      ];
    }

    Future<List<String>> resolverCalls({required bool copies}) async {
      final sandbox = ScriptSandbox.create()
        ..passwordlessSudo()
        ..stub('docker', '''
echo "\$*" >> "\$SANDBOX/docker.calls"
case "\$*" in
  'volume inspect amnezia-dns-data') exit 0 ;;
  'volume inspect verqis-dns-data') exit 1 ;;
  'run --rm '*) exit ${copies ? 0 : 1} ;;
esac
exit 0''');
      await sandbox.runHost(
        replaceVars(
          File('assets/server_scripts/dns/run_container.sh').readAsStringSync(),
          _varsOf(ServiceContainer.amneziaDns, const {}),
        ),
      );
      return sandbox.calls('docker');
    }

    test("the resolver moves an older client's volume over first", () async {
      final calls = await resolverCalls(copies: true);

      expect(
        calls,
        contains(
          startsWith(
            'run --rm --entrypoint sh -v amnezia-dns-data:/from '
            '-v verqis-dns-data:/to amnezia-dns -c cp -a /from/. /to/',
          ),
        ),
      );
      expect(calls, contains('volume rm amnezia-dns-data'));
      expect(calls.last, startsWith('run -d '));
      expect(
        calls.last,
        contains('-v verqis-dns-data:/opt/unbound/etc/unbound/verqis'),
      );
    }, skip: sandboxSkip);

    test(
      'a volume that did not copy over is dropped, the old one kept',
      () async {
        final calls = await resolverCalls(copies: false);

        expect(calls, contains('volume rm verqis-dns-data'));
        expect(calls, isNot(contains('volume rm amnezia-dns-data')));
      },
      skip: sandboxSkip,
    );

    test('every one runs detached, restarts and keeps no log', () async {
      for (final service in ServiceContainer.values) {
        final run = (await dockerCalls(service, const {})).single;
        expect(run, startsWith('run -d --restart always --log-driver none '));
        expect(
          run,
          contains('--name ${service.wireName} ${service.wireName}'),
          reason: service.name,
        );
      }
    }, skip: sandboxSkip);

    test('SFTP takes its account as the container command', () async {
      final run = (await dockerCalls(ServiceContainer.sftp, const {
        ConfigKeys.userName: 'archive',
        ConfigKeys.password: 'kept',
      })).single;

      expect(run, contains('-p 222:22/tcp'));
      expect(run, endsWith('amnezia-sftp archive:kept:::upload'));
    }, skip: sandboxSkip);

    test('TProxy publishes both ports onto its volume', () async {
      final run = (await dockerCalls(ServiceContainer.tProxy, const {})).single;

      expect(run, contains('-p 80:80/tcp -p 443:443/tcp'));
      expect(run, contains('-v amnezia-tproxy-data:/data'));
    }, skip: sandboxSkip);

    test('the Telegram proxies keep their data in a volume', () async {
      expect(
        (await dockerCalls(ServiceContainer.mtProxy, const {})).single,
        contains('-p 443:443/tcp -v amnezia-mtproxy-data:/data'),
      );
      expect(
        (await dockerCalls(ServiceContainer.telemt, const {})).single,
        contains(
          '--ulimit nofile=65536:65536 -p 443:443/tcp -v amnezia-telemt-data:/data',
        ),
      );
    }, skip: sandboxSkip);

    test('the resolver sits at its address on its network', () async {
      expect(
        (await dockerCalls(ServiceContainer.amneziaDns, const {})).single,
        contains(
          '--network amnezia-dns-net --ip 172.29.172.254 '
          '-v verqis-dns-data:/opt/unbound/etc/unbound/verqis',
        ),
      );
    }, skip: sandboxSkip);
  });
}
