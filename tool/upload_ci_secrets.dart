// Puts this machine's release secrets into the `release` environment of the
// GitHub repository whose release workflow signs with them.
//
//   dart run tool/upload_ci_secrets.dart [--repo owner/name] [--pfx <file>] [--dry-run]
//
//   ANDROID_KEYSTORE_BASE64   the keystore `android/key.properties` names
//   VERQIS_KEY_ALIAS          its alias
//   VERQIS_STORE_PASSWORD     from the environment or ../.env
//   VERQIS_KEY_PASSWORD       the same, when it differs from the store's
//   VERQIS_UPDATE_KEY         ../verqis-update.key
//   VERQIS_GATEWAY_DEFINES    ../verqis-gateway.json
//   WINDOWS_SIGNING_PFX_BASE64, WINDOWS_SIGNING_PFX_PASSWORD
//                             with --pfx, the password from
//                             VERQIS_SIGNING_PFX_PASSWORD

import 'dart:convert';
import 'dart:io';

import 'build_release.dart' show gatewayDefines, gatewayDefinesVariable;
import 'secrets.dart';
import 'sign_update_manifest.dart' show updateKeyPath;

const String _defaultRepository = 'loklifay/verqis-client';
const String _environment = 'release';

Future<void> main(List<String> arguments) async {
  String? named(String flag) {
    final index = arguments.indexOf(flag);
    return index >= 0 && index + 1 < arguments.length
        ? arguments[index + 1]
        : null;
  }

  final repository = named('--repo') ?? _defaultRepository;
  final dryRun = arguments.contains('--dry-run');
  final properties = _keyProperties();

  final values = <String, String?>{
    'ANDROID_KEYSTORE_BASE64': _base64Of(properties['storeFile']),
    'VERQIS_KEY_ALIAS': properties['keyAlias'],
    'VERQIS_STORE_PASSWORD': secret('VERQIS_STORE_PASSWORD'),
    'VERQIS_KEY_PASSWORD': secret('VERQIS_KEY_PASSWORD'),
    'VERQIS_UPDATE_KEY': _textOf(updateKeyPath),
    gatewayDefinesVariable: switch (gatewayDefines()) {
      final path? => _textOf(path),
      null => null,
    },
    if (named('--pfx') case final String pfx) ...{
      'WINDOWS_SIGNING_PFX_BASE64': _base64Of(pfx),
      'WINDOWS_SIGNING_PFX_PASSWORD': secret('VERQIS_SIGNING_PFX_PASSWORD'),
    },
  };

  var failed = false;
  for (final MapEntry(key: name, value: value) in values.entries) {
    if (value == null || value.isEmpty) {
      stdout.writeln('- $name: not found here, skipped');
      continue;
    }
    if (dryRun) {
      stdout.writeln('~ $name: would be set (${value.length} characters)');
      continue;
    }
    final process = await Process.start('gh', <String>[
      'secret',
      'set',
      name,
      '--repo',
      repository,
      '--env',
      _environment,
    ]);
    process.stdin.write(value);
    await process.stdin.close();
    final output = await process.stderr.transform(utf8.decoder).join();
    if (await process.exitCode == 0) {
      stdout.writeln('+ $name');
    } else {
      failed = true;
      stderr.writeln('! $name: ${output.trim()}');
    }
  }
  if (failed) exit(1);
}

Map<String, String> _keyProperties() {
  final file = File('android/key.properties');
  if (!file.existsSync()) return const {};
  return <String, String>{
    for (final line in file.readAsLinesSync())
      if (line.indexOf('=') case final separator
          when separator > 0 && !line.trimLeft().startsWith('#'))
        line.substring(0, separator).trim(): line
            .substring(separator + 1)
            .trim(),
  };
}

/// `storeFile` is relative to `android/`, as Gradle reads it.
String? _base64Of(String? path) {
  if (path == null) return null;
  var file = File(path);
  if (!file.isAbsolute) file = File('android/$path');
  return file.existsSync() ? base64.encode(file.readAsBytesSync()) : null;
}

String? _textOf(String path) {
  final file = File(path);
  return file.existsSync() ? file.readAsStringSync().trim() : null;
}
