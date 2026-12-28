// The one gomobile artifact of this APK: two engines bound into a single AAR,
// since each artifact carries its own Go runtime, about a quarter of the APK.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'build_fingerprint.dart';
import 'build_licenses.dart';
import 'fetch_common.dart' show sha256Of;
import 'go_licenses.dart';
import 'go_runtime_clock.dart';
import 'go_toolchain.dart';
import 'patched_copy.dart' show moduleVersion;
import 'script_support.dart';
import 'xray_core_patch.dart' show xrayBuildTags;

/// [BoundEngines.mobile] catches a bump.
const String mobileModule = 'golang.org/x/mobile';

const String gradleProperties = 'android/gradle.properties';

String androidApiOf(String properties) {
  final match = RegExp(
    r'^verqis\.minSdk=(\d+)\s*$',
    multiLine: true,
  ).firstMatch(properties);
  return match?.group(1) ?? fail('$gradleProperties names no verqis.minSdk.');
}

/// The page size is for 16 KB devices, `-checklinkname=0` for the engines'
/// `//go:linkname`.
const String linkerFlags =
    '-w -s -buildid= -checklinkname=0 '
    '-extldflags=-Wl,-z,max-page-size=16384,--pack-dyn-relocs=android';

/// `-target android` would add the Intel pair, half the AAR.
const Map<String, String> abiByTarget = <String, String>{
  'android/arm64': 'arm64-v8a',
  'android/arm': 'armeabi-v7a',
};

const String gomobileLibrary = 'libgojni.so';

/// Answers where each patched copy is, by module path.
typedef EngineCopy = Future<Map<String, String>> Function({
  required String go,
  required Directory workspace,
  required String workRoot,
  Map<String, String>? environment,
});

final class BoundModule {
  const BoundModule({
    required this.directory,
    required this.importPath,
    required this.javaPackage,
    required this.engineModule,
    required this.engineVersion,
    this.versionSymbol,
  });

  final String directory;

  final String importPath;

  final String javaPackage;

  final String engineModule;
  final String engineVersion;

  final String? versionSymbol;
}

final class BoundEngines {
  const BoundEngines({
    required this.script,
    required this.modules,
    required this.copies,
    required this.javaPackage,
    required this.mobileVersion,
    required this.workRoot,
    required this.target,
  });

  final String script;

  final List<BoundModule> modules;

  final List<EngineCopy> copies;

  final String javaPackage;

  final String mobileVersion;

  final String workRoot;
  final String target;

  String get _artifactName => _baseNameOf(target);
}

