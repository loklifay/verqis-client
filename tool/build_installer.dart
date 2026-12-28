// Builds the Windows installer, one per architecture: the drivers of one do
// not load on the other.
//
//   dart run tool/build_installer.dart [--arch x64|arm64] [--culture en-us]
//
//   Needs, run first:
//   dart run tool/fetch_wintun.dart --arch <arch>
//   dart run tool/fetch_split_tunnel.dart --arch <arch>
//   flutter build windows --release
//   dart run tool/build_service.dart --arch <arch>
//   dart run tool/build_cli.dart

import 'dart:convert';
import 'dart:io';

import 'build_licenses.dart';
import 'gen_version.dart' show readFullVersion, readVersion, versionIn;
import 'installer_window.dart' show buildInstallerWindow;
import 'pe_machine.dart';
import 'windows_arch.dart';
import 'windows_resources.dart'
    show fileVersionNumbers, isSigned, readFileVersion;
import 'script_support.dart';

const String installerDirectory = 'windows/installer';
const String generatedPlugins = 'windows/flutter/generated_plugins.cmake';
const String outputDirectory = 'build/installer';
const String iconFile = 'windows/runner/resources/app_icon.ico';

const String productFolder = 'Verqis';
const String licenseFile = 'LICENSE';

const String noticesAsset = 'assets/licenses/third_party.txt';
const String flutterNotices = 'data/flutter_assets/NOTICES.Z';

const String bundleLicense = '$outputDirectory/License.txt';

const String installerNotices = 'tool/licenses/wix-ms-rl.txt';
const String installerComponent =
    'WiX Toolset (wixtoolset/wix): Burn and the libraries of the installer window';

/// One left by an older build would be harvested into the MSI.
const String staleNotices = 'ThirdPartyNotices.txt';

/// Without this `wix build` fails on an unknown element, far from the cause.
const List<String> extensions = <String>[
  'WixToolset.BootstrapperApplications.wixext',
  'WixToolset.Util.wixext',
];

const List<String> serviceFiles = <String>[
  'verqis-service.exe',
  'wintun.dll',
  'mullvad-split-tunnel.sys',
  'mullvad-split-tunnel.cat',
  'mullvad-split-tunnel.inf',
];

List<String> requiredFiles(WindowsArch interface) => <String>[
  'verqis_client.exe',
  'bin/verqis.exe',
  ...runtimeLibraries(interface),
];

const List<String> versionedFiles = <String>[
  'verqis_client.exe',
  'bin/verqis.exe',
];

/// A Visual Studio with no redist folder copies none. Native arm64 code imports
/// nothing from `vcruntime140_1.dll`.
List<String> runtimeLibraries(WindowsArch interface) => <String>[
  'msvcp140.dll',
  'vcruntime140.dll',
  if (interface == WindowsArch.x64) 'vcruntime140_1.dll',
];

/// `dartjni.dll` is the Android-only half of `jni`.
const List<String> unshippedFiles = <String>['dartjni.dll'];

Set<String> linkedPlugins(String generatedPluginsCmake) {
  final list = RegExp(r'list\(APPEND FLUTTER_PLUGIN_LIST([^)]*)\)')
      .firstMatch(generatedPluginsCmake);
  return <String>{
    for (final name in (list?[1] ?? '').split(RegExp(r'\s+')))
      if (name.isNotEmpty) name,
  };
}

/// The folder only accumulates, and the package harvests it whole.
List<String> staleLibraries(
  Iterable<String> names,
  Set<String> plugins,
  WindowsArch interface,
) {
  final runtime = RegExp(r'^(msvcp|vcruntime|concrt|vccorlib|vcomp)\d');
  return <String>[
    for (final name in names)
      if (name.toLowerCase() case final lower
          when lower.endsWith('.dll') &&
              ((lower.endsWith('_plugin.dll') &&
                      !plugins.contains(
                        lower.substring(0, lower.length - '_plugin.dll'.length),
                      )) ||
                  (runtime.hasMatch(lower) &&
                      !runtimeLibraries(interface).contains(lower))))
        name,
  ]..sort();
}

