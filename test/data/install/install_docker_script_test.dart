import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/docker_output.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';

import '../server_script_sandbox.dart';

/// `install_docker.sh` on machines made of stubs, read the way the installer
/// reads it.
void main() {
  final String script = File('assets/server_scripts/install_docker.sh')
      .readAsStringSync()
      .replaceAll('/etc/os-release', 'os-release')
      .replaceAll('/sys/module/apparmor', 'apparmor');

  /// A machine where [manager] is the package manager and `docker`, when
  /// [docker] is, answers `docker info` only where [answers].
  ScriptSandbox machine(
    String? manager, {
    bool docker = true,
    bool answers = true,
  }) {
    final sandbox = ScriptSandbox.create()
      ..passwordlessSudo()
      ..instantSleep()
      ..recorder('systemctl')
      ..stub('which', 'exit 0')
      ..stub('fuser', 'exit 1')
      ..stub('lsof', 'exit 0')
      ..stub('uname', r'[ "$1" = -s ] && echo Linux || echo 6.8.0-51-generic')
      ..write('os-release', 'ID=ubuntu\n');
    if (manager != null) sandbox.recorder(manager);
    if (docker) {
      sandbox.stub('docker', '''
case "\$1" in
  info) ${answers ? 'exit 0' : 'exit 1'} ;;
  --version) echo "Docker version 27.5.1, build 9f9e405" ;;
esac''');
    } else {
      sandbox.absent('docker');
    }
    return sandbox;
  }

  test('is one command, as the client cuts it', () {
    expect(splitScript(script), hasLength(1));
  });

  test('a fresh Ubuntu gets Docker and says which kernel it runs', () async {
    final sandbox = machine('apt-get', docker: false);
    sandbox.stub('apt-get', r'''
echo "$*" >> "$SANDBOX/apt-get.calls"
case "$*" in
  *--install-recommends*docker.io*)
    printf '#!/bin/sh\n[ "$1" = --version ] && echo "Docker version 27.5.1, build 9f9e405"\nexit 0\n' > "$SANDBOX/bin/docker" ;;
esac''');

    final run = await sandbox.runHost(script);

    expect(sandbox.calls('apt-get'), [
      'update -y -q',
      'install -s docker.io',
      'install -y -q --install-recommends docker.io',
    ]);
    expect(sandbox.calls('systemctl'), ['enable docker', 'start docker']);
    expect(run.stdout.trimRight().split('\n').last, 'Linux 6.8.0-51-generic');
    expect(run.output, isNot(contains('lock')));
    expect(dockerInstallFailure(run.output, needsModernKernel: true), isNull);
  }, skip: sandboxSkip);

  test('a docker package that brings podman is refused', () async {
    final sandbox = machine('dnf', docker: false);
    sandbox.stub('dnf', r'''
echo "$*" >> "$SANDBOX/dnf.calls"
case "$*" in
  *--assumeno*) echo " podman-docker noarch 5.2.2 appstream"; echo " podman x86_64 5.2.2 appstream"; exit 1 ;;
esac''');

    final run = await sandbox.runHost(script);

    expect(run.stdout, contains('Container runtime is not supported\n'));
    expect(run.exitCode, 1);
    expect(
      sandbox.calls('dnf').where((call) => call.startsWith('install -y')),
      isEmpty,
    );
    expect(
      dockerInstallFailure(run.output, needsModernKernel: false),
      const ServerFailure(ServerFailureReason.unsupportedDistribution),
    );
  }, skip: sandboxSkip);

  test('podman behind the docker shim that answers is left as it is', () async {
    final sandbox = machine('apt-get');

    final run = await sandbox.runHost(script);

    expect(sandbox.calls('apt-get'), isEmpty);
    expect(sandbox.calls('systemctl'), isEmpty);
    expect(dockerInstallFailure(run.output, needsModernKernel: false), isNull);
  }, skip: sandboxSkip);

  test('a runtime that does not answer is started, then reported', () async {
    final sandbox = machine('apt-get', answers: false)
      ..recorder('systemctl', exitCode: 1);

    final run = await sandbox.runHost(script);

    expect(sandbox.calls('systemctl'), ['start docker', 'start podman.socket']);
    expect(run.stdout, contains('Container runtime service not running\n'));
    expect(
      dockerInstallFailure(run.output, needsModernKernel: false),
      const ServerFailure(ServerFailureReason.dockerNotRunning),
    );
  }, skip: sandboxSkip);

  test('the tools the later checks use are brought along', () async {
    final sandbox = machine('apt-get')
      ..absent('fuser')
      ..absent('lsof');

    await sandbox.runHost(
      script
          .replaceAll('/usr/sbin/', 'nowhere/')
          .replaceAll('/sbin/', 'nowhere/'),
    );

    expect(sandbox.calls('apt-get'), [
      'update -y -q',
      'install -y -q psmisc lsof',
    ]);
  }, skip: sandboxSkip);

  test('a machine without a manager it knows stops at once', () async {
    final sandbox = machine(null);

    final run = await sandbox.runHost(script);

    expect(run.stdout, 'Packet manager not found\n');
    expect(run.exitCode, 1);
  }, skip: sandboxSkip);
}
