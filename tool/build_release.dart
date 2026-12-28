// Builds a release of everything and lays it out in one directory.
//
//   dart run tool/build_release.dart [--android] [--windows] [--linux]
//                                    [--no-stamp] [--date YYYY-MM-DD]
//                                    [--skip-checks] [--rebuild-native]
//                                    [--replace] [--repo owner/name]
//                                    [--arch x64|arm64] [--gate-in <dir>]
//                                    [--windows-in <dir>]

import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart' show ZipDecoder;
import 'package:cryptography/cryptography.dart' show Sha256;
import 'package:verqis_client/data/update/update_key.dart'
    show updateManifestName, updateSignatureName;

import 'awg_engine_patch.dart' show replaceServiceAwgEngine;
import 'build_engines.dart' show enginesArtifact;
import 'build_cli.dart' show layConsole;
import 'build_service.dart' show layService, pointAtThisCheckout;

import 'build_installer.dart'
    show bundleName, installerVersion, msiName, serviceFiles, unshippedFiles;
import 'gen_version.dart' show readFullVersion;
import 'pe_machine.dart';
import 'release_lanes.dart';
import 'release_zip.dart';
import 'release_layout.dart';
import 'secrets.dart';
import 'sign_update_manifest.dart' show writeUpdateManifest;
import 'windows_arch.dart';
import 'script_support.dart';
import 'xray_core_patch.dart' show prepareXrayCore;
import 'xray_sources.dart' show xrayCoreVersion;

const String outputRoot = '../build';

const String apkDirectory = 'build/app/outputs/flutter-apk';
const String bundleFile = 'build/app/outputs/bundle/release/app-release.aab';
const String windowsRelease = 'build/windows/x64/runner/Release';

const String installerOutput = 'build/installer';
const String symbolsRoot = 'build/symbols';

const String apkSymbols = '$symbolsRoot/apk';
const String bundleSymbols = '$symbolsRoot/aab';
const String windowsSymbols = '$symbolsRoot/windows';

const String storePasswordVariable = 'VERQIS_STORE_PASSWORD';

/// The native artifacts' ABIs: an x86 APK would ship without a VPN core.
const String targetPlatforms = 'android-arm,android-arm64';

const Map<String, String> apkNames = <String, String>{
  'app-armeabi-v7a-release.apk': 'armeabi-v7a',
  'app-arm64-v8a-release.apk': 'arm64-v8a',
};

const String nativeScript = 'tool/build_engines.dart';

const String updateRepositoryVariable = 'VERQIS_UPDATE_REPO';

const String gatewayDefinesVariable = 'VERQIS_GATEWAY_DEFINES';

const String gatewayDefinesFile = 'verqis-gateway.json';

const String linuxImage = 'verqis-linux-build';
const String linuxDockerfile = 'tool/linux';

const String linuxOutput = 'build/linux-packages';

enum LinuxArch {
  x64('linux/amd64'),
  arm64('linux/arm64');

  const LinuxArch(this.platform);

  final String platform;

  String get image => '$linuxImage:$name';

  String get output => '$linuxOutput/$name';

  /// Each pub cache is written by one container at a time.
  String get pubCache => 'verqis-pub-cache-$name';

  bool get crossBuilt => this != x64 && !_hostIsArm64;

  String get natives => '$linuxOutput/natives-$name';
}

final bool _hostIsArm64 = <Abi>{
  Abi.linuxArm64,
  Abi.macosArm64,
  Abi.windowsArm64,
}.contains(Abi.current());

const String crossPubCache = 'verqis-pub-cache-cross';

const String linuxSourcesCopied = '== sources copied';

