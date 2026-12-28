// The Go the native builds run, checked once per command.

import 'dart:io';

import 'script_support.dart';

typedef RunProcess = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

String executableName(String name) => Platform.isWindows ? '$name.exe' : name;

/// Ends the script when Go does not run.
Future<String> findGo({RunProcess runProcess = Process.run}) async {
  final String go = executableName('go');
  try {
    final ProcessResult version = await runProcess(go, <String>['version']);
    if (version.exitCode == 0) {
      stdout.writeln((version.stdout as String).trim());
      return go;
    }
  } on ProcessException catch (error) {
    stderr.writeln(error.message);
  }
  fail('go is not on PATH. Install Go 1.26 or newer.');
}
