/// Runs the server scripts in a POSIX shell on this machine, with every
/// program they reach for stood in for by a stub under `bin`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';

import 'posix_shell.dart';

/// What a script said on both streams, and how its last command exited.
typedef ScriptRun = ({String stdout, String stderr, int exitCode});

extension ScriptRunOutput on ScriptRun {
  /// Both streams, as the client reads them.
  String get output => '${this.stdout}${this.stderr}';
}

/// Commands run from the sandbox, so tests give scripts relative paths.
/// `command -v` sees only the stubs, so the host's tools never leak in.
final class ScriptSandbox {
  ScriptSandbox._(this.directory, this._shell);

  /// Removed when the test ends. Tests skip via [sandboxSkip] without a shell.
  static ScriptSandbox create() {
    final shell = posixShell();
    if (shell == null) throw StateError('no POSIX shell on this machine');
    final directory = Directory.systemTemp.createTempSync('server-script');
    addTearDown(() => directory.deleteSync(recursive: true));
    Directory('${directory.path}/bin').createSync();
    return ScriptSandbox._(directory, shell);
  }

  final Directory directory;
  final String _shell;

  /// A program on the path. [body] runs under `sh` with `$SANDBOX` set.
  void stub(String name, String body) {
    write('bin/$name', '#!/bin/sh\n$body\n', executable: true);
  }

  /// A stub that appends its arguments to `<name>.calls` and exits [exitCode].
  void recorder(String name, {int exitCode = 0, String then = ''}) => stub(
    name,
    'echo "\$*" >> "\$SANDBOX/$name.calls"\n$then\nexit $exitCode',
  );

  /// A program the machine does not have: `command -v` misses it, and calling
  /// it fails the way the shell would.
  void absent(String name) =>
      stub(name, '# absent\necho "sh: 1: $name: not found" >&2\nexit 127');

  /// `sudo` that drops its options, `-u` with its user, and runs the rest.
  void passwordlessSudo() => stub('sudo', r'''
echo "$*" >> "$SANDBOX/sudo.calls"
while [ $# -gt 0 ]; do
  case $1 in
    -u) shift 2 ;;
    -k) exit 0 ;;
    -*) shift ;;
    *) break ;;
  esac
done
exec "$@"''');

  /// `sleep` that returns at once, and ends the script when it settles into
  /// its endless wait of an hour at a time.
  void instantSleep() => stub('sleep', r'''
[ "$1" = 3600 ] && kill -TERM $PPID
exit 0''');

  File file(String path) => File('${directory.path}/$path');

  void write(String path, String text, {bool executable = false}) {
    final target = file(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    if (!executable || Platform.isWindows) return;
    final chmod = Process.runSync('chmod', ['+x', target.path]);
    if (chmod.exitCode != 0) throw StateError('chmod $path: ${chmod.stderr}');
  }

  String read(String path) => file(path).readAsStringSync();

  bool exists(String path) =>
      file(path).existsSync() ||
      Directory('${directory.path}/$path').existsSync();

  /// The arguments [name] was called with, one call per line.
  List<String> calls(String name) {
    final calls = file('$name.calls');
    return calls.existsSync() ? calls.readAsLinesSync() : const <String>[];
  }

  /// As the client runs a host script: cut by [splitScript], each command on
  /// the standard input of its own shell.
  Future<ScriptRun> runHost(String script, {String prelude = ''}) async {
    var stdout = '';
    var stderr = '';
    var exitCode = 0;
    for (final command in splitScript(script)) {
      final run = await _run(['-s'], '$_prelude$prelude\n$command\n');
      stdout += run.stdout;
      stderr += run.stderr;
      exitCode = run.exitCode;
    }
    return (stdout: stdout, stderr: stderr, exitCode: exitCode);
  }

  /// As the client runs a script inside a container: the whole file under
  /// [interpreter].
  Future<ScriptRun> runFile(
    String script, {
    String interpreter = 'sh',
    String prelude = '',
  }) async {
    write('script.sh', script);
    write('run.sh', '$_prelude$prelude\n. ./script.sh\n');
    return _run(['-c', '$interpreter run.sh'], null);
  }

  Future<ScriptRun> _run(List<String> arguments, String? input) async {
    final process = await Process.start(
      _shell,
      boundedScript(_shell, arguments),
      workingDirectory: directory.path,
      environment: shellEnvironment(_shell),
    );
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr.transform(utf8.decoder).join();
    if (input != null) process.stdin.write(input);
    await process.stdin.close();
    final exitCode = await process.exitCode;
    return (stdout: await stdout, stderr: await stderr, exitCode: exitCode);
  }

  static const String _prelude = r'''
SANDBOX=$PWD
PATH="$SANDBOX/bin:$PATH"
export SANDBOX PATH
command() {
  if [ "$1" = -v ]; then
    [ -x "$SANDBOX/bin/$2" ] && ! grep -q '^# absent' "$SANDBOX/bin/$2" && echo "$SANDBOX/bin/$2"
  else
    shift
    "$@"
  fi
}
''';
}

/// The reason a script test is skipped, or null where it runs.
Object? get sandboxSkip => shellSkip(posixShell());
