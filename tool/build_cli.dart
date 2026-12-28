// Builds `verqis.exe`, the console command, into `bin` beside the window.
//
//   dart run tool/build_cli.dart [--build-only | --lay-only]

import 'dart:ffi';
import 'dart:io';

import 'gen_version.dart' show readFullVersion;
import 'script_support.dart';
import 'windows_arch.dart';
import 'windows_resources.dart';

const String _executableName = 'verqis.exe';

const String _built = 'build/cli/$_executableName';

final WindowsArch _host = Abi.current() == Abi.windowsArm64
    ? WindowsArch.arm64
    : WindowsArch.x64;

Future<void> main(List<String> arguments) async {
  final (build, lay) = switch (arguments) {
    [] => (true, true),
    ['--build-only'] => (true, false),
    ['--lay-only'] => (false, true),
    _ => (false, false),
  };
  if (!build && !lay) {
    stderr.writeln(
      'Usage: dart run tool/build_cli.dart [--build-only | --lay-only]',
    );
    exit(1);
  }
  if (build) await _build(File(_built));
  if (!lay) return;
  try {
    layConsole();
  } on ScriptFailure catch (failure) {
    fail(failure.message, failure.code);
  }
}

Future<void> _build(File built) async {
  await run('dart', <String>[
    'tool/compile_console.dart',
    '--output',
    built.path,
  ]);
  stampVersion(
    built.path,
    versionInfo(
      version: readFullVersion(File('pubspec.yaml')),
      description: 'Verqis console',
      fileName: _executableName,
    ),
  );
}

void layConsole({String checkout = '.', void Function(String line)? say}) {
  final built = File('$checkout/$_built');
  if (!built.existsSync()) {
    throw ScriptFailure('No ${built.path} to lay: build it first.');
  }
  final copied = layIntoBundles(
    _host,
    (bundle) {
      Directory('$bundle/bin').createSync();
      built.copySync('$bundle/bin/$_executableName');
    },
    busy: 'close the terminal running it',
    checkout: checkout,
    say: say,
  );
  if (copied == 0) {
    (say ?? stdout.writeln)(
      'No Windows bundle yet — run `flutter build windows` and this again.',
    );
  }
}
