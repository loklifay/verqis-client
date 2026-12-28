// Writes and signs `verqis-update.json`, with `tool/retracted_releases.json`,
// over a release `build_release.dart` laid out or CI assembled.
//
//   dart run tool/sign_update_manifest.dart --dir <release> --repo owner/name
//       [--complete]

import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

import 'package:verqis_client/data/update/update_key.dart';
import 'package:verqis_client/data/update/update_manifest.dart';
import 'package:verqis_client/domain/update/release_version.dart';
import 'package:verqis_client/domain/update/update_release.dart';

import 'build_release.dart' show apkNames;
import 'fetch_common.dart' show sha256Of;
import 'gen_version.dart' show readFullVersion, tagOf;
import 'stable_asset_names.dart' show stableName;

const String updateKeyPath = '../verqis-update.key';
const String retractedReleasesPath = 'tool/retracted_releases.json';
const Set<String> _retractionReasons = {'security', 'connection', 'data'};
const String _updateKeyVariable = 'VERQIS_UPDATE_KEY';

Future<void> main(List<String> arguments) async {
  String? named(String flag) {
    final index = arguments.indexOf(flag);
    return index >= 0 && index + 1 < arguments.length
        ? arguments[index + 1]
        : null;
  }

  final directory = named('--dir');
  final repository = named('--repo');
  if (directory == null || repository == null) {
    stderr.writeln(
      'Usage: dart run tool/sign_update_manifest.dart --dir <release> '
      '--repo owner/name [--complete]',
    );
    exit(64);
  }
  final version = readFullVersion(File('pubspec.yaml'));
  if (!await writeUpdateManifest(Directory(directory), version, repository)) {
    exit(1);
  }
  if (!arguments.contains('--complete')) return;
  final complaints = await updateComplaints(
    Directory(directory),
    version,
    repository,
  );
  if (complaints.isNotEmpty) {
    stderr.writeln(
      'An installed copy would not update from this release:\n'
      '  ${complaints.join('\n  ')}',
    );
    exit(1);
  }
  stdout.writeln('Every platform updates from it.');
}

/// Where the files lie before they are published, by platform.
Map<String, String> _assetPaths(String version) => <String, String>{
  for (final abi in apkNames.values)
    'android-$abi': 'android/verqis-$version-$abi.apk',
  'windows-x64': 'windows/VerqisSetup-$version-x64.exe',
  'windows-arm64': 'windows/VerqisSetup-$version-arm64.exe',
};

/// False when there is no key. The manifest names the files by [stableName].
Future<bool> writeUpdateManifest(
  Directory output,
  String version,
  String repository, {
  String? seed,
  DateTime? now,
  List<Object?>? retracted,
}) async {
  final withdrawn = _retracted(
    retracted ??
        jsonDecode(File(retractedReleasesPath).readAsStringSync())
            as List<Object?>,
    version,
  );
  seed ??= _seed();
  if (seed == null) {
    _noKey();
    return false;
  }
  final assets = <String, Object?>{};
  for (final MapEntry(key: platform, value: path) in _assetPaths(
    version,
  ).entries) {
    final file = File('${output.path}/$path');
    if (!file.existsSync()) continue;
    final bytes = file.readAsBytesSync();
    final name = _publishedName(path);
    assets[platform] = <String, Object?>{
      'name': name,
      'url': _downloadUrl(repository, version, name).toString(),
      'sha256': await sha256Of(bytes),
      'size': bytes.length,
    };
  }
  await _sign(output, version, assets, withdrawn, seed, now ?? DateTime.now());
  stdout.writeln(
    'Update manifest for v$version, ${assets.length} assets, signed.',
  );
  return true;
}