Future<void> main(List<String> arguments) async {
  if (!File('pubspec.yaml').existsSync()) {
    fail('Run this from the project root.');
  }

  final named = <String>{
    '--android',
    '--windows',
    '--linux',
  }.intersection(arguments.toSet());
  final android = named.isEmpty || named.contains('--android');
  final windows = named.isEmpty || named.contains('--windows');
  final linux = named.isEmpty || named.contains('--linux');
  if (windows && !Platform.isWindows) {
    fail('The service and the installer are built on Windows.');
  }
  final architectures = arguments.contains('--arch')
      ? <WindowsArch>[takeArch(arguments).$1]
      : WindowsArch.values;
  final linuxArchitectures = <LinuxArch>[
    for (final arch in architectures) LinuxArch.values.byName(arch.name),
  ];
  if (android && secret(storePasswordVariable) == null) {
    fail(
      'No $storePasswordVariable in this shell or in $secretsPath, and a '
      'release that cannot be signed is not worth building first. '
      'See android/key.properties.example.',
    );
  }

  final stamping = !arguments.contains('--no-stamp');
  final checking = !arguments.contains('--skip-checks');
  await planPhases(<String, String>{
    if (stamping) 'stamp': 'stamp the version',
    if (android) 'engines': 'engines (gomobile)',
    if (checking) 'gate': 'gate',
    if (android) ...<String, String>{
      'android.apk': 'Android APKs',
      'android.shrinking': 'R8 shrinking check',
      'android.bundle': 'Android bundle',
      'android.alignment': '16 KB page check',
    },
    if (windows) ...<String, String>{
      if (arguments.contains('--windows-in'))
        'windows.packages': 'Windows checkout: packages',
      'windows.flutter': 'Windows bundle',
      'windows.service':
          'service ${architectures.map((arch) => arch.name).join(' and ')}',
      'windows.cli': 'console binary',
      'windows.lay': 'service and console into the bundle',
      for (final arch in architectures)
        'windows.installer.${arch.name}': 'installer ${arch.name}',
    },
    if (linux) ...<String, String>{
      'linux.core': 'Linux: patched core',
      for (final arch in linuxArchitectures) ...<String, String>{
        'linux.image.${arch.name}': 'Linux ${arch.name}: build image',
        if (arch.crossBuilt)
          'linux.natives.${arch.name}':
              'Linux ${arch.name}: service and console, natively',
        'linux.packages.${arch.name}': 'Linux ${arch.name}: packages',
      },
    },
    if (android) 'layout.android': 'Android into the release',
    if (windows) 'layout.windows': 'Windows into the release',
    if (linux)
      for (final arch in linuxArchitectures)
        'layout.linux-${arch.name}': 'Linux ${arch.name} into the release',
  });

  if (stamping) {
    await phase('stamp', () async {
      await run('dart', <String>[
        'run',
        'tool/gen_version.dart',
        '--stamp',
        ..._dateOf(arguments),
      ], runInShell: true);
    });
  }
  final version = readFullVersion(File('pubspec.yaml'));
  final installer = installerVersion(File('pubspec.yaml').readAsLinesSync());
  final repository = _repositoryOf(arguments);
  if (gatewayDefines() == null) {
    stdout.writeln(
      'No $gatewayDefinesFile beside the checkout and no '
      '$gatewayDefinesVariable: this release offers no Amnezia Premium.',
    );
  }
  final output = Directory('$outputRoot/$version');
  if (output.existsSync() &&
      !arguments.contains('--replace') &&
      !File('${output.path}/$pendingFile').existsSync()) {
    fail(
      '${output.path} is already laid out, and its symbols are the only ones '
      'that read its stack traces. Stamp a new version, or pass --replace.',
    );
  }
  final complaint = replacementComplaint(
    output,
    architectures: architectures,
    windows: windows,
    linux: linux,
    signing: repository != null,
  );
  if (complaint != null) fail(complaint);
  stdout.writeln('\n=== $version${windows ? ' — installer $installer' : ''}\n');

  // Before the gate, whose Android step compiles against the artifact.
  if (android) {
    await phase(
      'engines',
      () => _native(force: arguments.contains('--rebuild-native')),
    );
  }
  final gateCopy = _copyOf(arguments, '--gate-in');
  // One Flutter project cannot take two `flutter build` at once.
  final windowsCopy = windows ? _copyOf(arguments, '--windows-in') : null;
  String inWindows(String path) =>
      windowsCopy == null ? path : '$windowsCopy/$path';
  if (checking && gateCopy == null) {
    await phase(
      'gate',
      () => run(
        'dart',
        gateArguments(android: android, windows: windows),
        runInShell: true,
      ),
    );
  }
  if (linux) await phase('linux.core', _prepareLinuxCore);

  // A name table left by an earlier build would read the wrong stack traces.
  for (final symbols in <String>[
    if (android) ...<String>[apkSymbols, bundleSymbols],
    if (windows) inWindows(windowsSymbols),
  ]) {
    final directory = Directory(symbols);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  }

  // Two commands resolving one checkout race on its package config.
  if (windowsCopy != null) {
    await phase(
      'windows.packages',
      () => run(
        'flutter',
        <String>['pub', 'get'],
        directory: Directory(windowsCopy),
        runInShell: true,
      ),
    );
  }

  final gate = checking && gateCopy != null ? (Lane('gate'), gateCopy) : null;
  final parallel = gate != null || linux || windows;
  final host = Lane('host', prefixed: parallel);
  final native = windows ? Lane('windows-native') : null;
  final windowsLane = windowsCopy != null ? Lane('windows') : null;
  final nativeBuilt = Completer<void>();
  // A host lane that failed first never awaits it.
  nativeBuilt.future.ignore();
  final packages = <(Lane, LinuxArch, Completer<void>)>[
    if (linux)
      for (final arch in linuxArchitectures)
        (Lane('linux-${arch.name}'), arch, Completer<void>()),
  ];
  final natives = <(Lane, LinuxArch, Completer<void>)>[
    for (final (_, arch, _) in packages)
      if (arch.crossBuilt)
        (Lane('linux-${arch.name}-natives'), arch, Completer<void>()),
  ];
  for (final (_, arch, _) in natives) {
    final directory = Directory(arch.natives);
    if (directory.existsSync()) directory.deleteSync(recursive: true);
    directory.createSync(recursive: true);
  }
  final builds = <Lane>[
    host,
    ?windowsLane,
    ?native,
    for (final (lane, _, _) in packages) lane,
    for (final (lane, _, _) in natives) lane,
  ];
  final vouched = Completer<bool>();
  if (gate == null) vouched.complete(true);
  final layLane = Lane('layout', prefixed: parallel);
  final windowsParts = <String>[
    for (final arch in architectures) 'windows-${arch.name}',
  ];
  final layout = ReleaseLayout(output, <String>[
    if (android) 'android',
    if (windows) ...windowsParts,
    if (linux)
      for (final arch in linuxArchitectures) 'linux-${arch.name}',
  ])..begin();
  final laid = <Future<void>>[];
  var signed = signedManifest(output).isNotEmpty;
  void layWhenVouched(
    String part,
    Future<void> Function() collect, {
    List<String>? owed,
  }) {
    laid.add(() async {
      if (!await vouched.future) return;
      await layout.lay(
        owed ?? <String>[part],
        () => layLane.phase('layout.$part', () async {
          dropManifest(output);
          await collect();
        }),
        sum: () async => signed = await describeRelease(
          output,
          signed: signed,
          sign: () async =>
              repository != null &&
              await writeUpdateManifest(output, version, repository),
        ),
      );
      layLane.say('$part is in ${output.path}');
      if (marksPhases) stdout.writeln(readyMark(part, output.path));
    }());
  }

  void replace(List<String> parts) {
    for (final part in parts) {
      final directory = Directory('${output.path}/$part');
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    }
  }

  void layAndroid() => layWhenVouched('android', () async {
    replace(laidOutBy(android: true, windows: false, linux: false));
    _collectAndroid(output, version);
    for (final symbols in <String>[apkSymbols, bundleSymbols]) {
      _copyDirectory(
        Directory(symbols),
        Directory('${output.path}/symbols/${symbols.split('/').last}'),
      );
    }
  });

  void layWindows() => layWhenVouched('windows', () async {
    replace(laidOutBy(android: false, windows: true, linux: false));
    await _collectWindows(output, version, architectures, from: inWindows);
    _copyDirectory(
      Directory(inWindows(windowsSymbols)),
      Directory('${output.path}/symbols/windows'),
    );
  }, owed: windowsParts);

  // Both architectures share `linux/`: only the first one in clears it.
  var linuxCleared = false;
  void layLinux(LinuxArch arch) =>
      layWhenVouched('linux-${arch.name}', () async {
        if (!linuxCleared) {
          replace(laidOutBy(android: false, windows: false, linux: true));
          linuxCleared = true;
        }
        _collectLinux(output, arch);
      });

  // The containers copy the sources first, then the host builds write into them.
  Future<void> copied() => Future.wait([
    for (final (_, _, copied) in <(Lane, LinuxArch, Completer<void>)>[
      ...packages,
      ...natives,
    ])
      copied.future,
  ]);
  final failures = await runLanes(
    <(Lane, Future<void> Function())>[
      if (gate case (final lane, final copy))
        (
          lane,
          () async {
            try {
              await _gate(lane, copy, android: android, windows: windows);
              vouched.complete(true);
            } on Object {
              vouched.complete(false);
              rethrow;
            }
          },
        ),
      (
        host,
        () async {
          await copied();
          if (android) {
            await _android(host, repository);
            layAndroid();
          }
          if (windows && windowsLane == null) {
            await _windows(host, repository, architectures, nativeBuilt.future);
            layWindows();
          }
        },
      ),
      if (windowsLane != null)
        (
          windowsLane,
          () async {
            await _windows(
              windowsLane,
              repository,
              architectures,
              nativeBuilt.future,
              directory: windowsCopy,
            );
            layWindows();
          },
        ),
      if (native != null)
        (
          native,
          () async {
            try {
              await copied();
              await _windowsNatives(
                native,
                architectures,
                directory: windowsCopy,
              );
              nativeBuilt.complete();
            } on Object {
              nativeBuilt.completeError(const LaneStopped());
              rethrow;
            }
          },
        ),
      for (final (lane, arch, copied) in packages)
        (
          lane,
          () async {
            await _linux(lane, arch, repository, copied);
            layLinux(arch);
          },
        ),
      for (final (lane, arch, copied) in natives)
        (lane, () => _linuxNatives(lane, arch, copied)),
    ],
    // A failed gate stops every build, a failed build lets the gate finish.
    stops: (failed) => failed == gate?.$1
        ? builds
        : builds.where((lane) => lane != failed).toList(),
  );
  final unlaid = <String>[];
  for (final part in laid) {
    try {
      await part;
    } on Object catch (error) {
      unlaid.add('layout: $error');
    }
  }
  stdout
    ..writeln('')
    ..writeln('${output.path} —')
    ..writeln(_listing(output));
  final problems = <String>[...failures, ...unlaid];
  if (problems.isNotEmpty) fail(problems.join('\n'));
}

