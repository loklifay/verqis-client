import 'package:verqis_client/data/traffic/program_replacement.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_program_files.dart';

void main() {
  group('findProgramReplacement', () {
    test('a newer sibling of the version directory holding the file', () async {
      final files = FakeProgramFiles([
        r'C:\Users\a\AppData\Local\Discord\app-1.0.9002\Discord.exe',
        r'C:\Users\a\AppData\Local\Discord\packages\Discord.exe',
      ]);

      expect(
        await findProgramReplacement(
          r'C:\Users\a\AppData\Local\Discord\app-1.0.9001\Discord.exe',
          files,
        ),
        r'C:\Users\a\AppData\Local\Discord\app-1.0.9002\Discord.exe',
      );
    });

    test('the newest of several, compared by number and not by text', () async {
      final files = FakeProgramFiles([
        r'C:\Tools\App\1.9.0\app.exe',
        r'C:\Tools\App\1.10.0\app.exe',
        r'C:\Tools\App\1.2.0\app.exe',
      ]);

      expect(
        await findProgramReplacement(r'C:\Tools\App\1.1.0\app.exe', files),
        r'C:\Tools\App\1.10.0\app.exe',
      );
    });

    test('the version may sit above a directory of its own', () async {
      final files = FakeProgramFiles([
        r'C:\Program Files\JetBrains\IntelliJ IDEA 2026.2\bin\idea64.exe',
        r'C:\Program Files\JetBrains\PyCharm 2026.3\bin\idea64.exe',
      ]);

      expect(
        await findProgramReplacement(
          r'C:\Program Files\JetBrains\IntelliJ IDEA 2026.1\bin\idea64.exe',
          files,
        ),
        r'C:\Program Files\JetBrains\IntelliJ IDEA 2026.2\bin\idea64.exe',
      );
    });

    // A rollback leaves the old version behind, which is no update.
    test('an older sibling is not offered', () async {
      final files = FakeProgramFiles([r'C:\Tools\App\1.0\app.exe']);

      expect(
        await findProgramReplacement(r'C:\Tools\App\2.0\app.exe', files),
        isNull,
      );
    });

    test('a sibling without the file is not offered', () async {
      final files = FakeProgramFiles([r'C:\Tools\App\2.0\other.exe']);

      expect(
        await findProgramReplacement(r'C:\Tools\App\1.0\app.exe', files),
        isNull,
      );
    });

    test('a bare number is no version', () async {
      final files = FakeProgramFiles([
        r'C:\Program Files\Microsoft Office\root\Office17\WINWORD.EXE',
      ]);

      expect(
        await findProgramReplacement(
          r'C:\Program Files\Microsoft Office\root\Office16\WINWORD.EXE',
          files,
        ),
        isNull,
      );
    });

    test('the one installed program of the same file name', () async {
      final files = FakeProgramFiles([r'C:\Program Files\Bank\bank.exe']);

      expect(
        await findProgramReplacement(
          r'C:\Users\a\AppData\Local\Programs\Bank\bank.exe',
          files,
          installed: const [
            r'C:\Program Files\Bank\BANK.EXE',
            r'C:\Program Files\Other\other.exe',
          ],
        ),
        r'C:\Program Files\Bank\BANK.EXE',
      );
    });

    test('two installed namesakes are no answer', () async {
      final files = FakeProgramFiles([
        r'C:\One\launcher.exe',
        r'C:\Two\launcher.exe',
      ]);

      expect(
        await findProgramReplacement(
          r'D:\Gone\launcher.exe',
          files,
          installed: const [r'C:\One\launcher.exe', r'C:\Two\launcher.exe'],
        ),
        isNull,
      );
    });

    test(
      'the path itself, listed as installed, is not its own replacement',
      () async {
        final files = FakeProgramFiles(const []);

        expect(
          await findProgramReplacement(
            r'E:\Portable\tool.exe',
            files,
            installed: const [r'e:\portable\TOOL.exe'],
          ),
          isNull,
        );
      },
    );

    test('a Linux namesake is one only in the same case', () async {
      final files = FakeProgramFiles(const ['/opt/Tool/tool', '/opt/b/Tool']);

      expect(
        await findProgramReplacement(
          '/opt/gone/tool',
          files,
          installed: const ['/opt/b/Tool', '/opt/Tool/tool'],
        ),
        '/opt/Tool/tool',
      );
    });
  });
}
