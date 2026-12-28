// Builds the privileged service from `../verqis-service/` and lays it with its
// drivers beside `verqis_client.exe` in every bundle of the same architecture.
//
//   dart run tool/build_service.dart [--arch x64|arm64 | --all]
//       [--build-only | --lay-only | --modfile-only]

import 'dart:io';

import 'xray_sources.dart' show xrayCoreVersion;
import 'awg_engine_patch.dart' show replaceServiceAwgEngine;
import 'build_licenses.dart';
import 'build_lock.dart';
import 'fetch_common.dart' show takeArchitectures;
import 'gen_version.dart' show readFullVersion;
import 'go_licenses.dart';
import 'pin_service.dart' show pinFile, pinnedService, serviceHead;
import 'script_support.dart';
import 'windows_arch.dart';
import 'windows_resources.dart';
import 'xray_core_patch.dart';

const String _serviceDirectory = '../verqis-service';
const String _executableName = 'verqis-service.exe';

const Map<String, String> _drivers = <String, String>{
  'wintun.dll': 'fetch_wintun',
  'mullvad-split-tunnel.sys': 'fetch_split_tunnel',
  'mullvad-split-tunnel.cat': 'fetch_split_tunnel',
  'mullvad-split-tunnel.inf': 'fetch_split_tunnel',
};

enum _Stage { prepare, build, lay }

Future<void> main(List<String> given) async {
  final (architectures, arguments) = takeArchitectures(given);
  final stages = switch (arguments) {
    [] => _Stage.values.toSet(),
    ['--build-only'] => {_Stage.prepare, _Stage.build},
    ['--lay-only'] => {_Stage.lay},
    ['--modfile-only'] => {_Stage.prepare},
    _ => null,
  };
  if (stages == null) {
    stderr.writeln(
      'Usage: dart run tool/build_service.dart [--arch x64|arm64 | --all] '
      '[--build-only | --lay-only | --modfile-only]',
    );
    exit(1);
  }
  if (!Platform.isWindows) {
    stderr.writeln('The Windows service is built on Windows.');
    exit(1);
  }

  final service = Directory(_serviceDirectory);
  if (!service.existsSync()) {
    stderr.writeln(
      'No $_serviceDirectory next to the project. It is a repository of its '
      'own; clone it there first.',
    );
    exit(1);
  }
  if (stages.contains(_Stage.prepare)) {
    final modFile = await _prepare(service);
    if (stages.contains(_Stage.build)) {
      for (final arch in architectures) {
        await _build(service, arch, modFile);
      }
      final String? licences = await refreshLicenses();
      if (licences != null) {
        stderr.writeln('! licences not refreshed: $licences');
      }
    }
  }
  if (!stages.contains(_Stage.lay)) return;
  try {
    architectures.forEach(layService);
  } on ScriptFailure catch (failure) {
    fail(failure.message, failure.code);
  }
}

Future<String> _prepare(Directory service) async {
  await holdBuildLock();

  final head = await serviceHead();
  if (head != null && head != pinnedService()) {
    stderr.writeln(
      '! the service is at $head, $pinFile names ${pinnedService()}; CI builds '
      'the pinned one. Run `dart run tool/pin_service.dart` once it is committed.',
    );
  }

  final licence = await licenseComplaint(go: 'go', module: service);
  if (licence != null) {
    stderr.writeln(licence);
    exit(1);
  }

  final modFile = File(serviceModFile).absolute.path;
  await _prepareEngine(service, modFile);
  return modFile;
}

Future<void> _build(Directory service, WindowsArch arch, String modFile) async {
  final stamp = _stamp(DateTime.now());
  final flags = <String>[
    'build',
    '-modfile=$modFile',
    '-trimpath',
    '-tags=$xrayBuildTags',
    '-ldflags',
    '-s -w -X main.buildStamp=$stamp',
    '-o',
    'bin/${arch.go}/$_executableName',
    './cmd/verqis-service',
  ];

  stdout.writeln('go ${flags.join(' ')}');
  final build = await Process.run(
    'go',
    flags,
    workingDirectory: service.path,
    environment: <String, String>{'GOOS': 'windows', 'GOARCH': arch.go},
  );
  if (build.exitCode != 0) {
    stderr
      ..writeln(build.stdout)
      ..writeln(build.stderr)
      ..writeln('The ${arch.name} service was not built.');
    exit(build.exitCode);
  }

  stampVersion(
    '${arch.serviceBin}/$_executableName',
    versionInfo(
      version: readFullVersion(File('pubspec.yaml')),
      description: 'Verqis service',
      fileName: _executableName,
    ),
  );
  stdout
    ..writeln('${arch.name} build $stamp')
    ..writeln(
      'Install it before testing: the service keeps running the copy in '
      'Program Files until it is reinstalled. `version` over the pipe answers '
      'with this stamp once it is.',
    );
}