/// In a copy of the commit: two Flutter projects do not share a `build/`.
Future<void> _gate(
  Lane lane,
  String copy, {
  required bool android,
  required bool windows,
}) async {
  final engines = File(enginesArtifact);
  if (android && engines.existsSync()) {
    Directory('$copy/android/libEngines').createSync(recursive: true);
    engines.copySync('$copy/$enginesArtifact');
  }
  await lane.phase(
    'gate',
    () => lane.run(
      'dart',
      gateArguments(android: android, windows: windows),
      directory: copy,
      runInShell: true,
    ),
  );
}

/// Without the compile checks a build of this run repeats.
List<String> gateArguments({
  required bool android,
  required bool windows,
  Abi? host,
}) {
  final repeated = <String>[
    if (android) 'aot app',
    if (windows && (host ?? Abi.current()) == Abi.windowsX64) 'aot windows',
    if (windows) 'aot console',
  ];
  return <String>[
    'run',
    'tool/check.dart',
    if (repeated.isNotEmpty) ...<String>['--skip', repeated.join(',')],
  ];
}

String? _copyOf(List<String> arguments, String option) {
  final flag = arguments.indexOf(option);
  if (flag < 0) return null;
  if (flag + 1 >= arguments.length) fail('$option names a directory.');
  final copy = arguments[flag + 1];
  if (!File('$copy/pubspec.yaml').existsSync()) {
    fail('$option $copy holds no checkout of the client.');
  }
  return copy;
}

