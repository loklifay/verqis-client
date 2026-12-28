// Runs the OpenSSH interop tests of `packages/dartssh2` against a real sshd in
// a container, reachable on the loopback alone.
//
//   dart tool/ssh_interop.dart

import 'dart:io';

import 'script_support.dart';

const String _image = 'verqis-ssh-interop';
const String _package = 'packages/dartssh2';
const String _tests = 'test/src/integration/openssh_interop_test.dart';

const int _port = 2222;

Future<void> main() async {
  await run('dart', const <String>[
    'tool/nested_packages.dart',
    _package,
  ], runInShell: true);
  await run('docker', const <String>[
    'build',
    '--tag',
    _image,
    'tool/ssh_interop',
  ]);

  final container = '$_image-$pid';
  final started = await Process.run('docker', <String>[
    'run',
    '--detach',
    '--name',
    container,
    '--publish',
    '127.0.0.1:$_port:$_port',
    _image,
  ]);
  var passed = false;
  try {
    stderr.write(started.stderr);
    passed = started.exitCode == 0 && await _answers() && await _test();
    if (!passed) {
      final log = await Process.run('docker', <String>['logs', container]);
      stderr.write('sshd:\n${log.stdout}${log.stderr}');
    }
  } finally {
    await Process.run('docker', <String>['rm', '--force', container]);
  }
  if (!passed) fail('The SSH client does not agree with OpenSSH.');
}

/// Docker's proxy accepts before sshd listens, so only a banner counts.
Future<bool> _answers() async {
  for (var attempt = 0; attempt < 30; attempt++) {
    try {
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, _port);
      try {
        final banner = await socket.first.timeout(const Duration(seconds: 2));
        if (String.fromCharCodes(banner).startsWith('SSH-2.0-')) return true;
      } finally {
        socket.destroy();
      }
    } on Object {
      // Not up yet.
    }
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  stderr.writeln('No sshd on 127.0.0.1:$_port.');
  return false;
}

/// `--run-skipped`: the group skips itself without a variable this run has no
/// need of.
Future<bool> _test() async {
  final tests = await Process.start(
    'dart',
    const <String>['test', '--run-skipped', '--reporter=expanded', _tests],
    workingDirectory: _package,
    runInShell: true,
    mode: ProcessStartMode.inheritStdio,
  );
  return await tests.exitCode == 0;
}