/// An older executable loses to the copy installed, and the upgrade then
/// deletes it.
List<String> outdatedExecutables(
  Map<String, String?> versions,
  String release,
) => <String>[
  for (final MapEntry(:key, :value) in versions.entries)
    if (value != release) '$key (${value ?? 'no version'})',
]..sort();

const String signingThumbprintVariable = 'VERQIS_SIGNING_THUMBPRINT';
const String timestampUrl = 'http://timestamp.digicert.com';

Future<void> main(List<String> given) async {
  if (!Platform.isWindows) {
    fail('The Windows installer is built on Windows.');
  }
  if (!File('pubspec.yaml').existsSync()) {
    fail('Run this from the project root.');
  }

  final (arch, arguments) = takeArch(given);
  final culture = _culture(arguments);
  final wix = _wix();
  await _checkExtensions(wix);
  final (interface, release) = _interface(arch);
  _checkInputs(interface, release, arch.serviceBin);
  _checkMachines(arch, interface, release);

  final licences = await refreshLicenses();
  if (licences != null) {
    stderr.writeln('! licences not refreshed: $licences');
  }

  final version = _version();
  final output = Directory(outputDirectory)..createSync(recursive: true);
  _writeNotices(release);
  final msi = '${output.path}/${msiName(arch)}';
  final bundle = '${output.path}/${bundleName(arch)}';
  await _signPayload(<String>[release, arch.serviceBin]);

  await run(wix, <String>[
    'build',
    '-arch',
    arch.name,
    '-culture',
    culture,
    '-ext',
    'WixToolset.Util.wixext',
    '-loc',
    '$installerDirectory/Package.$culture.wxl',
    '-d',
    'Version=$version',
    '-d',
    'ProductFolder=$productFolder',
    '-d',
    'IconFile=${absolute(iconFile)}',
    '-d',
    'ReleaseDir=${absolute(release)}',
    '-d',
    'ServiceDir=${absolute(arch.serviceBin)}',
    '-o',
    msi,
    '$installerDirectory/Package.wxs',
  ]);
  await _sign(msi);

  final window = await buildInstallerWindow(arch, version: version);
  await _sign(window);

  await run(wix, <String>[
    'build',
    '-arch',
    arch.name,
    '-culture',
    culture,
    for (final extension in extensions) ...<String>['-ext', extension],
    '-b',
    absolute(installerDirectory),
    '-loc',
    '$installerDirectory/Bundle.wxl',
    '-d',
    'Version=$version',
    '-d',
    'ProductFolder=$productFolder',
    '-d',
    'IconFile=${absolute(iconFile)}',
    '-d',
    'DisplayVersion=${readVersion(File('pubspec.yaml'))}',
    '-d',
    'LicenseFile=${absolute(bundleLicense)}',
    '-d',
    'MsiFile=${absolute(msi)}',
    '-d',
    'UiFile=$window',
    '-d',
    'Arch=${arch.name}',
    '-o',
    bundle,
    '$installerDirectory/Bundle.wxs',
  ]);
  await _signBundle(wix, bundle);

  stdout
    ..writeln('$bundle — ${File(bundle).lengthSync()} bytes')
    ..writeln('Install with a double click, or `${bundleName(arch)} /quiet`.');
}

String msiName(WindowsArch arch) => 'Verqis-${arch.name}.msi';

String bundleName(WindowsArch arch) => 'VerqisSetup-${arch.name}.exe';

(WindowsArch, String) _interface(WindowsArch arch) {
  final own = arch.flutterBundle('Release');
  if (Directory(own).existsSync()) return (arch, own);
  final emulated = WindowsArch.x64.flutterBundle('Release');
  stdout.writeln('No $own: the interface is $emulated, run emulated.');
  return (WindowsArch.x64, emulated);
}

void _checkMachines(WindowsArch arch, WindowsArch interface, String release) {
  final complaints = machineComplaints(
    packedMachines(release, arch.serviceBin),
    arch,
    interface: interface,
  );
  if (complaints.isNotEmpty) {
    fail('Not built for ${arch.name}:\n  ${complaints.join('\n  ')}');
  }
}

