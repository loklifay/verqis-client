import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/check_codegen.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('check_codegen');
  });

  tearDown(() => root.deleteSync(recursive: true));

  File at(String path) =>
      File('${root.path}/$path')..parent.createSync(recursive: true);

  test('the outputs are the generated files under the source roots', () {
    at('lib/a/one.g.dart').writeAsStringSync('one');
    at('test/two.g.dart').writeAsStringSync('two');
    at('lib/a/one.dart').writeAsStringSync('source');
    at('build/three.g.dart').writeAsStringSync('not a root');

    expect(
      snapshotOutputs(root).keys,
      unorderedEquals(<String>['lib/a/one.g.dart', 'test/two.g.dart']),
    );
  });

  test('a rewritten, a new and a vanished output are told apart', () {
    final drift = compareOutputs(
      <String, List<int>>{
        'lib/same.g.dart': [1],
        'lib/stale.g.dart': [1],
        'lib/gone.g.dart': [1],
      },
      <String, List<int>>{
        'lib/same.g.dart': [1],
        'lib/stale.g.dart': [2],
        'lib/new.g.dart': [1],
      },
    );

    expect(drift.stale, ['lib/stale.g.dart']);
    expect(drift.created, ['lib/new.g.dart']);
    expect(drift.removed, ['lib/gone.g.dart']);
    expect(describe(drift), [
      'lib/stale.g.dart: stale, regenerate from lib/stale.dart',
      'lib/new.g.dart: missing, generate from lib/new.dart',
      'lib/gone.g.dart: orphaned, nothing in lib/gone.dart asks for it',
    ]);
  });

  test('the copy carries the listed files and not one deleted since', () {
    at('lib/a/one.g.dart').writeAsStringSync('one');
    at('pubspec.yaml').writeAsStringSync('name: app');
    final into = Directory.systemTemp.createTempSync('check_codegen_copy');
    addTearDown(() => into.deleteSync(recursive: true));

    copyFiles(root, into, [
      'lib/a/one.g.dart',
      'pubspec.yaml',
      'lib/gone.dart',
    ]);

    expect(snapshotOutputs(into).keys, ['lib/a/one.g.dart']);
    expect(File('${into.path}/pubspec.yaml').readAsStringSync(), 'name: app');
    expect(File('${into.path}/lib/gone.dart').existsSync(), isFalse);
  });
}
