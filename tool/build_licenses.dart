// Collects the licences of what no toolchain knows about (Go modules, drivers,
// fonts, flags) into the asset the licence screen reads.
//
//   dart run tool/build_licenses.dart [--check [--complete]]

import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/data/licenses/notices_format.dart';

import 'script_support.dart';

const String assetPath = 'assets/licenses/third_party.txt';

const Map<String, String> fileComponents = <String, String>{
  applicationComponent: 'LICENSE',
  'Verqis, additional permissions': 'NOTICE',
  'Inter (rsms/inter)': 'assets/fonts/Inter-LICENSE.txt',
  'JetBrains Mono (JetBrains/JetBrainsMono)':
      'assets/fonts/JetBrainsMono-LICENSE.txt',
  'Lucide icons (lucide-icons/lucide)': 'assets/fonts/Lucide-LICENSE.txt',
  'Lucide.ttf, built from that set by lucide_icons_flutter (vqh2602)':
      'tool/licenses/lucide-icons-flutter-mit.txt',
  'Wintun (wintun.net)': 'tool/licenses/wintun-prebuilt-binaries.txt',
  'Mullvad split tunnel driver (mullvad/win-split-tunnel), '
          'taken under the MPL half of its dual licence':
      'tool/licenses/mullvad-split-tunnel-mpl.txt',
  'github.com/amnezia-vpn/amneziawg-windows (SPDX MIT headers and no licence '
          'file; this is the licence of the upstream it forks)':
      'tool/licenses/wireguard-windows-mit.txt',
  'Country flags (flagcdn.com)': 'tool/licenses/flagcdn-public-domain.txt',
  'Country names (Unicode CLDR)': 'tool/licenses/unicode-cldr.txt',
  'Recorded QUIC Initial decoy (bol-van/zapret2, files/fake)':
      'tool/licenses/zapret2-mit.txt',
  'Client-side chain of WireGuard sessions, adapted from WG Tunnel '
          '(wgtunnel/wgtunnel-core, bind/netstack.go and hop/outer.go)':
      'tool/licenses/wgtunnel-core-mit.txt',
};

/// The only reason a module without a licence file is not an error.
const Set<String> modulesCoveredByFile = <String>{
  'github.com/amnezia-vpn/amneziawg-windows/v3',
};

/// Licensed as the application, so not third-party notices.
const Set<String> ownModules = <String>{
  'verqis-service',
  'verqis-awg-router',
  'verqis.local/dpi',
  'verqis.local/dpiprobe',
  'verqis.local/enginecommon',
  'verqis.local/netkit',
  'verqis.local/pqpsk',
  'verqis.local/wgextras',
  'verqis.local/xrayprobe',
};

const List<String> _licenseNames = <String>[
  'LICENSE',
  'LICENSE.md',
  'LICENSE.txt',
  'COPYING',
  'COPYING.md',
  'LICENCE',
];

/// `android` is asked with cgo off, since plain `go list` refuses there.
class GoContext {
  const GoContext(
    this.directory,
    this.packages,
    this.goos, {
    this.modFile,
    this.workspace = false,
  });

  final String directory;
  final List<String> packages;
  final String goos;

  /// In workspace mode `-mod` may only be `readonly`.
  final bool workspace;

  /// The committed file lists modules the patch removed.
  final String? modFile;
}

final List<GoContext> goContexts = <GoContext>[
  const GoContext(
    '../verqis-service',
    <String>['./cmd/...'],
    'windows',
    modFile: serviceModFile,
  ),
  const GoContext(
    '../verqis-service',
    <String>['./cmd/...'],
    'linux',
    modFile: serviceModFile,
  ),
  const GoContext(
    engineWorkspace,
    <String>['github.com/amnezia-vpn/amnezia-libxray', 'verqis-awg-router'],
    'android',
    workspace: true,
  ),
];

const String engineWorkspace = 'build/engines';

const String serviceModFile = 'build/service/build.mod';

