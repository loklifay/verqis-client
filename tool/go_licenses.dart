// The licences of the Go modules the native artifacts are built from, checked
// before a build.

import 'dart:io';

import 'package:cryptography/cryptography.dart';

class PinnedLicense {
  const PinnedLicense({
    required this.module,
    required this.spdx,
    required this.digest,
    required this.risk,
  });

  final String module;
  final String spdx;

  final String digest;

  final String risk;
}

/// Modules that have changed their licence or that the whole build depends on.
const List<PinnedLicense> pinnedLicenses = <PinnedLicense>[
  PinnedLicense(
    module: 'github.com/amnezia-vpn/amnezia-tun2socks/v2',
    spdx: 'MIT',
    digest: '796abbf6d0258a01321f88f72c1d712417acdd75342510f0796f7c567b6f05e5',
    risk:
        'the default branch of the fork carries GPL-3.0, and a version that '
        'brings it puts the service and the APK under GPL-3.0 too',
  ),
];

const List<String> _licenseNames = <String>[
  'LICENSE',
  'LICENSE.md',
  'LICENSE.txt',
  'COPYING',
];

/// Null when every pinned module still carries its expected licence.
Future<String?> licenseComplaint({
  required String go,
  required Directory module,
  Map<String, String>? environment,
}) async {
  for (final PinnedLicense pinned in pinnedLicenses) {
    // `go list` answers an empty module cache with an empty directory.
    var located = await _locate(go, module, environment, pinned.module);
    if (located == null) {
      await Process.run(
        go,
        <String>['mod', 'download', pinned.module],
        workingDirectory: module.path,
        environment: environment,
      );
      located = await _locate(go, module, environment, pinned.module);
    }
    if (located == null) {
      return '${pinned.module} is not in the module graph of ${module.path}, '
          'so the licence it is pinned to cannot be checked. Drop it from '
          'tool/go_licenses.dart if the artifact no longer carries it.';
    }
    final complaint = await licenseComplaintIn(
      located.directory,
      pinned,
      version: located.version,
    );
    if (complaint != null) return complaint;
  }
  return null;
}

Future<String?> licenseComplaintIn(
  Directory directory,
  PinnedLicense pinned, {
  String version = '',
}) async {
  final named = version.isEmpty ? pinned.module : '${pinned.module} $version';
  final file = _licenseFile(directory);
  if (file == null) {
    return '$named carries no licence file in ${directory.path}. It is '
        'expected to be ${pinned.spdx}: ${pinned.risk}.';
  }

  final digest = _hex((await Sha256().hash(file.readAsBytesSync())).bytes);
  if (digest == pinned.digest) return null;

  return '$named no longer carries the ${pinned.spdx} licence this build '
      'assumes: ${file.path} hashes to $digest, not ${pinned.digest}. Read it '
      'before raising the version — ${pinned.risk}.';
}

File? _licenseFile(Directory directory) {
  for (final String name in _licenseNames) {
    final file = File('${directory.path}/$name');
    if (file.existsSync()) return file;
  }
  return null;
}

Future<({String version, Directory directory})?> _locate(
  String go,
  Directory module,
  Map<String, String>? environment,
  String path,
) async {
  final result = await Process.run(
    go,
    <String>['list', '-m', '-f', '{{.Version}}\t{{.Dir}}', path],
    workingDirectory: module.path,
    environment: environment,
  );
  if (result.exitCode != 0) return null;

  // The cache root may contain spaces, so split on the first tab.
  final line = (result.stdout as String).trim();
  final tab = line.indexOf('\t');
  if (tab < 0) return null;
  final directory = line.substring(tab + 1).trim();
  if (directory.isEmpty) return null;
  return (version: line.substring(0, tab), directory: Directory(directory));
}

String _hex(List<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