/// Always asked: an existing artifact may predate a Go change.
Future<void> _native({required bool force}) => run('dart', <String>[
  'run',
  nativeScript,
  if (force) '--force',
], runInShell: true);

Future<void> _android(Lane lane, String? repository) async {
  // No `--no-pub`: it skips regenerating the plugin registrant of a release.
  await lane.phase(
    'android.apk',
    () => lane.run('flutter', <String>[
      'build',
      'apk',
      '--release',
      ?_repositoryDefine(repository),
      ?_gatewayDefine(),
      '--split-per-abi',
      '--target-platform',
      targetPlatforms,
      '--obfuscate',
      '--split-debug-info=$apkSymbols',
    ], runInShell: true),
  );
  await lane.phase(
    'android.shrinking',
    () => lane.run('dart', <String>[
      'run',
      'tool/check_shrinking.dart',
    ], runInShell: true),
  );

  await lane.phase(
    'android.bundle',
    () => lane.run('flutter', <String>[
      'build',
      'appbundle',
      '--release',
      ?_gatewayDefine(),
      '--target-platform',
      targetPlatforms,
      '--obfuscate',
      '--split-debug-info=$bundleSymbols',
    ], runInShell: true),
  );

  await lane.phase(
    'android.alignment',
    () => lane.run('dart', <String>[
      'run',
      'tool/check_page_alignment.dart',
      for (final built in apkNames.keys) '$apkDirectory/$built',
      bundleFile,
    ], runInShell: true),
  );
}

