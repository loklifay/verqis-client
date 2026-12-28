import 'dart:io';

import 'package:pigeon/pigeon.dart';

import 'script_support.dart';

/// / Writes the platform channels out of the schemas in `tool/pigeons/`.
Future<void> main(List<String> arguments) async {
  final check = arguments.contains('--check');
  await withScratch('pigeons', (scratch) async {
    final expected = await _generate(scratch.path);
    var drifted = false;
    for (final MapEntry(key: path, value: text) in expected.entries) {
      final file = File(path);
      final current = file.existsSync()
          ? file.readAsStringSync().replaceAll('\r\n', '\n')
          : null;
      if (current == text) continue;
      if (check) {
        stderr.writeln('$path is not what its schema says.');
        drifted = true;
        continue;
      }
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(text);
    }
    for (final path in _generatedFiles().difference(expected.keys.toSet())) {
      if (check) {
        stderr.writeln('$path belongs to no schema.');
        drifted = true;
        continue;
      }
      File(path).deleteSync();
    }
    if (drifted) {
      throw const ScriptFailure('Run `dart run tool/gen_pigeons.dart`.');
    }
    stdout.writeln(
      check
          ? 'Platform channels are up to date'
          : 'Wrote the platform channels of ${_schemas.length} schemas',
    );
  });
}

const String _dartDirectory = 'lib/data/platform/pigeon';
const String _kotlinDirectory =
    'android/app/src/main/kotlin/io/verqis/client/flutter/pigeon';
const String _kotlinPackage = 'io.verqis.client.flutter.pigeon';

/// Only the first Kotlin output carries the error class the others throw.
const List<String> _schemas = <String>[
  'dpi_probe',
  'install',
  'system',
  'tunnel',
  'update',
];

Future<Map<String, String>> _generate(String scratch) async {
  final outputs = <String, String>{};
  for (final (index, schema) in _schemas.indexed) {
    final kotlinName = '${_pascal(schema)}.g.kt';
    final options = PigeonOptions(
      input: 'tool/pigeons/$schema.dart',
      dartOut: '$scratch/$schema.g.dart',
      kotlinOut: '$scratch/$kotlinName',
      kotlinOptions: KotlinOptions(
        package: _kotlinPackage,
        includeErrorClass: index == 0,
      ),
      dartPackageName: 'verqis_client',
    );
    final status = await Pigeon.runWithOptions(
      options,
      mergeDefinitionFileOptions: false,
    );
    if (status != 0) {
      throw ScriptFailure(
        'tool/pigeons/$schema.dart did not generate.',
        status,
      );
    }
    outputs['$_dartDirectory/$schema.g.dart'] = '$scratch/$schema.g.dart';
    outputs['$_kotlinDirectory/$kotlinName'] = '$scratch/$kotlinName';
  }

  final format = await Process.run('dart', <String>[
    'format',
    '--output=write',
    scratch,
  ], runInShell: true);
  if (format.exitCode != 0) {
    throw ScriptFailure('${format.stderr}', format.exitCode);
  }

  return <String, String>{
    for (final MapEntry(key: path, value: generated) in outputs.entries)
      path: File(generated).readAsStringSync().replaceAll('\r\n', '\n'),
  };
}

Set<String> _generatedFiles() => <String>{
  for (final (directory, suffix) in const [
    (_dartDirectory, '.g.dart'),
    (_kotlinDirectory, '.g.kt'),
  ])
    if (Directory(directory).existsSync())
      for (final file in Directory(directory).listSync().whereType<File>())
        if (file.path.endsWith(suffix))
          '$directory/${file.uri.pathSegments.last}',
};

String _pascal(String snake) => snake
    .split('_')
    .map((word) => word[0].toUpperCase() + word.substring(1))
    .join();