Future<void> main(List<String> arguments) async {
  final (bool checking, bool complete) = switch (arguments) {
    [] => (false, false),
    ['--check'] => (true, false),
    ['--check', '--complete'] => (true, true),
    _ => fail(
      'Usage: dart run tool/build_licenses.dart [--check [--complete]]',
    ),
  };
  if (!File('pubspec.yaml').existsSync()) {
    fail('Run this from the project root.');
  }

  final File asset = File(assetPath);
  final (String? notices, NoticesFailure? gap) = await collectNotices();

  if (!checking) {
    if (notices == null) {
      fail('${gap?.reason}\nThe asset in git was left alone.');
    }
    await asset.parent.create(recursive: true);
    asset.writeAsStringSync(notices);
    stdout.writeln(
      '$assetPath — ${_entryCount(notices)} entries, '
      '${(notices.length / 1024).round()} KB',
    );
    return;
  }

  if (!asset.existsSync()) {
    fail('$assetPath does not exist. Run this without --check first.');
  }
  final String carried = asset.readAsStringSync();

  if (notices == null) {
    // A graph that is here but unreadable must not pass as absent.
    if (complete || gap?.kind == NoticesGap.unreadable) {
      fail(
        '$assetPath could not be checked against the Go modules.\n'
        '${gap?.reason}',
      );
    }
    final String? complaint = fileComponentsComplaint(carried);
    if (complaint != null) fail(complaint);
    stdout.writeln(
      '$assetPath agrees with the files in this repository. '
      'Not checked against the Go modules: ${gap?.reason}',
    );
    return;
  }

  if (_normalize(carried) != _normalize(notices)) {
    fail(
      '$assetPath is not what the sources say. Run '
      '`dart run tool/build_licenses.dart` and commit the result.',
    );
  }
  stdout.writeln('$assetPath is up to date.');
}

/// Null when the asset matches the files in this repository.
String? fileComponentsComplaint(String carried) {
  final Map<String, String> byComponent = <String, String>{
    for (final LicenseNotice notice in parseNotices(carried))
      for (final String component in notice.components) component: notice.text,
  };

  for (final MapEntry<String, String> entry in fileComponents.entries) {
    final String? carriedText = byComponent[entry.key];
    if (carriedText == null) {
      return '$assetPath does not carry «${entry.key}». Run '
          '`dart run tool/build_licenses.dart` and commit the result.';
    }
    final File file = File(entry.value);
    if (!file.existsSync()) {
      return '${entry.key} has no licence text: ${entry.value} is missing.';
    }
    if (carriedText != _normalize(file.readAsStringSync())) {
      return '$assetPath carries a different licence for «${entry.key}» than '
          '${entry.value}. Run `dart run tool/build_licenses.dart` and commit '
          'the result.';
    }
  }
  return null;
}

/// Null on success, otherwise why the committed asset was left alone.
Future<String?> refreshLicenses() async {
  final (String? notices, NoticesFailure? gap) = await collectNotices();
  if (notices == null) return gap?.reason;

  final File asset = File(assetPath);
  if (asset.existsSync() &&
      _normalize(asset.readAsStringSync()) == _normalize(notices)) {
    return null;
  }
  await asset.parent.create(recursive: true);
  asset.writeAsStringSync(notices);
  return null;
}

/// Only an absent graph may leave the gate green.
enum NoticesGap { absent, unreadable }

final RegExp _directoryReplacement = RegExp(
  r'^\s*(?:replace\s+)?(\S+)\s+=>\s+(\S+)\s*$',
  multiLine: true,
);

typedef Replacement = ({String module, String directory});

List<Replacement> missingReplacements(
  String modFile, {
  required String within,
}) {
  final missing = <Replacement>[];
  for (final RegExpMatch match in _directoryReplacement.allMatches(modFile)) {
    final String target = match.group(2)!;
    final bool absolute =
        target.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(target);
    if (Directory(absolute ? target : '$within/$target').existsSync()) continue;
    missing.add((module: match.group(1)!, directory: target));
  }
  return missing;
}

typedef NoticesFailure = ({NoticesGap kind, String reason});

