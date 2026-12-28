import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/compile_console.dart';

void main() {
  late Directory scratch;
  setUp(() => scratch = Directory.systemTemp.createTempSync('verqis_console'));
  tearDown(() => scratch.deleteSync(recursive: true));

  test('packages with a hook are left out and the rest keep their place', () {
    for (final String hook in <String>[
      'hooked/hook/build.dart',
      'linked/hook/link.dart',
    ]) {
      File('${scratch.path}/$hook').createSync(recursive: true);
    }
    Directory('${scratch.path}/plain').createSync();
    final File config = File('${scratch.path}/.dart_tool/package_config.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode(<String, Object?>{
          'configVersion': 2,
          'packages': <Object?>[
            for (final String name in <String>['hooked', 'linked', 'plain'])
              <String, Object?>{
                'name': name,
                'rootUri': '../$name',
                'packageUri': 'lib/',
                'languageVersion': '3.14',
              },
          ],
        }),
      );

    expect(jsonDecode(packagesWithoutHooks(config)), <String, Object?>{
      'configVersion': 2,
      'packages': <Object?>[
        <String, Object?>{
          'name': 'plain',
          'rootUri': '${scratch.absolute.uri.resolve('plain')}',
          'packageUri': 'lib/',
          'languageVersion': '3.14',
        },
      ],
    });
  });
}