/// [check] exits 1 when a bind is due instead of binding.
Future<void> bindEngines(
  BoundEngines artifact, {
  required String go,
  bool force = false,
  bool check = false,
}) async {
  if (!File('pubspec.yaml').existsSync()) {
    fail('Run this from the project root.');
  }
  for (final BoundModule module in artifact.modules) {
    if (!File('${module.directory}/go.mod').existsSync()) {
      fail('${module.directory} is not a Go module.');
    }
  }

  final _Toolchain toolchain = _findToolchain(go);
  final Directory workspace = await _writeWorkspace(artifact, toolchain);
  final ClockOverlay clock = await writeClockOverlay(
    go: toolchain.go,
    environment: toolchain.environment,
    into: Directory('${artifact.workRoot}/runtime-clock'),
    architectures: androidArchitectures,
  );

  for (final BoundModule module in artifact.modules) {
    final String engine = await moduleVersion(
      toolchain.go,
      workspace,
      module.engineModule,
      toolchain.environment,
    );
    if (engine != module.engineVersion) {
      fail(
        'The workspace resolves ${module.engineModule} $engine, not '
        '${module.engineVersion}. Raise the constant in ${artifact.script} '
        'together with ${module.directory}/go.mod, or the artifact would carry '
        'an engine nobody chose.',
      );
    }
    stdout.writeln('Engine ${module.engineModule} $engine');
  }

  // Over the workspace: the shared graph may resolve another version.
  final String? licence = await licenseComplaint(
    go: toolchain.go,
    module: workspace,
    environment: toolchain.environment,
  );
  if (licence != null) {
    fail(licence);
  }

  await _replaceEngineCopies(artifact, toolchain, workspace);

  final String resolved = await moduleVersion(
    toolchain.go,
    workspace,
    mobileModule,
    toolchain.environment,
  );
  if (resolved != artifact.mobileVersion) {
    fail(
      'The workspace resolves $mobileModule $resolved, not '
      '${artifact.mobileVersion}. Raise the version in ${artifact.script} '
      'once you have read what moved: the Java support classes come from the '
      'toolchain and their Go half comes from the graph.',
    );
  }

  final List<String> flags = _bindFlags(artifact);
  final List<String> packages = <String>[
    for (final BoundModule module in artifact.modules) module.importPath,
  ];
  final BuildInputs inputs = await _inputsOf(toolchain, workspace, <String>[
    ...flags,
    ...packages,
  ], clock: clock.digest);
  final File record = File('${artifact.workRoot}/$_recordName');
  final List<String> stale = force
      ? const <String>['asked to with --force']
      : staleReasons(
          current: inputs,
          recorded: record.existsSync() ? record.readAsStringSync() : null,
          output: await digestOf(File(artifact.target)),
          target: artifact.target,
        );
  if (stale.isEmpty) {
    stdout.writeln(
      '${artifact.target} is up to date: ${inputs.count} inputs match '
      '${record.path}',
    );
    return;
  }
  stdout.writeln('${artifact.target} is stale:');
  for (final String reason in summarize(stale)) {
    stdout.writeln('  $reason');
  }
  if (check) exit(1);

  final Map<String, String> environment = <String, String>{
    ...toolchain.environment,
    'GOBIN': absolute('${artifact.workRoot}/bin'),
    'PATH':
        '${absolute('${artifact.workRoot}/bin')}$_pathSeparator${toolchain.path}',
  };
  stdout.writeln('Installing gomobile $resolved into ${artifact.workRoot}/bin');
  for (final String command in <String>['gomobile', 'gobind']) {
    await run(
      toolchain.go,
      <String>['install', '$mobileModule/cmd/$command@$resolved'],
      directory: workspace,
      environment: environment,
    );
  }

  final String built = '${artifact.workRoot}/${artifact._artifactName}';
  stdout.writeln('Binding the AAR — this takes minutes');
  await run(
    absolute('${artifact.workRoot}/bin/${executableName('gomobile')}'),
    <String>['bind', ...flags, '-o', absolute(built), ...packages],
    directory: workspace,
    environment: <String, String>{
      ...environment,
      'GOFLAGS': withClockOverlay(Platform.environment['GOFLAGS'], clock.file),
    },
  );

  final File binary = File(built);
  if (!binary.existsSync()) {
    fail('gomobile reported success but $built is missing');
  }
  final Uint8List bytes = binary.readAsBytesSync();
  final List<String> complaints = artifactComplaints(
    bytes,
    javaPackage: artifact.javaPackage,
    bound: <String, String>{
      for (final BoundModule module in artifact.modules)
        module.javaPackage: module.importPath,
    },
  );
  if (complaints.isNotEmpty) {
    fail('$built failed its checks:\n${complaints.join('\n')}');
  }
  stdout.writeln(
    'Checked: ${abiByTarget.length} × $gomobileLibrary, '
    '${artifact.modules.length} binding packages, no assets',
  );

  final String digest = await sha256Of(bytes);
  final File aar = File(artifact.target);
  await moveInto(binary, aar);
  if (await digestOf(aar) != digest) {
    fail('${aar.path} is not the artifact the checks passed.');
  }
  // Written last, so a failed bind keeps the record and artifact in step.
  record.writeAsStringSync(
    BuildRecord(inputs: inputs, output: digest).encode(),
  );

  final String? licences = await refreshLicenses();
  if (licences != null) {
    stderr.writeln('! licences not refreshed: $licences');
  }

  stdout.writeln(
    '${artifact.target} — ${_megabytes(aar.lengthSync())}, '
    '${artifact.modules.length} engines',
  );
}