/// Why installed copies would not update from [output], empty when all would.
Future<List<String>> updateComplaints(
  Directory output,
  String version,
  String repository, {
  List<List<int>>? publicKeys,
}) async {
  final manifest = File('${output.path}/$updateManifestName');
  final signature = File('${output.path}/$updateSignatureName');
  if (!manifest.existsSync() || !signature.existsSync()) {
    return <String>['$updateManifestName or its signature is missing'];
  }
  final release = await verifiedRelease(
    manifest: manifest.readAsStringSync(),
    signature: signature.readAsStringSync(),
    publicKeys: publicKeys ?? updatePublicKeys.map(base64.decode).toList(),
  );
  if (release == null) {
    return <String>['no key the application trusts signed $updateManifestName'];
  }
  return <String>[
    if (release.version != ReleaseVersion.parse(version))
      'the manifest is of ${release.version}, not of $version',
    for (final MapEntry(key: platform, value: path) in _assetPaths(
      version,
    ).entries)
      ?await _assetComplaint(
        platform,
        File('${output.path}/$path'),
        release.assets[platform],
        _downloadUrl(repository, version, _publishedName(path)),
      ),
  ];
}

Future<String?> _assetComplaint(
  String platform,
  File file,
  UpdateAsset? asset,
  Uri url,
) async {
  if (!file.existsSync()) return '$platform: no ${file.path}';
  if (asset == null) return '$platform: no usable entry in the manifest';
  final bytes = file.readAsBytesSync();
  if (asset.url != url || asset.name != url.pathSegments.last) {
    return '$platform: the manifest names ${asset.url}, not $url';
  }
  if (asset.size != bytes.length || asset.sha256 != await sha256Of(bytes)) {
    return '$platform: ${file.path} is not the file the manifest describes';
  }
  return null;
}

String _publishedName(String path) {
  final name = path.split('/').last;
  return stableName(name) ?? name;
}

Uri _downloadUrl(String repository, String version, String name) => Uri.https(
  'github.com',
  '/$repository/releases/download/${tagOf(version)}/$name',
);

Future<void> _sign(
  Directory output,
  String version,
  Map<String, Object?> assets,
  List<Map<String, String>> retracted,
  String seed,
  DateTime now,
) async {
  final signed = DateTime.fromMillisecondsSinceEpoch(
    now.millisecondsSinceEpoch ~/ 1000 * 1000,
    isUtc: true,
  );
  final manifest = const JsonEncoder.withIndent('  ').convert(<String, Object?>{
    'version': version,
    'signed': signed.toIso8601String(),
    'assets': assets,
    'retracted': retracted,
  });

  final algorithm = Ed25519();
  final keyPair = await algorithm.newKeyPairFromSeed(base64.decode(seed));
  final signature = await algorithm.sign(
    utf8.encode(manifest),
    keyPair: keyPair,
  );
  File('${output.path}/$updateManifestName').writeAsStringSync(manifest);
  File('${output.path}/$updateSignatureName')
      .writeAsStringSync('${base64.encode(signature.bytes)}\n');
}

/// Refuses what an installed copy would misread.
List<Map<String, String>> _retracted(List<Object?> entries, String version) {
  final current = ReleaseVersion.parse(version);
  final read = <Map<String, String>>[];
  for (final entry in entries) {
    final withdrawn = entry is Map<String, Object?> ? entry['version'] : null;
    final reason = entry is Map<String, Object?> ? entry['reason'] : null;
    final parsed = withdrawn is String ? ReleaseVersion.parse(withdrawn) : null;
    if (parsed == null ||
        current == null ||
        !current.isNewerThan(parsed) ||
        reason is! String ||
        !_retractionReasons.contains(reason)) {
      throw FormatException(
        'A withdrawal in $retractedReleasesPath reads $entry: it needs a '
        'version older than $version and a reason among '
        '${_retractionReasons.join(', ')}',
      );
    }
    read.add({'version': parsed.toString(), 'reason': reason});
  }
  return read;
}

void _noKey() => stdout.writeln(
  'No $_updateKeyVariable and no $updateKeyPath: the release carries no '
  'update manifest. Create the key with `dart run tool/make_update_key.dart`.',
);

String? _seed() {
  final fromEnvironment =
      Platform.environment[_updateKeyVariable]?.trim() ?? '';
  if (fromEnvironment.isNotEmpty) return fromEnvironment;
  final file = File(updateKeyPath);
  return file.existsSync() ? file.readAsStringSync().trim() : null;
}
