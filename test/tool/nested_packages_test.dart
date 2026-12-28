import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/nested_packages.dart';

void main() {
  test('a lock gives the version of each package', () {
    expect(
      lockedVersions('''
packages:
  asn1lib:
    dependency: "direct main"
    description:
      name: asn1lib
      sha256: ee77
    source: hosted
    version: "1.6.9"
  pointycastle:
    dependency: "direct main"
    description:
      path: "packages/pointycastle"
      relative: true
    source: path
    version: "4.0.0"
sdks:
  dart: ">=3.14.0 <4.0.0"
'''),
      <String, String>{'asn1lib': '1.6.9', 'pointycastle': '4.0.0'},
    );
  });

  test('a package runs on its dependencies and not on its test tools', () {
    Map<String, Object> package(
      String name,
      String version, {
      List<String> dependencies = const <String>[],
      List<String> devDependencies = const <String>[],
    }) => <String, Object>{
      'name': name,
      'version': version,
      'dependencies': dependencies,
      'devDependencies': devDependencies,
    };

    expect(
      runtimeVersions(
        jsonEncode(<String, Object>{
          'roots': <String>['dartssh2'],
          'packages': <Object>[
            package(
              'dartssh2',
              '4.1.0',
              dependencies: <String>['pinenacl'],
              devDependencies: <String>['test'],
            ),
            package('pinenacl', '0.6.0', dependencies: <String>['typed_data']),
            package('typed_data', '1.4.0'),
            package('test', '1.31.1', dependencies: <String>['typed_data']),
          ],
        }),
      ),
      <String, String>{'pinenacl': '0.6.0', 'typed_data': '1.4.0'},
    );
  });

  test('a version other than the one the app links is named', () {
    expect(
      divergence(
        <String, String>{'asn1lib': '1.6.9', 'convert': '3.1.2'},
        <String, String>{
          'convert': '3.1.2',
          'asn1lib': '1.6.5',
          'pinenacl': '0.6.0',
        },
      ),
      <String>[
        'asn1lib: 1.6.5 here, 1.6.9 in the app',
        'pinenacl: 0.6.0 here, nothing in the app',
      ],
    );
  });
}
