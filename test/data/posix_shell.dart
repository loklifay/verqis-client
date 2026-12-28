/// The POSIX shell the port's scripts are exercised with, and its environment.
library;

import 'dart:io';

/// Where a POSIX shell is, or null on a machine that has none. Looked for once
/// per isolate, since a probe starts a process.
String? posixShell() => _shell;

final String? _shell = _locate();

String? _locate() {
  if (_runs('sh')) return 'sh';
  if (!Platform.isWindows) return null;
  for (final String path in <String>[
    r'C:\Program Files\Git\usr\bin\sh.exe',
    r'C:\Program Files\Git\bin\sh.exe',
    '${Platform.environment['LOCALAPPDATA']}'
        r'\Programs\Git\usr\bin\sh.exe',
  ]) {
    if (_runs(path)) return path;
  }
  return null;
}

/// Puts the tools beside [shell] on its scripts' PATH, or null when the shell
/// came off the PATH already.
Map<String, String>? shellEnvironment(String? shell) {
  if (shell == null || !shell.contains(Platform.pathSeparator)) return null;
  final String tools = File(shell).parent.path;
  final String separator = Platform.isWindows ? ';' : ':';
  return <String, String>{
    'PATH': '$tools$separator${Platform.environment['PATH'] ?? ''}',
  };
}

/// Shorter than the time a test of such a script is given.
const Duration scriptDeadline = Duration(minutes: 4);

/// Arguments that run [arguments] under [shell] and end the whole process group
/// at [scriptDeadline]: a script outlives its timed-out test and spins forever.
List<String> boundedScript(String shell, List<String> arguments) => <String>[
  '-c',
  'command -v timeout > /dev/null || exec "\$@"\n'
      'exec timeout -k 5 ${scriptDeadline.inSeconds} "\$@"',
  'bounded',
  shell.replaceAll(r'\', '/'),
  ...arguments,
];

/// A skip rather than a pass where there is no POSIX shell.
Object? shellSkip(String? shell) =>
    shell == null ? 'no POSIX shell on this machine' : null;

bool _runs(String shell) {
  try {
    return Process.runSync(shell, <String>['-c', 'exit 0']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}