/// Exactly one of the two is null.
Future<(String?, NoticesFailure?)> collectNotices() async {
  final Map<String, Set<String>> byText = <String, Set<String>>{};

  for (final MapEntry<String, String> entry in fileComponents.entries) {
    final File file = File(entry.value);
    if (!file.existsSync()) {
      fail('${entry.key} has no licence text: ${entry.value} is missing.');
    }
    _add(byText, _normalize(file.readAsStringSync()), entry.key);
  }

  for (final GoContext context in goContexts) {
    if (!Directory(context.directory).existsSync()) {
      return (
        null,
        (
          kind: NoticesGap.absent,
          reason:
              '${context.directory} is not here, so the Go modules it carries '
              'cannot be listed.',
        ),
      );
    }
    final String? gone = missingBuild(context);
    if (gone != null) {
      return (null, (kind: NoticesGap.absent, reason: gone));
    }
    final String? failure = await _addGoModules(byText, context);
    if (failure != null) {
      return (null, (kind: NoticesGap.unreadable, reason: failure));
    }
  }

  return (renderNotices(byText), null);
}

/// `go.mod` is not a fallback: it still lists what the patch removed.
String? missingBuild(GoContext context) {
  final String? modFile = context.modFile;
  if (modFile == null) return null;
  final File file = File(modFile);
  if (!file.existsSync()) {
    return '$modFile is not here: ${context.directory} has not been built in '
        'this checkout, and its go.mod lists modules the build does not carry.';
  }

  final List<Replacement> missing = missingReplacements(
    file.readAsStringSync(),
    within: context.directory,
  );
  if (missing.isEmpty) return null;

  final Replacement first = missing.first;
  return '$modFile replaces ${first.module} with ${first.directory}, which is '
      'not here: the artifact has not been built on this machine since that '
      'directory was cleaned. Build it again, or delete $modFile beside its '
      '`.sum` — the next build writes both.';
}

void _add(Map<String, Set<String>> byText, String text, String component) {
  byText.putIfAbsent(text, () => <String>{}).add(component);
}

typedef GoModule = ({String path, String version, String directory});

Set<GoModule> listedModules(String listing) => <GoModule>{
  for (final String line in const LineSplitter().convert(listing))
    if (line.split('\t') case [
      final String path,
      final String version,
      final String directory,
    ])
      (path: path, version: version, directory: directory),
};

Future<String?> _addGoModules(
  Map<String, Set<String>> byText,
  GoContext context,
) async {
  final ProcessResult result = await Process.run(
    'go',
    <String>[
      'list',
      if (context.modFile case final String modFile)
        '-modfile=${File(modFile).absolute.path}',
      '-deps',
      '-f',
      '{{if .Module}}{{.Module.Path}}\t{{.Module.Version}}\t{{.Module.Dir}}{{end}}',
      ...context.packages,
    ],
    workingDirectory: context.directory,
    environment: <String, String>{
      'GOOS': context.goos,
      if (context.goos == 'android') 'CGO_ENABLED': '0',
      if (!context.workspace) 'GOFLAGS': '-mod=mod',
    },
  );
  if (result.exitCode != 0) {
    return 'go list failed in ${context.directory}:\n${result.stderr}';
  }

  for (final GoModule module in listedModules(result.stdout as String)) {
    final (:String path, :String version, :String directory) = module;
    if (ownModules.contains(path) || modulesCoveredByFile.contains(path)) {
      continue;
    }
    if (directory.isEmpty) {
      return '$path is not in the module cache of ${context.directory}. '
          'Run `go mod download` there and try again.';
    }

    final File? file = _licenseFile(Directory(directory));
    if (file == null) {
      fail(
        '$path $version carries no licence file in $directory. Add it to '
        'fileComponents in this script with a text taken from its source, or '
        'to modulesCoveredByFile once it is.',
      );
    }
    _add(
      byText,
      _normalize(file.readAsStringSync()),
      version.isEmpty ? path : '$path $version',
    );
  }
  return null;
}

File? _licenseFile(Directory directory) {
  for (final String name in _licenseNames) {
    final File file = File('${directory.path}/$name');
    if (file.existsSync()) return file;
  }
  return null;
}

String _normalize(String text) => text.replaceAll('\r\n', '\n').trim();

int _entryCount(String notices) => noticesSeparator.allMatches(notices).length;
