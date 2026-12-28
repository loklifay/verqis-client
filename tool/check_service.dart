// Vets and tests `../verqis-service` with the modfile its build left here.
//
//   dart run tool/build_service.dart --build-only
//   dart tool/check_service.dart

import 'dart:io';

import 'script_support.dart';

const String _modFile = 'build/service/build.mod';
final Directory _service = Directory('../verqis-service');

final RegExp _clientPath = RegExp(r'"(?:\.\./)+verqis-client(?:/([^"]*))?"');

/// A path put together from parts is reported by its beginning, which is no
/// file.
Iterable<String> clientFiles(String source) => <String>[
  for (final match in _clientPath.allMatches(source)) match[1] ?? '',
];

Future<void> main() async {
  if (!File(_modFile).existsSync()) {
    fail('No $_modFile: run `dart run tool/build_service.dart` first.');
  }

  // A test skips itself when its file is absent, which here is a broken contract.
  final shared = <String>{
    for (final directory in const <String>['cmd', 'internal'])
      for (final file in Directory(
        '${_service.path}/$directory',
      ).listSync(recursive: true))
        if (file is File && file.path.endsWith('_test.go'))
          ...clientFiles(file.readAsStringSync()),
  };
  if (shared.isEmpty) {
    fail('No test of the service reads a file of the client.');
  }
  final missing = <String>[
    for (final path in shared)
      if (!File(path).existsSync())
        path.isEmpty ? 'a path written in parts' : path,
  ];
  if (missing.isNotEmpty) {
    fail(
      'The tests of the service read files the client does not have:\n'
      '  ${missing.join('\n  ')}',
    );
  }
  stdout.writeln('${shared.length} files shared with the client are here.');

  final format = await Process.run('gofmt', const <String>[
    '-l',
    'cmd',
    'internal',
  ], workingDirectory: _service.path);
  if (format.exitCode != 0 || '${format.stdout}'.trim().isNotEmpty) {
    fail('Not formatted:\n${format.stdout}${format.stderr}');
  }

  final modFile = '-modfile=${absolute(_modFile)}';
  await run('go', <String>['vet', modFile, './...'], directory: _service);
  await run('go', <String>[...goTest, modFile, './...'], directory: _service);
}
