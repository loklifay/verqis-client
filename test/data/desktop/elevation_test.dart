import 'dart:io';

import 'package:verqis_client/data/desktop/elevation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Every other test hands the caller a fake elevator, so only this reads the real path.
  test('the elevated helper is looked for next to the application', () {
    expect(
      WindowsElevator.executable.parent.path,
      File(Platform.resolvedExecutable).parent.path,
    );
    expect(
      WindowsElevator.executable.path,
      endsWith('${Platform.pathSeparator}${WindowsElevator.executableName}'),
    );
  });

  test('a folder any account writes to is exposed, elevated or not', () async {
    final folder = Directory.systemTemp.createTempSync('verqis_exposed');
    addTearDown(() => folder.deleteSync(recursive: true));

    expect(await windowsExposed(folder), isTrue);
  }, skip: !Platform.isWindows);

  group('under Program Files', () {
    const programs = r'C:\Program Files';

    test('a folder inside it is, whatever the case', () {
      expect(underProgramFiles(r'c:\program files\Verqis', programs), isTrue);
    });

    test('a folder that only starts with its name is not', () {
      expect(
        underProgramFiles(r'C:\Program Files Evil\Verqis', programs),
        isFalse,
      );
    });

    test('nothing is when the system names no such folder', () {
      expect(underProgramFiles(r'C:\Program Files\Verqis', null), isFalse);
    });
  });

  group('the command line', () {
    test('plain words go as they are', () {
      expect(
        windowsCommandLine(const ['split-tunnel', 'install']),
        'split-tunnel install',
      );
    });

    test('a space, a quote or nothing at all is quoted', () {
      expect(
        windowsCommandLine(const [r'C:\Program Files\x', '']),
        r'"C:\Program Files\x" ""',
      );
      expect(windowsCommandLine(const ['say "hi"']), r'"say \"hi\""');
    });

    test('backslashes double only where a quote follows them', () {
      expect(windowsCommandLine(const [r'a b\']), r'"a b\\"');
      expect(windowsCommandLine(const [r'a\"b']), r'"a\\\"b"');
      expect(windowsCommandLine(const [r'a\b c']), r'"a\b c"');
    });
  });
}