/// A workspace ignores the modules' `toolchain` lines, so theirs is copied in.
Future<Directory> _writeWorkspace(
  BoundEngines artifact,
  _Toolchain toolchain,
) async {
  final Directory workspace = Directory(artifact.workRoot);
  await workspace.create(recursive: true);
  final File file = File('${workspace.path}/go.work');
  if (file.existsSync()) file.deleteSync();

  await run(
    toolchain.go,
    <String>[
      'work',
      'init',
      for (final BoundModule module in artifact.modules)
        absolute(module.directory),
    ],
    directory: workspace,
    environment: toolchain.environment,
  );

  final String? pinned = _pinnedToolchain(artifact.modules);
  if (pinned != null) {
    await run(
      toolchain.go,
      <String>['work', 'edit', '-toolchain=$pinned'],
      directory: workspace,
      environment: toolchain.environment,
    );
  }
  return workspace;
}

String? _pinnedToolchain(List<BoundModule> modules) {
  final RegExp line = RegExp(r'^toolchain\s+(\S+)\s*$', multiLine: true);
  final Set<String> pinned = <String>{
    for (final BoundModule module in modules)
      if (line.firstMatch(
            File('${module.directory}/go.mod').readAsStringSync(),
          )?[1]
          case final String version)
        version,
  };
  if (pinned.length > 1) {
    fail('The engine modules pin different toolchains: ${pinned.join(', ')}');
  }
  return pinned.firstOrNull;
}

Future<void> _replaceEngineCopies(
  BoundEngines artifact,
  _Toolchain toolchain,
  Directory workspace,
) async {
  for (final EngineCopy prepare in artifact.copies) {
    final Map<String, String> patched = await prepare(
      go: toolchain.go,
      workspace: workspace,
      workRoot: artifact.workRoot,
      environment: toolchain.environment,
    );
    for (final MapEntry<String, String> copy in patched.entries) {
      await run(
        toolchain.go,
        <String>[
          'work',
          'edit',
          '-replace=${copy.key}=${copy.value.replaceAll(r'\', '/')}',
        ],
        directory: workspace,
        environment: toolchain.environment,
      );
    }
  }
}

const String _recordName = 'fingerprint.json';

/// The fingerprint reads the same list, so a flag change forces a bind.
List<String> _bindFlags(BoundEngines artifact) => <String>[
  '-target',
  abiByTarget.keys.join(','),
  '-androidapi',
  androidApiOf(File(gradleProperties).readAsStringSync()),
  '-javapkg=${artifact.javaPackage}',
  '-ldflags=$linkerFlags ${_versionStamps(artifact)}',
  '-tags=$xrayBuildTags',
  '-trimpath',
];