void layService(
  WindowsArch arch, {
  String checkout = '.',
  void Function(String line)? say,
}) {
  final void Function(String line) tell = say ?? stdout.writeln;
  final directory = '$checkout/${arch.serviceBin}';
  final executable = File('$directory/$_executableName');
  if (!executable.existsSync()) {
    throw ScriptFailure('No ${executable.path} to lay: build it first.');
  }
  final drivers = _driverFiles(arch, directory);
  final copied = layIntoBundles(
    arch,
    (bundle) {
      executable.copySync('$bundle/$_executableName');
      for (final entry in drivers.entries) {
        entry.value.copySync('$bundle/${entry.key}');
      }
      _dropGeoTables(bundle, tell);
    },
    busy: 'stop the service before updating it',
    checkout: checkout,
    say: say,
  );
  if (copied == 0) {
    tell(
      'No ${arch.name} bundle to lay it into: ${executable.path} is '
      'what the installer takes.',
    );
  }
}

/// The same pins as the AAR, or the engines would differ in what they can
/// raise.
Future<void> _prepareEngine(Directory service, String modFile) async {
  File(modFile).parent.createSync(recursive: true);
  for (final entry in <String, String>{
    'go.mod': modFile,
    'go.sum': '${modFile.substring(0, modFile.length - '.mod'.length)}.sum',
  }.entries) {
    final source = File('${service.path}/${entry.key}');
    if (!source.existsSync()) {
      stderr.writeln('No ${entry.key} in ${service.path}.');
      exit(1);
    }
    File(entry.value).writeAsBytesSync(source.readAsBytesSync());
  }
  await pointAtThisCheckout(modFile, service);

  await prepareXrayCore(
    go: 'go',
    module: service,
    version: xrayCoreVersion,
    workRoot: 'build/libxray',
    modFile: modFile,
  );
  await replaceServiceAwgEngine(service: service, modFile: modFile);

  final tidy = await Process.run('go', <String>[
    'mod',
    'tidy',
    '-modfile=$modFile',
  ], workingDirectory: service.path);
  if (tidy.exitCode != 0) {
    stderr
      ..writeln(tidy.stdout)
      ..writeln(tidy.stderr);
    exit(tidy.exitCode);
  }

  await assertNoSing(go: 'go', module: service, modFile: modFile);
}

/// `../verqis-client/...` resolves to the shared checkout for a release built
/// in a copy.
Future<void> pointAtThisCheckout(String modFile, Directory service) async {
  final replacements = clientReplacements(File(modFile).readAsStringSync());
  if (replacements.isEmpty) return;
  final here = Directory.current.absolute.path.replaceAll(r'\', '/');
  final edit = await Process.run('go', <String>[
    'mod',
    'edit',
    '-modfile=$modFile',
    for (final (:module, :path) in replacements) '-replace=$module=$here/$path',
  ], workingDirectory: service.path);
  if (edit.exitCode != 0) {
    stderr
      ..writeln(edit.stdout)
      ..writeln(edit.stderr);
    exit(edit.exitCode);
  }
}

List<({String module, String path})> clientReplacements(String goMod) =>
    <({String module, String path})>[
      for (final match in RegExp(
        r'^\s*(?:replace\s+)?(\S+)\s+=>\s+\.\./verqis-client/(\S+)\s*$',
        multiLine: true,
      ).allMatches(goMod))
        if ((match.group(1), match.group(2)) case (
          final String module,
          final String path,
        ))
          (module: module, path: path),
    ];

String _stamp(DateTime moment) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${moment.year}${two(moment.month)}${two(moment.day)}'
      '-${two(moment.hour)}${two(moment.minute)}${two(moment.second)}';
}

/// The installer packs whatever is in the bundle.
void _dropGeoTables(String bundle, void Function(String line) tell) {
  final stale = Directory('$bundle/geo');
  if (!stale.existsSync()) return;
  stale.deleteSync(recursive: true);
  tell('  dropped $bundle/geo of an earlier build');
}

Map<String, File> _driverFiles(WindowsArch arch, String directory) {
  final files = <String, File>{};
  for (final entry in _drivers.entries) {
    final file = File('$directory/${entry.key}');
    if (!file.existsSync()) {
      throw ScriptFailure(
        'No ${entry.key} in $directory. '
        'Run `dart run tool/${entry.value}.dart --arch ${arch.name}` first.',
      );
    }
    files[entry.key] = file;
  }
  return files;
}