Future<void> _windows(
  Lane lane,
  String? repository,
  List<WindowsArch> architectures,
  Future<void> natives, {
  String? directory,
}) async {
  await lane.phase(
    'windows.flutter',
    () => lane.run(
      'flutter',
      <String>[
        'build',
        'windows',
        '--release',
        ?_repositoryDefine(repository),
        ?_gatewayDefine(),
        '--obfuscate',
        '--split-debug-info=$windowsSymbols',
      ],
      directory: directory,
      runInShell: true,
    ),
  );
  await natives;
  await lane.phase('windows.lay', () async {
    final checkout = directory ?? '.';
    for (final arch in architectures) {
      layService(arch, checkout: checkout, say: lane.say);
    }
    layConsole(checkout: checkout, say: lane.say);
  });
  for (final arch in architectures) {
    await lane.phase(
      'windows.installer.${arch.name}',
      () => lane.run(
        'dart',
        <String>['run', 'tool/build_installer.dart', '--arch', arch.name],
        directory: directory,
        runInShell: true,
      ),
    );
  }
}

Future<void> _windowsNatives(
  Lane lane,
  List<WindowsArch> architectures, {
  String? directory,
}) async {
  await lane.phase(
    'windows.service',
    () => lane.run(
      'dart',
      <String>[
        'run',
        'tool/build_service.dart',
        if (architectures case [final only]) ...<String>[
          '--arch',
          only.name,
        ] else
          '--all',
        '--build-only',
      ],
      directory: directory,
      runInShell: true,
    ),
  );
  await lane.phase(
    'windows.cli',
    () => lane.run(
      'dart',
      <String>['run', 'tool/build_cli.dart', '--build-only'],
      directory: directory,
      runInShell: true,
    ),
  );
}

void _collectAndroid(Directory output, String version) {
  final directory = Directory('${output.path}/android')
    ..createSync(recursive: true);
  for (final MapEntry(key: built, value: abi) in apkNames.entries) {
    _copy('$apkDirectory/$built', '${directory.path}/verqis-$version-$abi.apk');
  }
  _copy(bundleFile, '${directory.path}/verqis-$version.aab');
}

Future<void> _collectWindows(
  Directory output,
  String version,
  List<WindowsArch> architectures, {
  required String Function(String path) from,
}) async {
  final directory = Directory('${output.path}/windows')
    ..createSync(recursive: true);
  for (final arch in architectures) {
    _copy(
      from('$installerOutput/${bundleName(arch)}'),
      '${directory.path}/VerqisSetup-$version-${arch.name}.exe',
    );
    _copy(
      from('$installerOutput/${msiName(arch)}'),
      '${directory.path}/Verqis-$version-${arch.name}.msi',
    );
    _copy(
      from('${arch.serviceBin}/verqis-service.exe'),
      '${output.path}/service/${arch.name}/verqis-service.exe',
    );
  }

  final zips = <ZippedFolder>[
    for (final arch in architectures)
      _portable(
        arch,
        '${directory.path}/Verqis-$version-windows-${arch.name}.zip',
        from: from,
      ),
  ];
  await zipFolders(zips, unshipped: unshippedFiles);
  for (final (index, arch) in architectures.indexed) {
    final target = zips[index].target;
    final complaints = machineComplaints(
      _zippedMachines(target),
      arch,
      interface: _hasOwnInterface(arch, from) ? arch : WindowsArch.x64,
    );
    if (complaints.isNotEmpty) {
      throw LaneFailure('$target:\n  ${complaints.join('\n  ')}');
    }
  }
}

