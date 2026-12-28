import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/program_path.dart';

void main() {
  group('the key of a program', () {
    test('folds the case of a Windows path', () {
      expect(programKey(r'C:\Apps\Chat.EXE'), r'c:\apps\chat.exe');
      expect(programKey('C:/Apps/Chat.EXE'), 'c:/apps/chat.exe');
      expect(
        programKey(r'\\Server\Share\Tool.exe'),
        r'\\server\share\tool.exe',
      );
    });

    test('keeps a POSIX path and a package as written', () {
      expect(programKey('/opt/Tool/run'), '/opt/Tool/run');
      expect(programKey('//opt/Tool/run'), '//opt/Tool/run');
      expect(programKey('org.Example.App'), 'org.Example.App');
    });
  });

  group('a folder in a list of programs', () {
    test('is told by its trailing separator', () {
      expect(isProgramFolder(r'C:\Games\'), isTrue);
      expect(isProgramFolder('/opt/games/'), isTrue);
      expect(isProgramFolder(r'C:\Games\game.exe'), isFalse);
      expect(isProgramFolder('/opt/games/run'), isFalse);
    });

    test('is marked with the separator its path uses', () {
      expect(programFolderEntry(r'C:\Games'), r'C:\Games\');
      expect(programFolderEntry(r'\\nas\games'), r'\\nas\games\');
      expect(programFolderEntry('/opt/games'), '/opt/games/');
      expect(programFolderEntry(r'C:\Games\'), r'C:\Games\');
    });

    test('is named by its last folder', () {
      expect(programFolderName(r'C:\Apps\Discord\'), 'Discord');
      expect(programFolderName('/opt/games/'), 'games');
      expect(programFolderName(r'C:\'), 'C:');
    });
  });
}
