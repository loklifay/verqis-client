// Builds the installer's window, the bootstrapper application Burn starts,
// from `windows/installer/ba/`.

import 'dart:io';

import 'package:archive/archive.dart';

import 'fetch_common.dart';
import 'script_support.dart';
import 'windows_arch.dart';

const String windowSource = 'windows/installer/ba';
const String windowExecutable = 'verqis-setup-ui.exe';
const String nativeDirectory = 'build/installer/wix-native';

/// The engine and the window talk over a protocol of the release.
const String wixNativeVersion = '7.0.0';

const Map<String, String> wixNativePackages = <String, String>{
  'WixToolset.BootstrapperApplicationApi': 'bal',
  'WixToolset.DUtil': 'dutil',
};

const Map<String, String> wixNativeDigests = <String, String>{
  'WixToolset.BootstrapperApplicationApi':
      '33e5046f22556836c58ba54c7709d3053ffb8f16fe11e523bce829a490371ddc',
  'WixToolset.DUtil':
      'b85d3727382f202fb451ef0e32d2c8ea8d3c046775fad7548aea846f56280b59',
};

Uri nugetPackageUri(String id, String version) {
  final lower = id.toLowerCase();
  return Uri.https(
    'api.nuget.org',
    '/v3-flatcontainer/$lower/$version/$lower.$version.nupkg',
  );
}

String cmakePlatform(WindowsArch arch) =>
    arch == WindowsArch.arm64 ? 'ARM64' : 'x64';

Future<String> fetchWixNative() async {
  for (final MapEntry(key: id, value: folder) in wixNativePackages.entries) {
    final target = Directory('$nativeDirectory/$folder');
    final marker = File('${target.path}/.version');
    if (marker.existsSync() &&
        marker.readAsStringSync().trim() == wixNativeVersion) {
      continue;
    }
    final uri = nugetPackageUri(id, wixNativeVersion);
    stdout.writeln('Downloading $uri');
    final bytes = await download(uri);
    final digest = await sha256Of(bytes);
    final expected = wixNativeDigests[id];
    if (digest != expected) {
      fail('$id $wixNativeVersion hashes to $digest, not $expected.');
    }
    if (target.existsSync()) target.deleteSync(recursive: true);
    for (final entry in ZipDecoder().decodeBytes(bytes)) {
      if (!entry.isFile || !entry.name.startsWith('build/native/')) continue;
      File('${target.path}/${entry.name}')
        ..createSync(recursive: true)
        ..writeAsBytesSync(entry.readBytes() ?? const <int>[]);
    }
    marker.writeAsStringSync(wixNativeVersion);
  }
  return absolute(nativeDirectory);
}

Future<String> buildInstallerWindow(
  WindowsArch arch, {
  required String version,
}) async {
  final native = await fetchWixNative();
  final cmake = _cmake();
  final build = 'build/installer/ba-${arch.name}';
  await run(cmake, <String>[
    '--fresh',
    '-S',
    windowSource,
    '-B',
    build,
    '-A',
    cmakePlatform(arch),
    '-DWIX_NATIVE=$native',
    '-DVERQIS_VERSION=$version',
    '-DVERQIS_ARCH=${arch.name}',
  ]);
  await run(cmake, <String>['--build', build, '--config', 'Release']);
  final executable = File('$build/Release/$windowExecutable');
  if (!executable.existsSync()) {
    fail('CMake built no ${executable.path}.');
  }
  return executable.absolute.path;
}

String _cmake() {
  final candidates = <String>['cmake'];
  final programs = Platform.environment['ProgramFiles(x86)'];
  final vswhere = '$programs\\Microsoft Visual Studio\\Installer\\vswhere.exe';
  if (programs != null && File(vswhere).existsSync()) {
    final found = Process.runSync(vswhere, <String>[
      '-latest',
      '-products',
      '*',
      '-find',
      r'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe',
    ]);
    final path = '${found.stdout}'.trim().split('\n').first.trim();
    if (path.isNotEmpty) candidates.add(path);
  }
  for (final candidate in candidates) {
    try {
      if (Process.runSync(candidate, <String>['--version']).exitCode == 0) {
        return candidate;
      }
    } on ProcessException {
      continue;
    }
  }
  fail(
    'No CMake. It comes with the "Desktop development with C++" workload of '
    'Visual Studio, which the Windows build needs anyway.',
  );
}