Map<String, int?> packedMachines(String release, String service) =>
    <String, int?>{
      for (final file in Directory(
        release,
      ).listSync(recursive: true).whereType<File>())
        if (file.path.substring(release.length + 1).replaceAll(r'\', '/')
            case final name when !unshippedFiles.contains(name))
          name: _machineOf(file),
      for (final name in serviceFiles)
        if (File('$service/$name') case final file when file.existsSync())
          name: _machineOf(file),
    };

const int _headerBytes = 4096;

int? _machineOf(File file) {
  final handle = file.openSync();
  try {
    return peMachine(handle.readSync(_headerBytes));
  } finally {
    handle.closeSync();
  }
}

void _writeNotices(String release) {
  final StringBuffer notices = StringBuffer();
  final File asset = File(noticesAsset);
  if (asset.existsSync()) {
    notices.write(asset.readAsStringSync());
  } else {
    stderr.writeln(
      '! no $noticesAsset — the notices will miss everything '
      'that is not a pub package.',
    );
  }

  final File pub = File('$release/$flutterNotices');
  if (pub.existsSync()) {
    notices.write(utf8.decode(gzip.decode(pub.readAsBytesSync())));
  } else {
    stderr.writeln(
      '! no ${pub.path} — the notices will miss the pub '
      'packages. Run `flutter build windows --release` first.',
    );
  }

  notices
    ..write('\n${''.padRight(80, '-')}\n$installerComponent\n\n')
    ..write(File(installerNotices).readAsStringSync());

  final File stale = File('$release/$staleNotices');
  if (stale.existsSync()) stale.deleteSync();

  File(bundleLicense).writeAsStringSync(
    '${File(licenseFile).readAsStringSync()}\n'
    '${''.padRight(80, '-')}\n'
    'The licences of everything this installer carries follow.\n'
    '${''.padRight(80, '-')}\n\n'
    '$notices',
  );
}

String _culture(List<String> arguments) {
  if (arguments.isEmpty) return 'en-us';
  if (arguments.length == 2 && arguments.first == '--culture') {
    return arguments.last;
  }
  fail(
    'Usage: dart run tool/build_installer.dart [--arch x64|arm64] '
    '[--culture en-us]',
  );
}

String _wix() {
  final candidates = <String>[
    'wix.exe',
    '${Platform.environment['USERPROFILE']}\\.dotnet\\tools\\wix.exe',
  ];
  for (final candidate in candidates) {
    try {
      final result = Process.runSync(candidate, <String>['--version']);
      if (result.exitCode == 0) return candidate;
    } on ProcessException {
      continue;
    }
  }
  fail(
    'No WiX. Install it with `dotnet tool install --global wix` and accept '
    'its licence with `wix eula accept wix7`.',
  );
}

Future<void> _checkExtensions(String wix) async {
  final result = await Process.run(wix, <String>['extension', 'list', '-g']);
  final installed = '${result.stdout}';
  final missing = extensions
      .where((extension) => !installed.contains(extension))
      .toList();
  if (missing.isEmpty) return;
  fail(
    'WiX is missing ${missing.join(', ')}. Add them with:\n'
    '${missing.map((name) => '  wix extension add -g $name').join('\n')}',
  );
}

void _checkInputs(WindowsArch interface, String release, String service) {
  final missing = <String>[
    for (final name in requiredFiles(interface))
      if (!File('$release/$name').existsSync()) name,
  ];
  if (missing.isNotEmpty) {
    fail(
      'The release bundle has no ${missing.join(', ')}.\n'
      'Run `flutter build windows --release` and '
      '`dart run tool/build_cli.dart` first.',
    );
  }
  final absent = <String>[
    for (final name in serviceFiles)
      if (!File('$service/$name').existsSync()) name,
  ];
  if (absent.isNotEmpty) {
    fail(
      '$service has no ${absent.join(', ')}.\n'
      'Run the fetch scripts and `dart run tool/build_service.dart` with the '
      'same --arch first.',
    );
  }
  final outdated = outdatedExecutables(<String, String?>{
    for (final name in versionedFiles) name: readFileVersion('$release/$name'),
    '$service/verqis-service.exe': readFileVersion(
      '$service/verqis-service.exe',
    ),
  }, fileVersionNumbers(readFullVersion(File('pubspec.yaml'))));
  if (outdated.isNotEmpty) {
    fail(
      'Not built for this release: ${outdated.join(', ')}.\n'
      'Run the build that lays each down again.',
    );
  }
  final stale = staleLibraries(
    Directory(release)
        .listSync()
        .whereType<File>()
        .map((file) => file.uri.pathSegments.last),
    linkedPlugins(File(generatedPlugins).readAsStringSync()),
    interface,
  );
  if (stale.isNotEmpty) {
    fail(
      'The release bundle carries ${stale.join(', ')}, which this build no '
      'longer lays down. They are left from an older build and would ship: '
      'delete them from $release.',
    );
  }
  if (Directory('$release/geo').existsSync()) {
    fail(
      'The release bundle carries geo tables. They do not ship: run '
      '`dart run tool/build_service.dart` to lay the bundle out again.',
    );
  }
}

String _version() {
  final version = installerVersion(File('pubspec.yaml').readAsLinesSync());
  if (version == null) {
    fail(
      'No `version: major.minor.patch` in pubspec.yaml. Windows Installer '
      'reads three numbers and compares upgrades by them.',
    );
  }
  return version;
}

/// Windows Installer ignores a fourth field, so the third holds `patch * 100 +
/// build`.
const int maxBuildNumber = 99;
const int maxPatchNumber = 655;

/// `2026.9.8+1` becomes `26.9.801`, as the first field holds 255. Null when it
/// does not fit.
String? installerVersion(Iterable<String> pubspecLines) {
  final value = versionIn(pubspecLines);
  if (value == null) return null;
  final version = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?$')
      .firstMatch(value);
  if (version == null) return null;

  final major = version[1];
  final minor = version[2];
  final patch = int.tryParse(version[3] ?? '');
  final build = int.tryParse(version[4] ?? '0');
  if (major == null || minor == null || patch == null || build == null) {
    return null;
  }
  final year = int.tryParse(major);
  if (year == null || patch > maxPatchNumber || build > maxBuildNumber) {
    return null;
  }
  return '${year % 100}.$minor.${patch * 100 + build}';
}

String? get _thumbprint {
  final thumbprint = Platform.environment[signingThumbprintVariable];
  return thumbprint == null || thumbprint.isEmpty ? null : thumbprint;
}

/// Defender judges each file, not the package it came in.
Future<void> _signPayload(List<String> directories) async {
  if (_thumbprint == null) return;
  for (final directory in directories) {
    final executables = Directory(directory)
        .listSync(recursive: true)
        .whereType<File>()
        .where(
          (file) => RegExp(r'\.(exe|dll)$').hasMatch(file.path.toLowerCase()),
        );
    for (final file in executables) {
      if (!isSigned(file.readAsBytesSync())) await _sign(file.path);
    }
  }
}

/// The engine is signed on its own because reattaching it changes the bundle.
Future<void> _sign(String path) async {
  final thumbprint = _thumbprint;
  if (thumbprint == null) {
    stdout.writeln(
      '  not signed — set $signingThumbprintVariable to the thumbprint of a '
      'code signing certificate. Windows will warn about an unknown publisher '
      'and Defender judges every executable inside by itself until it is.',
    );
    return;
  }
  await run('signtool', <String>[
    'sign',
    '/sha1',
    thumbprint,
    '/fd',
    'sha256',
    '/tr',
    timestampUrl,
    '/td',
    'sha256',
    path,
  ]);
}

Future<void> _signBundle(String wix, String path) async {
  if (_thumbprint == null) {
    await _sign(path);
    return;
  }

  final engine = '$outputDirectory/burnengine.exe';
  await run(wix, <String>['burn', 'detach', path, '-engine', engine]);
  await _sign(engine);
  await run(wix, <String>[
    'burn',
    'reattach',
    path,
    '-engine',
    engine,
    '-o',
    path,
  ]);
  await _sign(path);
  File(engine).deleteSync();
}
