import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/key_file.dart';
import '../../tool/script_support.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('key_file'));

  tearDown(() => root.deleteSync(recursive: true));

  String path(String name) => '${root.path}/$name';

  test('no argument takes the default path', () {
    expect(
      newKeyFile(const <String>[], path('default.key'), '').path,
      path('default.key'),
    );
  });

  test('--key names the path', () {
    final File file = newKeyFile(
      <String>['--key', path('given.key')],
      path('default.key'),
      '',
    );
    expect(file.path, path('given.key'));
  });

  test('--key without a value falls back to the default path', () {
    final File file = newKeyFile(
      const <String>['--key'],
      path('default.key'),
      '',
    );
    expect(file.path, path('default.key'));
  });

  test('a key that is there is refused and left as it was', () {
    final File existing = File(path('there.key'))
      ..writeAsStringSync('secret\n');
    expect(
      () => newKeyFile(
        <String>['--key', existing.path],
        path('default.key'),
        'Kept.',
      ),
      throwsA(
        isA<ScriptFailure>().having(
          (failure) => failure.message,
          'message',
          '${existing.path} is already there. Kept.',
        ),
      ),
    );
    expect(existing.readAsStringSync(), 'secret\n');
  });

  test('the default path is refused when a key is already there', () {
    File(path('default.key')).writeAsStringSync('secret\n');
    expect(
      () => newKeyFile(const <String>[], path('default.key'), ''),
      throwsA(isA<ScriptFailure>()),
    );
  });
}