Map<String, int?> _zippedMachines(String path) => <String, int?>{
  for (final entry in ZipDecoder().decodeBytes(
    File(path).readAsBytesSync(),
    verify: true,
  ))
    if (entry.isFile) entry.name: peMachine(entry.readBytes() ?? Uint8List(0)),
};

bool _hasOwnInterface(WindowsArch arch, String Function(String path) from) =>
    Directory(from(arch.flutterBundle('Release'))).existsSync();

ZippedFolder _portable(
  WindowsArch arch,
  String target, {
  required String Function(String path) from,
}) {
  final own = _hasOwnInterface(arch, from);
  return (
    folder: Directory(
      from(own ? arch.flutterBundle('Release') : windowsRelease),
    ),
    target: target,
    replaced: <String, File>{
      if (!own)
        for (final name in serviceFiles)
          name: File(from('${arch.serviceBin}/$name')),
    },
  );
}

/// Before the lanes: two preparing one tree at once would delete it under each
/// other.
Future<void> _prepareLinuxCore() async {
  final modFile = File('build/service/linux.mod')
    ..parent.createSync(recursive: true);
  modFile.writeAsBytesSync(File('${_service.path}/go.mod').readAsBytesSync());
  File('build/service/linux.sum')
      .writeAsBytesSync(File('${_service.path}/go.sum').readAsBytesSync());
  await pointAtThisCheckout(modFile.absolute.path, _service);
  await prepareXrayCore(
    go: 'go',
    module: _service,
    version: xrayCoreVersion,
    workRoot: 'build/libxray',
    modFile: modFile.absolute.path,
  );
  await replaceServiceAwgEngine(
    service: _service,
    modFile: modFile.absolute.path,
  );
}

final Directory _service = Directory('../verqis-service');

/// [copied] completes once the container has its own copy of the sources.
Future<void> _linux(
  Lane lane,
  LinuxArch arch,
  String? repository,
  Completer<void> copied,
) => _completing(copied, () async {
  await lane.phase(
    'linux.image.${arch.name}',
    () => _buildLinuxImage(lane, arch),
  );
  final output = Directory(arch.output);
  if (output.existsSync()) output.deleteSync(recursive: true);
  output.createSync(recursive: true);
  final container = 'verqis-linux-${arch.name}-$pid';
  await lane.phase(
    'linux.packages.${arch.name}',
    () => _runLinuxContainer(
      lane,
      copied,
      container,
      linuxRunArguments(
        platform: arch.platform,
        container: container,
        source: _mountable(Directory.current),
        service: _mountable(_service),
        output: _mountable(output),
        pubCache: arch.pubCache,
        options: <String>[
          if (arch.crossBuilt) ...<String>[
            '-v',
            '${_mountable(Directory(arch.natives))}:/natives:ro',
            '-e',
            'VERQIS_NATIVES=/natives',
          ],
          if (repository != null) ...<String>[
            '-e',
            '$updateRepositoryVariable=$repository',
          ],
          if (gatewayDefines() case final defines?) ...<String>[
            '-v',
            '${_mountable(File(defines).parent)}:/gateway:ro',
            '-e',
            '$gatewayDefinesVariable=/gateway/${File(defines).uri.pathSegments.last}',
          ],
        ],
        image: arch.image,
        command: <String>['bash', '/src/tool/linux/package.sh'],
      ),
    ),
  );
});

Future<void> _linuxNatives(Lane lane, LinuxArch arch, Completer<void> copied) =>
    _completing(copied, () async {
      await lane.phase('linux.natives.${arch.name}', () async {
        const host = LinuxArch.x64;
        await _buildLinuxImage(lane, host);
        final container = 'verqis-linux-natives-${arch.name}-$pid';
        await _runLinuxContainer(
          lane,
          copied,
          container,
          linuxRunArguments(
            platform: host.platform,
            container: container,
            source: _mountable(Directory.current),
            service: _mountable(_service),
            output: _mountable(Directory(arch.natives)),
            pubCache: crossPubCache,
            image: host.image,
            command: <String>['bash', '/src/tool/linux/cross.sh', arch.name],
          ),
        );
      });
    });

