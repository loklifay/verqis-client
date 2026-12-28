// Creates the key pair diagnostic snapshots are sealed to.
//
//   dart run tool/make_diagnostics_key.dart [--key <path>]

import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:verqis_client/data/diagnostics/sealed_snapshot.dart';

import 'key_file.dart';
import 'script_support.dart';

const String defaultKey = '../verqis-diagnostics.key';

Future<void> main(List<String> arguments) async {
  final File file;
  try {
    file = newKeyFile(
      arguments,
      defaultKey,
      'Every snapshot sealed to it opens only with it, so this is never '
      'overwritten: move it aside by hand if it is truly not the diagnostics '
      'key.',
    );
  } on ScriptFailure catch (failure) {
    fail(failure.message, failure.code);
  }

  final keyPair = await X25519().newKeyPair();
  final publicKey = (await keyPair.extractPublicKey()).bytes;
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    '${base64.encode(await keyPair.extractPrivateKeyBytes())}\n',
  );

  stdout
    ..writeln(
      '${file.absolute.uri.normalizePath().toFilePath()} — the private key.',
    )
    ..writeln('Key id ${await diagnosticsKeyId(publicKey)}. The constant:')
    ..writeln('')
    ..writeln(
      "const String diagnosticsPublicKey = '${base64.encode(publicKey)}';",
    )
    ..writeln('')
    ..writeln('Keep a copy of the private key where the release keystore is')
    ..writeln('kept: without it no snapshot sealed to this key opens again.');
}
