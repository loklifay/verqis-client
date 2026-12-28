import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/data/diagnostics/sealed_snapshot.dart';

import 'script_support.dart';

import 'make_diagnostics_key.dart' show defaultKey;

Future<void> main(List<String> arguments) async {
  final rest = [...arguments];
  final index = rest.indexOf('--key');
  var keyPath = defaultKey;
  if (index >= 0) {
    if (index + 1 >= rest.length) fail('--key needs a path.', _usage);
    keyPath = rest[index + 1];
    rest.removeRange(index, index + 2);
  }
  if (rest.length != 1) {
    fail(
      'usage: dart run tool/open_diagnostics.dart [--key <path>] <file | ->',
      _usage,
    );
  }

  final keyFile = File(keyPath);
  if (!keyFile.existsSync()) fail('No private key at $keyPath.', _notFound);
  final List<int> privateKey;
  try {
    privateKey = base64.decode(keyFile.readAsStringSync().trim());
  } on FormatException {
    fail('$keyPath is not a base64 key.');
  }

  final source = rest.single;
  if (source != '-' && !File(source).existsSync()) {
    fail('No file at $source.', _notFound);
  }
  final pasted = source == '-'
      ? await stdin.transform(utf8.decoder).join()
      : File(source).readAsStringSync();

  switch (await openDiagnostics(pasted, privateKey: privateKey)) {
    case DiagnosticsOpened(:final text):
      stdout.write(text);
    case DiagnosticsNotAnEnvelope(:final reason):
      fail('Not a snapshot envelope: $reason.', _notFound);
    case DiagnosticsOtherRecipient(:final sealedTo, :final key):
      fail('Sealed to key $sealedTo; $keyPath is key $key.');
    case DiagnosticsTampered():
      fail(
        'The envelope is addressed to this key but does not open: it was '
        'changed after sealing, or cut short.',
      );
  }
}

const int _usage = 2;
const int _notFound = 3;