/// Releases the lane waiting on [copied] however [body] ends.
Future<void> _completing(
  Completer<void> copied,
  Future<void> Function() body,
) async {
  try {
    await body();
  } finally {
    if (!copied.isCompleted) copied.complete();
  }
}

Future<void> _buildLinuxImage(Lane lane, LinuxArch arch) =>
    lane.run('docker', <String>[
      'build',
      '--platform',
      arch.platform,
      '-t',
      arch.image,
      linuxDockerfile,
    ]);

/// Killing `docker run` leaves the container running, so a stop removes it by
/// name.
Future<void> _runLinuxContainer(
  Lane lane,
  Completer<void> copied,
  String container,
  List<String> arguments,
) {
  lane.onStop(() => Process.run('docker', <String>['rm', '-f', container]));
  return lane.run(
    'docker',
    arguments,
    onLine: (line) {
      if (line == linuxSourcesCopied && !copied.isCompleted) copied.complete();
    },
  );
}

List<String> linuxRunArguments({
  required String platform,
  required String container,
  required String source,
  required String service,
  required String output,
  required String pubCache,
  required String image,
  required List<String> command,
  List<String> options = const <String>[],
}) => <String>[
  'run',
  '--rm',
  '--platform',
  platform,
  '--name',
  container,
  '-v',
  '$source:/src:ro',
  '-v',
  '$service:/service:ro',
  '-v',
  '$output:/out',
  '-v',
  '$pubCache:/opt/pub-cache',
  '-v',
  'verqis-go-cache:/opt/go-path',
  '-e',
  'GOCACHE=/opt/go-path/cache',
  ...options,
  image,
  ...command,
];

