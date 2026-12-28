import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/script_support.dart';

/// The lines `tools/lib/progress.ts` reads, its tests carry the same ones.
const String _phases = '''
::phase plan stamp stamp the version
::phase plan gate gate
::phase start stamp
::phase end stamp ok
::phase start gate
::phase end gate fail
''';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('script_support'));

  tearDown(() => root.deleteSync(recursive: true));

  Future<ProcessResult> runMarking(Map<String, String> environment) {
    final File script = File('${root.path}/mark.dart')
      ..writeAsStringSync('''
import '${Uri.file(File('tool/script_support.dart').absolute.path)}';

Future<void> main() async {
  await planPhases(<String, String>{'stamp': 'stamp the version', 'gate': 'gate'});
  await phase('stamp', () async {});
  await phaseStarted('gate');
  await phaseEnded('gate', PhaseOutcome.fail);
}
''');
    // Under `flutter test` the resolved executable is the tester, not dart.
    return Process.run(
      'dart',
      <String>['run', script.path],
      environment: <String, String>{...Platform.environment, ...environment}
        ..removeWhere(
          (key, _) => key == phasesVariable && !environment.containsKey(key),
        ),
      includeParentEnvironment: false,
      runInShell: true,
    );
  }

  test('phases are marked for a reader that asks for them', () async {
    final ProcessResult result = await runMarking(<String, String>{
      phasesVariable: '1',
    });
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect('${result.stdout}'.replaceAll('\r\n', '\n'), _phases);
  });

  test('nothing is marked for anyone else', () async {
    final ProcessResult result = await runMarking(const <String, String>{});
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(result.stdout, isEmpty);
  });

  group('a scratch directory', () {
    /// Runs [body] inside `withScratch` in a script of its own, as a failure
    /// ends the process. The directories it left are in the second field.
    Future<(ProcessResult, List<String>)> scratchRun(String body) async {
      final File script = File('${root.path}/scratch.dart')
        ..writeAsStringSync('''
import 'dart:io';

import '${Uri.file(File('tool/script_support.dart').absolute.path)}';

Future<void> main() async {
  await withScratch('scratch_', (scratch) async {
    File('\${scratch.path}/file').writeAsStringSync('text');
    $body
  });
  print('after');
}
''');
      final Directory temporary = Directory('${root.path}/temporary')
        ..createSync();
      final ProcessResult result = await Process.run(
        'dart',
        <String>['run', script.path],
        environment: <String, String>{
          for (final String name in <String>['TMP', 'TEMP', 'TMPDIR'])
            name: temporary.path,
        },
        runInShell: true,
      );
      return (
        result,
        <String>[
          for (final FileSystemEntity left in temporary.listSync())
            if (left.path.contains('scratch_')) left.path,
        ],
      );
    }

    test('is gone after the work in it', () async {
      final (result, left) = await scratchRun("print('work');");
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect('${result.stdout}'.trim().split(RegExp(r'\s+')), <String>[
        'work',
        'after',
      ]);
      expect(left, isEmpty);
    });

    test('is gone after a failure, which keeps its code and words', () async {
      final (result, left) = await scratchRun(
        "throw const ScriptFailure('broken', 7);",
      );
      expect(result.exitCode, 7);
      expect('${result.stderr}'.trim(), 'broken');
      expect('${result.stdout}', isNot(contains('after')));
      expect(left, isEmpty);
    });

    test('is gone after a child that failed', () async {
      final (result, left) = await scratchRun(
        "await runOrThrow('dart', <String>['no_such.dart'], runInShell: true);",
      );
      expect(result.exitCode, 1);
      expect('${result.stderr}', contains('dart no_such.dart exited with'));
      expect(left, isEmpty);
    });
  });
}
