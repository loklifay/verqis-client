// Creates the key the app and the service check a release against.
//
//   dart run tool/make_update_key.dart [--key <path>]

import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

import 'key_file.dart';
import 'script_support.dart';

const String defaultKey = '../verqis-update.key';

Future<void> main(List<String> arguments) async {
  final File file;
  try {
    file = newKeyFile(
      arguments,
      defaultKey,
      'Every installation trusts it, so this is never overwritten: move it '
      'aside by hand if it is truly not the key.',
    );
  } on ScriptFailure catch (failure) {
    fail(failure.message, failure.code);
  }

  final keyPair = await Ed25519().newKeyPair();
  final publicKey = base64.encode((await keyPair.extractPublicKey()).bytes);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(
    '${base64.encode(await keyPair.extractPrivateKeyBytes())}\n',
  );

  stdout
    ..writeln(
      '${file.absolute.uri.normalizePath().toFilePath()} — the private key.',
    )
    ..writeln('The line for updatePublicKeys and for PublicKeys:')
    ..writeln('')
    ..writeln("  '$publicKey',")
    ..writeln('\t"$publicKey",')
    ..writeln('')
    ..writeln('Keep a copy of the private key where the release keystore is')
    ..writeln('kept: without it no installation takes another release.');
}