/// Docker reads a Windows path written with forward slashes and no `..`.
String _mountable(Directory directory) =>
    directory.absolute.resolveSymbolicLinksSync().replaceAll(r'\', '/');

void _collectLinux(Directory output, LinuxArch arch) {
  final directory = Directory('${output.path}/linux')
    ..createSync(recursive: true);
  for (final entity in Directory(arch.output).listSync()) {
    final name = entity.uri.pathSegments.last;
    if (entity is File &&
        (name.endsWith('.deb') ||
            name.endsWith('.rpm') ||
            name.endsWith('.tar.zst'))) {
      _copy(entity.path, '${directory.path}/$name');
    }
  }
  _copyDirectory(
    Directory('${arch.output}/symbols'),
    Directory('${output.path}/symbols/linux-${arch.name}'),
  );
}

String? _repositoryOf(List<String> arguments) {
  final index = arguments.indexOf('--repo');
  final named = index >= 0 && index + 1 < arguments.length
      ? arguments[index + 1]
      : Platform.environment[updateRepositoryVariable];
  if (named == null || named.isEmpty) {
    stdout.writeln(
      'No --repo or $updateRepositoryVariable: this release will not look for '
      'updates and carries no manifest.',
    );
    return null;
  }
  if (!RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(named)) {
    fail('--repo is owner/name, not $named.');
  }
  return named;
}

String? gatewayDefines() {
  final named = Platform.environment[gatewayDefinesVariable];
  final file = File(
    named ?? '${Directory.current.parent.path}/$gatewayDefinesFile',
  );
  if (file.existsSync()) return file.absolute.path;
  if (named != null) {
    fail('$gatewayDefinesVariable names $named, which does not exist.');
  }
  return null;
}

String? _gatewayDefine() => switch (gatewayDefines()) {
  final path? => '--dart-define-from-file=$path',
  null => null,
};

String? _repositoryDefine(String? repository) => repository == null
    ? null
    : '--dart-define=$updateRepositoryVariable=$repository';

List<String> laidOutBy({
  required bool android,
  required bool windows,
  required bool linux,
}) => <String>[
  if (android) ...<String>['android', 'symbols/apk', 'symbols/aab'],
  if (windows) ...<String>['windows', 'service', 'symbols/windows'],
  if (linux) ...<String>[
    'linux',
    for (final arch in LinuxArch.values) 'symbols/linux-${arch.name}',
  ],
];

/// Why this run cannot be laid over what [output] holds, or null.
String? replacementComplaint(
  Directory output, {
  required List<WindowsArch> architectures,
  required bool windows,
  required bool linux,
  required bool signing,
}) {
  final lost = <String>[
    for (final arch in WindowsArch.values)
      if (!architectures.contains(arch))
        for (final (built, directory) in <(bool, String)>[
          (windows, 'service/${arch.name}'),
          (linux, 'symbols/linux-${arch.name}'),
        ])
          if (built && Directory('${output.path}/$directory').existsSync())
            directory,
  ];
  if (lost.isNotEmpty) {
    return '${output.path} also holds ${lost.join(' and ')}, which this run '
        'would remove and not build. Build both architectures, or move that '
        'release away first.';
  }
  if (!signing && signedManifest(output).isNotEmpty) {
    return '${output.path} carries a signed $updateManifestName, which would '
        'describe files this run replaces. Pass --repo or set '
        '$updateRepositoryVariable to sign it again.';
  }
  return null;
}

List<File> signedManifest(Directory output) => <File>[
  for (final name in <String>[updateManifestName, updateSignatureName])
    if (File('${output.path}/$name') case final file when file.existsSync())
      file,
];

/// Before a part goes in: the manifest describes files the part replaces.
void dropManifest(Directory output) {
  for (final file in signedManifest(output)) {
    file.deleteSync();
  }
}

/// Answers whether [output] is signed. Fails for a release that was and cannot
/// be again.
Future<bool> describeRelease(
  Directory output, {
  required bool signed,
  required Future<bool> Function() sign,
}) async {
  final written = await sign();
  if (signed && !written) {
    throw const LaneFailure(
      'the release was signed and there is no key to sign it again',
    );
  }
  await writeChecksums(output);
  return written;
}

/// In the shape `sha256sum -c` reads back.
Future<void> writeChecksums(Directory output) async {
  final lines = await Future.wait(<Future<String>>[
    for (final file in _files(output))
      if (file.path.substring(output.path.length + 1).replaceAll(r'\', '/')
          case final name when name != 'SHA256SUMS')
        _sha256OfFile(file.path).then((sum) => '$sum  $name'),
  ]);
  lines.sort();
  writeAtomically(File('${output.path}/SHA256SUMS'), '${lines.join('\n')}\n');
}

Future<String> _sha256OfFile(String path) => Isolate.run(() async {
  final sink = Sha256().newHashSink();
  await File(path).openRead().forEach(sink.add);
  sink.close();
  return (await sink.hash()).bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
});

String _listing(Directory output) {
  final lines = <String>[];
  for (final file in _files(output)) {
    final relative = file.path.substring(output.path.length + 1);
    final megabytes = (file.lengthSync() / (1024 * 1024)).toStringAsFixed(1);
    lines.add('  $relative — $megabytes MB');
  }
  lines.sort();
  return lines.join('\n');
}

List<File> _files(Directory directory) => directory
    .listSync(recursive: true)
    .whereType<File>()
    .where((file) => !file.path.contains('${Platform.pathSeparator}symbols'))
    .where((file) {
      final name = file.uri.pathSegments.last;
      return name != pendingFile && !name.endsWith('.tmp');
    })
    .toList();

List<String> _dateOf(List<String> arguments) {
  final flag = arguments.indexOf('--date');
  if (flag < 0 || flag + 1 >= arguments.length) return const <String>[];
  return <String>['--date', arguments[flag + 1]];
}

void _copy(String from, String to) {
  final source = File(from);
  if (!source.existsSync()) fail('$from was not built.');
  Directory(File(to).parent.path).createSync(recursive: true);
  source.copySync(to);
}

void _copyDirectory(Directory from, Directory to) {
  if (!from.existsSync()) return;
  for (final entry in from.listSync(recursive: true).whereType<File>()) {
    final relative = entry.path.substring(from.path.length + 1);
    _copy(entry.path, '${to.path}/$relative');
  }
}