Future<BuildInputs> _inputsOf(
  _Toolchain toolchain,
  Directory workspace,
  List<String> bind, {
  required String clock,
}) async {
  final Map<String, String> modules = <String, String>{};
  final Map<String, String> files = <String, String>{};
  final String graph = await _read(
    toolchain.go,
    <String>['list', '-m', '-f', moduleListFormat, 'all'],
    workspace,
    toolchain.environment,
  );
  for (final GraphModule module in parseModuleList(graph)) {
    if (!module.fromDirectory) {
      modules[module.path] = module.resolved;
    } else if (module.directory.isEmpty) {
      fail('go list names no directory for ${module.path}');
    } else {
      files.addAll(
        await moduleFiles(Directory(module.directory), root: Directory.current),
      );
    }
  }
  if (files.isEmpty) {
    fail('go list named no module directory in ${workspace.path}');
  }

  final Object? goEnvironment = jsonDecode(
    await _read(
      toolchain.go,
      <String>['env', '-json', 'GOFLAGS', 'GOEXPERIMENT'],
      workspace,
      toolchain.environment,
    ),
  );
  return BuildInputs(
    toolchain: <String, String>{
      // Inside the workspace: its `go` line switches the toolchain.
      'go': await _read(
        toolchain.go,
        <String>['version'],
        workspace,
        toolchain.environment,
      ),
      if (goEnvironment is Map<String, Object?>)
        for (final MapEntry(:key, :value) in goEnvironment.entries)
          key: '$value',
      'ndk': toolchain.ndk,
      'javac': await _javac(),
      'android platforms': _platforms(toolchain.sdk),
      'bind': bind.join(' '),
      'runtime clock': clock,
    },
    modules: modules,
    files: files,
  );
}

/// Older JDKs print the version to stderr.
Future<String> _javac() async {
  try {
    final ProcessResult result = await Process.run(
      executableName('javac'),
      const <String>['-version'],
    );
    return '${result.stdout}${result.stderr}'.trim();
  } on ProcessException {
    fail('javac is not on PATH, and gomobile compiles the bindings with it.');
  }
}

/// gomobile picks the highest API level, so the whole list is fingerprinted.
String _platforms(String sdk) {
  final Directory platforms = Directory('$sdk/platforms');
  if (!platforms.existsSync()) return '';
  return (platforms
          .listSync()
          .whereType<Directory>()
          .where(
            (Directory platform) =>
                File('${platform.path}/android.jar').existsSync(),
          )
          .map(_baseName)
          .toList()
        ..sort())
      .join(' ');
}

String _versionStamps(BoundEngines artifact) => artifact.modules
    .where((BoundModule module) => module.versionSymbol != null)
    .map(
      (BoundModule module) =>
          '-X ${module.versionSymbol}=${module.engineVersion}',
    )
    .join(' ');

_Toolchain _findToolchain(String go) {
  final Map<String, String> environment = Platform.environment;
  final String path = environment['PATH'] ?? environment['Path'] ?? '';

  final String? sdk =
      environment['ANDROID_HOME'] ?? environment['ANDROID_SDK_ROOT'];
  if (sdk == null || !Directory(sdk).existsSync()) {
    fail('ANDROID_HOME is not set to an existing Android SDK.');
  }

  final Directory ndks = Directory('$sdk/ndk');
  final List<String> installed = ndks.existsSync()
      ? (ndks.listSync().whereType<Directory>().map(_baseName).toList()..sort())
      : <String>[];
  if (installed.isEmpty) {
    fail('No NDK under $sdk/ndk. Install one from the SDK manager.');
  }
  // A CI runner carries several NDKs, and the newest may not be the good one.
  final String? asked = Platform.environment['ANDROID_NDK_VERSION'];
  if (asked != null && asked.isNotEmpty && !installed.contains(asked)) {
    fail('ANDROID_NDK_VERSION is $asked, which is not under $sdk/ndk.');
  }
  final String ndkVersion = asked != null && asked.isNotEmpty
      ? asked
      : installed.last;
  final String ndk = '$sdk/ndk/$ndkVersion';
  stdout.writeln('Android SDK $sdk, NDK $ndkVersion');

  return _Toolchain(
    go: go,
    path: path,
    environment: <String, String>{'ANDROID_HOME': sdk, 'ANDROID_NDK_HOME': ndk},
    sdk: sdk,
    ndk: ndkVersion,
  );
}

/// A failure leaves the previous [target] as it was.
Future<void> moveInto(File built, File target) async {
  await target.parent.create(recursive: true);
  try {
    await built.rename(target.path);
    return;
  } on FileSystemException {
    final File partial = File('${target.path}.partial');
    try {
      await built.copy(partial.path);
      await partial.rename(target.path);
    } finally {
      if (partial.existsSync()) partial.deleteSync();
    }
  }
  await built.delete();
}

