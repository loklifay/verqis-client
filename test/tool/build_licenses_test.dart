import 'dart:io';

import 'package:verqis_client/data/licenses/notices_format.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/build_licenses.dart';

/// The asset rendered from the files the generator reads, with a component
/// left out or its text replaced.
String assetOf({Set<String> without = const <String>{}, String? instead}) {
  final byText = <String, Set<String>>{};
  for (final MapEntry<String, String> entry in fileComponents.entries) {
    if (without.contains(entry.key)) continue;
    final text = instead ?? File(entry.value).readAsStringSync().trim();
    byText
        .putIfAbsent(text.replaceAll('\r\n', '\n'), () => <String>{})
        .add(entry.key);
  }
  return renderNotices(byText);
}

void main() {
  test('the committed asset agrees with the files in the repository', () {
    final carried = File(assetPath).readAsStringSync();

    expect(fileComponentsComplaint(carried), isNull);
  });

  test('a component missing from the asset is named in the complaint', () {
    final complaint = fileComponentsComplaint(
      assetOf(without: <String>{'Wintun (wintun.net)'}),
    );

    expect(complaint, contains('Wintun (wintun.net)'));
  });

  test('a licence whose text changed is reported against its file', () {
    final complaint = fileComponentsComplaint(
      assetOf(instead: 'not the licence it used to be'),
    );

    expect(complaint, contains('carries a different licence'));
  });

  test('a module is listed once however many of its packages are linked', () {
    expect(
      listedModules(
        'example.com/a\tv1.0.0\t/cache/a\n'
        'example.com/a\tv1.0.0\t/cache/a\n'
        '\n'
        'example.com/a\t\t/patched/a\r\n',
      ),
      <GoModule>{
        (path: 'example.com/a', version: 'v1.0.0', directory: '/cache/a'),
        (path: 'example.com/a', version: '', directory: '/patched/a'),
      },
    );
  });

  test('a module missing from the cache is listed with no directory', () {
    expect(listedModules('example.com/a\tv1.0.0\t\n'), <GoModule>{
      (path: 'example.com/a', version: 'v1.0.0', directory: ''),
    });
  });

  group('a modfile of a build', () {
    late Directory module;

    setUp(() {
      module = Directory.systemTemp.createTempSync('modfile');
      Directory('${module.path}/engine').createSync();
    });

    tearDown(() => module.deleteSync(recursive: true));

    List<Replacement> missingIn(String modFile) =>
        missingReplacements(modFile, within: module.path);

    test('keeps a replacement whose directory is there', () {
      expect(missingIn('replace example.com/engine => ./engine'), isEmpty);
    });

    test('names the module whose directory was cleaned away', () {
      expect(missingIn('replace example.com/engine => ./gone'), <Replacement>[
        (module: 'example.com/engine', directory: './gone'),
      ]);
    });

    test('reads a replacement out of a block', () {
      expect(
        missingIn(
          'replace (\n'
          '  example.com/a => ./engine\n'
          '  example.com/b => ../gone\n'
          ')\n',
        ),
        <Replacement>[(module: 'example.com/b', directory: '../gone')],
      );
    });

    test('leaves a module replaced by a module alone', () {
      expect(
        missingIn('replace example.com/a => example.com/b v1.2.3'),
        isEmpty,
      );
    });

    /// Joining an absolute path onto a directory makes the file system throw.
    test('asks about an absolute path where it points', () {
      expect(
        missingIn(r'replace example.com/engine => Z:\nowhere\gone'),
        <Replacement>[
          (module: 'example.com/engine', directory: r'Z:\nowhere\gone'),
        ],
      );
    });

    GoContext serviceIn(String modFile) => GoContext(
      module.path,
      const <String>['./...'],
      'windows',
      modFile: '${module.path}/$modFile',
    );

    /// The committed go.mod still has what the patch removed.
    test('never written is a build that is not here', () {
      expect(missingBuild(serviceIn('build.mod')), contains('not been built'));
    });

    test('that is here with what it replaces is read', () {
      File('${module.path}/build.mod')
          .writeAsStringSync('replace example.com/engine => ./engine\n');

      expect(missingBuild(serviceIn('build.mod')), isNull);
    });
  });
}
