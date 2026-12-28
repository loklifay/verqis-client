import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/go_toolchain.dart';

void main() {
  test('Go is asked for its version once and named as it was run', () async {
    final List<String> asked = <String>[];

    final String go = await findGo(
      runProcess: (String executable, List<String> arguments) async {
        asked.add('$executable ${arguments.join(' ')}');
        return ProcessResult(1, 0, 'go version go1.27.5\n', '');
      },
    );

    expect(go, Platform.isWindows ? 'go.exe' : 'go');
    expect(asked, <String>['$go version']);
  });

  for (final (String name, String outcome) in <(String, String)>[
    ('a Go that does not run', "ProcessResult(1, 1, '', '')"),
    ('no Go at all', "throw const ProcessException('go', [], 'not found')"),
  ]) {
    test('$name ends the script', () async {
      final Directory root = Directory.systemTemp.createTempSync(
        'go_toolchain',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final File script = File('${root.path}/find.dart')
        ..writeAsStringSync('''
import 'dart:io';

import '${Uri.file(File('tool/go_toolchain.dart').absolute.path)}';

Future<void> main() async {
  await findGo(
    runProcess: (executable, arguments) async => $outcome,
  );
  print('after');
}
''');

      final ProcessResult result = await Process.run('dart', <String>[
        'run',
        script.path,
      ], runInShell: true);

      expect(result.exitCode, 1);
      expect('${result.stderr}', contains('go is not on PATH'));
      expect('${result.stdout}', isNot(contains('after')));
    });
  }
}
