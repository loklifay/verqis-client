// The two Windows architectures and each toolchain's name for them.

import 'dart:io';

import 'script_support.dart';

enum WindowsArch {
  x64(go: 'amd64', mullvad: 'x86_64-pc-windows-msvc', machine: 0x8664),
  arm64(go: 'arm64', mullvad: 'aarch64-pc-windows-msvc', machine: 0xAA64);

  const WindowsArch({
    required this.go,
    required this.mullvad,
    required this.machine,
  });

  final String go;

  final String mullvad;

  final int machine;

  String get serviceBin => '../verqis-service/bin/$go';

  String flutterBundle(String configuration) =>
      'build/windows/$name/runner/$configuration';
}

/// A bundle whose file a running copy holds is skipped with [busy] as advice.
int layIntoBundles(
  WindowsArch arch,
  void Function(String bundle) lay, {
  required String busy,
  String checkout = '.',
  void Function(String line)? say,
}) {
  final void Function(String line) tell = say ?? stdout.writeln;
  var laid = 0;
  for (final configuration in <String>['Debug', 'Release']) {
    final bundle = '$checkout/${arch.flutterBundle(configuration)}';
    if (!Directory(bundle).existsSync()) continue;
    try {
      lay(bundle);
    } on FileSystemException catch (error) {
      tell('! $bundle is in use — $busy (${error.osError?.message})');
      continue;
    }
    tell('→ $bundle');
    laid++;
  }
  return laid;
}

(WindowsArch, List<String>) takeArch(List<String> arguments) {
  final rest = <String>[];
  var arch = WindowsArch.x64;
  for (var index = 0; index < arguments.length; index++) {
    if (arguments[index] != '--arch') {
      rest.add(arguments[index]);
      continue;
    }
    if (index + 1 == arguments.length) fail('--arch needs x64 or arm64');
    final value = arguments[++index];
    arch = WindowsArch.values.firstWhere(
      (candidate) => candidate.name == value,
      orElse: () => fail('No architecture $value: x64 or arm64'),
    );
  }
  return (arch, rest);
}
