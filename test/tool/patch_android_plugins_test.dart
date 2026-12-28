import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/patch_android_plugins.dart';

void main() {
  group('a source patch', () {
    test('preserves CRLF while matching multiline upstream text', () {
      expect(
        replaceAndroidPluginText(
          'a\r\nb\r\nc\r\n',
          'a\nb',
          'x\ny',
          path: 'file.kt',
        ),
        'x\r\ny\r\nc\r\n',
      );
    });

    for (final source in ['nothing to replace', 'old and old']) {
      test('rejects a missing or ambiguous match in "$source"', () {
        expect(
          () => replaceAndroidPluginText(source, 'old', 'new', path: 'file.kt'),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains('file.kt'),
            ),
          ),
        );
      });
    }
  });

  group('a build-local plugin copy', () {
    late Directory temporary;
    late Directory source;
    late Directory output;
    const manifest =
        '<manifest package="test.plugin">\n<queries />\n</manifest>\n';
    const configuration = {
      'namespace': 'test.plugin',
      'files': {
        'kotlin/Plugin.kt': [
          {'before': 'old', 'after': 'new'},
        ],
      },
    };

    setUp(() {
      temporary = Directory.systemTemp.createTempSync('plugin-patch-test-');
      source = Directory('${temporary.path}/upstream')..createSync();
      output = Directory('${temporary.path}/patched');
      File('${source.path}/AndroidManifest.xml').writeAsStringSync(manifest);
      Directory('${source.path}/kotlin').createSync();
      File('${source.path}/kotlin/Plugin.kt').writeAsStringSync('old');
      File('${source.path}/kotlin/Unchanged.kt').writeAsStringSync('unchanged');
    });

    tearDown(() => temporary.deleteSync(recursive: true));

    test(
      'keeps upstream intact, retains manifest content and unpatched Kotlin',
      () {
        prepareAndroidPlugin(configuration, source: source, output: output);

        expect(
          File('${source.path}/AndroidManifest.xml').readAsStringSync(),
          manifest,
        );
        expect(
          File('${source.path}/kotlin/Plugin.kt').readAsStringSync(),
          'old',
        );
        expect(
          File('${output.path}/AndroidManifest.xml').readAsStringSync(),
          '<manifest >\n<queries />\n</manifest>\n',
        );
        expect(
          File('${output.path}/kotlin/Plugin.kt').readAsStringSync(),
          'new',
        );
        expect(
          File('${output.path}/kotlin/Unchanged.kt').readAsStringSync(),
          'unchanged',
        );
      },
    );

    test(
      'fails before changing the last good output when upstream diverges',
      () {
        prepareAndroidPlugin(configuration, source: source, output: output);
        File('${source.path}/kotlin/Plugin.kt')
            .writeAsStringSync('upstream changed');

        expect(
          () => prepareAndroidPlugin(
            configuration,
            source: source,
            output: output,
          ),
          throwsFormatException,
        );
        expect(
          File('${output.path}/kotlin/Plugin.kt').readAsStringSync(),
          'new',
        );
      },
    );

    test('removes stale copied sources when upstream removes a file', () {
      prepareAndroidPlugin(configuration, source: source, output: output);
      File('${source.path}/kotlin/Unchanged.kt').deleteSync();
      prepareAndroidPlugin(configuration, source: source, output: output);

      expect(File('${output.path}/kotlin/Unchanged.kt').existsSync(), isFalse);
    });

    test('a manifest-only patch does not require or copy Kotlin', () {
      prepareAndroidPlugin(
        {'namespace': 'test.plugin', 'files': <String, Object?>{}},
        source: source,
        output: output,
      );

      expect(File('${output.path}/AndroidManifest.xml').existsSync(), isTrue);
      expect(Directory('${output.path}/kotlin').existsSync(), isFalse);
    });

    test('rejects overlapping source and output directories', () {
      for (final destination in [
        source,
        Directory('${source.path}/copy'),
        temporary,
      ]) {
        expect(
          () => prepareAndroidPlugin(
            configuration,
            source: source,
            output: destination,
          ),
          throwsFormatException,
        );
      }
      expect(
        File('${source.path}/AndroidManifest.xml').readAsStringSync(),
        manifest,
      );
    });

    test('an 8.3 spelling of a directory still overlaps its long one', () {
      final short = _shortPath(temporary);
      if (short == null ||
          short.toLowerCase() == temporary.path.toLowerCase()) {
        markTestSkipped('no 8.3 name for ${temporary.path}');
        return;
      }
      expect(
        () => prepareAndroidPlugin(
          configuration,
          source: source,
          output: Directory('$short/upstream/copy'),
        ),
        throwsFormatException,
      );
    }, skip: Platform.isWindows ? null : '8.3 names are Windows only');
  });
}

/// The 8.3 spelling Windows keeps for [directory], as a CI runner's temporary
/// directory is handed out, null where the volume keeps none.
String? _shortPath(Directory directory) {
  final result = Process.runSync('powershell', [
    '-NoProfile',
    '-Command',
    "(New-Object -ComObject Scripting.FileSystemObject)"
        ".GetFolder('${directory.path}').ShortPath",
  ]);
  final path = '${result.stdout}'.trim();
  return result.exitCode == 0 && path.isNotEmpty ? path : null;
}