/// A package that failed to bind throws `NoClassDefFoundError` at the first
/// connection.
List<String> artifactComplaints(
  Uint8List aar, {
  required String javaPackage,
  required Map<String, String> bound,
}) {
  try {
    final Archive archive = ZipDecoder().decodeBytes(aar, verify: true);
    final Map<String, ArchiveFile> files = _filesOf(archive);
    final Iterable<String> libraries = files.keys.where(
      (String name) => name.startsWith('jni/'),
    );
    final Set<String> expected = <String>{
      for (final String abi in abiByTarget.values) 'jni/$abi/$gomobileLibrary',
    };
    // gomobile packs the directory beside a bound package whole, geo tables too.
    final Iterable<String> strays = files.keys.where(
      (String name) => name.startsWith('assets/'),
    );
    final List<String> complaints = <String>[
      for (final String name in expected)
        if (!files.containsKey(name)) 'It carries no $name.',
      for (final String name in libraries)
        if (!expected.contains(name))
          'It carries $name, which the bind was not asked for.',
      if (strays.isNotEmpty)
        'It carries ${strays.first}, which nothing in it reads.',
      ..._missingClasses(files['classes.jar'], javaPackage, bound),
    ];
    for (final String name in libraries) {
      files[name]?.decompress(SinkOutputStream(const _Discard()));
    }
    return complaints;
  } on ArchiveException catch (error) {
    return <String>['It does not read back: ${error.message}'];
  }
}

List<String> _missingClasses(
  ArchiveFile? jar,
  String javaPackage,
  Map<String, String> bound,
) {
  if (jar == null) return const <String>['It carries no classes.jar.'];
  final Iterable<String> classes = _filesOf(
    ZipDecoder().decodeBytes(jar.content, verify: true),
  ).keys.where((String name) => name.endsWith('.class'));
  final String prefix = javaPackage.replaceAll('.', '/');
  return <String>[
    if (!classes.contains('go/Seq.class'))
      'It has no go/Seq.class: the bind produced no bindings.',
    for (final MapEntry(key: package, value: importPath) in bound.entries)
      if (!classes.any((String name) => name.startsWith('$prefix/$package/')))
        'It carries no $prefix/$package/: $importPath was not bound into it.',
  ];
}

final class _Discard implements Sink<List<int>> {
  const _Discard();

  @override
  void add(List<int> data) {}

  @override
  void close() {}
}

Future<String> _read(
  String executable,
  List<String> arguments,
  Directory directory,
  Map<String, String> environment,
) async {
  final ProcessResult result = await Process.run(
    executable,
    arguments,
    workingDirectory: directory.path,
    environment: environment,
  );
  if (result.exitCode != 0) {
    fail(
      '${_baseNameOf(executable)} ${arguments.join(' ')} failed:\n'
      '${result.stderr}',
    );
  }
  return '${result.stdout}'.trim();
}

final class _Toolchain {
  const _Toolchain({
    required this.go,
    required this.path,
    required this.environment,
    required this.sdk,
    required this.ndk,
  });

  final String go;
  final String path;
  final Map<String, String> environment;
  final String sdk;

  final String ndk;
}

String get _pathSeparator => Platform.isWindows ? ';' : ':';

String _baseName(FileSystemEntity entity) => _baseNameOf(entity.path);

String _baseNameOf(String path) =>
    path.split(Platform.isWindows ? RegExp(r'[\\/]') : RegExp('/')).last;

String _megabytes(int bytes) => '${(bytes / 1e6).toStringAsFixed(1)} MB';

Map<String, ArchiveFile> _filesOf(Archive archive) => <String, ArchiveFile>{
  for (final ArchiveFile file in archive)
    if (file.isFile) file.name: file,
};
