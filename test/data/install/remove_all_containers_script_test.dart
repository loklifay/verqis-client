import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../server_script_sandbox.dart';

/// `docker` that keeps its containers, images, volumes and networks in files
/// and records what it is asked to remove. Images are listed only in the
/// format both Docker and podman print, any other gets podman's `table`.
const String _docker = r'''
echo "$*" >> "$SANDBOX/docker.calls"
case "$1 $2" in
  "ps -a") cat "$SANDBOX/containers" ;;
  "images -a")
    if [ "$4" = '{{.ID}} {{.Repository}}:{{.Tag}}' ]; then cat "$SANDBOX/images"; else echo table; fi ;;
  "volume ls") cat "$SANDBOX/volumes" ;;
esac
exit 0''';

void main() {
  group('clearing the machine', () {
    final script = File('assets/server_scripts/remove_all_containers.sh')
        .readAsStringSync()
        .replaceAll('/opt/amnezia', 'opt/amnezia')
        .replaceAll('/opt/verqis', 'opt/verqis');

    Future<ScriptSandbox> cleared() async {
      final sandbox = ScriptSandbox.create()
        ..passwordlessSudo()
        ..stub('docker', _docker)
        ..write(
          'containers',
          'amnezia-awg2\namnezia-xray\namnezia-dns\nverqis-patches\n'
              'amnezia-patches\namnezia-awg-alt\nverqis-awg-alt\n'
              'verqis-awg-alt-pre-rebuild\n'
              'amnezia-awg2-pre-rebuild\nverqis-awg-alt-unfinished\n'
              'amnezia-xray-unfinished\nnginx\nmy-amnezia-notes\n'
              'verqis-notes\n',
        )
        ..write(
          'images',
          '1a2b amnezia-awg2:latest\n3c4d localhost/amnezia-xray:latest\n'
              '5e6f amnezia-dns:latest\n7a8b nginx:latest\n'
              '9c0d docker.io/library/alpine:3\n'
              '1e2f verqis-awg-alt:latest\n',
        )
        ..write(
          'volumes',
          'amnezia-xray-data\namnezia-dns-data\nverqis-dns-data\n'
              'amnezia-mtproxy-data\nnginx-cache\n',
        )
        ..write('opt/amnezia/amnezia-awg2/Dockerfile', 'FROM scratch\n')
        ..write('opt/verqis/host-patches/00-host-tuning.sh', '#!/bin/sh\n');
      await sandbox.runHost(script);
      return sandbox;
    }

    test('removes every container of the set and the patch agent, under '
        'the names older clients gave them too', () async {
      final calls = (await cleared()).calls('docker');

      expect(
        calls.where((call) => call.startsWith('rm ')),
        unorderedEquals([
          'rm -fv amnezia-awg2',
          'rm -fv amnezia-xray',
          'rm -fv amnezia-dns',
          'rm -fv verqis-patches',
          'rm -fv amnezia-patches',
          'rm -fv amnezia-awg-alt',
          'rm -fv verqis-awg-alt',
          'rm -fv verqis-awg-alt-pre-rebuild',
          'rm -fv amnezia-awg2-pre-rebuild',
          'rm -fv verqis-awg-alt-unfinished',
          'rm -fv amnezia-xray-unfinished',
        ]),
      );
      expect(calls, contains('stop amnezia-awg2'));
    }, skip: sandboxSkip);

    test('leaves a container of the owner alone', () async {
      final calls = (await cleared()).calls('docker');

      expect(calls, isNot(contains(contains('nginx'))));
      expect(calls, isNot(contains(contains('my-amnezia-notes'))));
      expect(calls, isNot(contains(contains('verqis-notes'))));
    }, skip: sandboxSkip);

    test('removes the images, listed so that podman can list them', () async {
      final calls = (await cleared()).calls('docker');

      expect(calls.where((call) => call.startsWith('rmi ')), [
        'rmi amnezia-awg2:latest',
        'rmi localhost/amnezia-xray:latest',
        'rmi amnezia-dns:latest',
        'rmi verqis-awg-alt:latest',
      ]);
    }, skip: sandboxSkip);

    test('removes the volumes, the network and the directory', () async {
      final sandbox = await cleared();
      final calls = sandbox.calls('docker');

      expect(calls.where((call) => call.startsWith('volume rm ')), [
        'volume rm amnezia-xray-data',
        'volume rm amnezia-dns-data',
        'volume rm verqis-dns-data',
        'volume rm amnezia-mtproxy-data',
      ]);
      expect(calls, contains('network rm amnezia-dns-net'));
      expect(sandbox.exists('opt/amnezia'), isFalse);
      expect(sandbox.exists('opt/verqis'), isFalse);
    }, skip: sandboxSkip);

    test('an empty machine is no failure', () async {
      final sandbox = ScriptSandbox.create()
        ..passwordlessSudo()
        ..stub('docker', _docker)
        ..write('containers', '')
        ..write('images', '')
        ..write('volumes', '');

      final run = await sandbox.runHost(script);

      expect(run.exitCode, 0);
      expect(run.stderr, isEmpty);
    }, skip: sandboxSkip);
  });

  group('removing one container', () {
    final script = File('assets/server_scripts/remove_container.sh')
        .readAsStringSync()
        .replaceAll(r'$CONTAINER_NAME', 'amnezia-xray');

    test('takes the container and its image and keeps its volume', () async {
      final sandbox = ScriptSandbox.create()
        ..passwordlessSudo()
        ..recorder('docker');

      await sandbox.runHost(script);

      expect(sandbox.calls('docker'), [
        'stop amnezia-xray',
        'rm -fv amnezia-xray',
        'rmi amnezia-xray',
      ]);
    }, skip: sandboxSkip);

    test('a container that is not there is no failure', () async {
      final sandbox = ScriptSandbox.create()
        ..passwordlessSudo()
        ..stub(
          'docker',
          r'echo "Error response from daemon: No such container: $2" >&2; exit 1',
        );

      final run = await sandbox.runHost(script);

      expect(run.output, isEmpty);
    }, skip: sandboxSkip);
  });
}
