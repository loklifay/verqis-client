import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/ssh/script_vars.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';

import '../server_script_sandbox.dart';

String _script(String name) =>
    File('assets/server_scripts/$name').readAsStringSync();

/// The host scripts the installer runs around the container, each on a
/// machine of stubs.
void main() {
  final vars = baseVars(
    hostName: '203.0.113.10',
    container: DockerContainer.awg2,
  );

  group('preparing the host', () {
    final script = replaceVars(
      _script('prepare_host.sh'),
      vars,
    ).replaceAll('/opt/amnezia', 'opt/amnezia');

    /// `docker` that knows the network once it has been created.
    ScriptSandbox host() => ScriptSandbox.create()
      ..passwordlessSudo()
      ..recorder('chown')
      ..stub('id', r'[ "$1" = -un ] && echo deploy || echo deploy')
      ..stub('docker', r'''
echo "$*" >> "$SANDBOX/docker.calls"
case "$1 $2" in
  "network inspect") [ -f "$SANDBOX/network" ] ;;
  "network create") touch "$SANDBOX/network" ;;
esac''');

    test('makes the container directory the account\'s own', () async {
      final sandbox = host();

      await sandbox.runHost(script);

      expect(sandbox.exists('opt/amnezia/amnezia-awg2'), isTrue);
      expect(sandbox.calls('chown'), [
        'deploy:deploy opt/amnezia/amnezia-awg2',
      ]);
    }, skip: sandboxSkip);

    test('creates the resolver network once and leaves it after', () async {
      final sandbox = host();

      final first = await sandbox.runHost(script);
      final second = await sandbox.runHost(script);

      expect(
        sandbox
            .calls('docker')
            .where((call) => call.startsWith('network create')),
        [
          'network create --driver bridge --subnet 172.29.172.0/24 '
              '--opt com.docker.network.bridge.name=amn0 amnezia-dns-net',
        ],
      );
      expect(first.exitCode, 0);
      expect(second.exitCode, 0);
    }, skip: sandboxSkip);
  });

  group('building the image', () {
    test('builds afresh from the container directory', () async {
      final sandbox = ScriptSandbox.create()
        ..passwordlessSudo()
        ..recorder('docker');

      await sandbox.runHost(replaceVars(_script('build_container.sh'), vars));

      expect(sandbox.calls('docker'), [
        'build --no-cache --pull --force-rm -t amnezia-awg2 '
            '/opt/amnezia/amnezia-awg2',
      ]);
    }, skip: sandboxSkip);
  });

  group('installing conntrack', () {
    final script = _script('install_conntrack.sh')
        .replaceAll('/usr/sbin/conntrack', 'nowhere/conntrack')
        .replaceAll('/sbin/conntrack', 'nowhere/conntrack');

    test('is one command, as the client cuts it', () {
      expect(splitScript(script), hasLength(1));
    });

    test('a machine that has it is left alone', () async {
      final sandbox = ScriptSandbox.create()
        ..passwordlessSudo()
        ..recorder('apt-get')
        ..stub('conntrack', 'exit 0');

      final run = await sandbox.runHost(script);

      expect(sandbox.calls('apt-get'), isEmpty);
      expect(run.exitCode, 0);
    }, skip: sandboxSkip);

    for (final (manager, package) in [
      ('apt-get', 'conntrack'),
      ('dnf', 'conntrack-tools'),
      ('pacman', 'conntrack-tools'),
    ]) {
      test('$manager installs $package', () async {
        final sandbox = ScriptSandbox.create()
          ..passwordlessSudo()
          ..recorder(manager);

        await sandbox.runHost(script);

        expect(sandbox.calls(manager).last, endsWith(' $package'));
      }, skip: sandboxSkip);
    }

    test('a machine without a manager is told and not failed', () async {
      final run = await ScriptSandbox.create().runHost(script);

      expect(run.stdout, contains('Packet manager not found'));
      expect(run.exitCode, 0);
    }, skip: sandboxSkip);
  });

  group('checking the connection', () {
    test('asks the system a question that changes nothing', () async {
      final sandbox = ScriptSandbox.create()..recorder('uname');

      final run = await sandbox.runHost(_script('check_connection.sh'));

      expect(sandbox.calls('uname'), ['-a']);
      expect(run.exitCode, 0);
    }, skip: sandboxSkip);
  });
}
