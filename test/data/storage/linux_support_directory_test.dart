import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/file_paths.dart';
import 'package:verqis_client/data/storage/linux_support_directory.dart';

/// GApplication names the data directory by the id the runner declares, the
/// console binary takes it from the constant.
void main() {
  late Directory home;

  setUp(() => home = Directory.systemTemp.createTempSync('verqis-xdg'));

  tearDown(() => home.deleteSync(recursive: true));

  test('the id is the one the runner declares', () {
    expect(
      File('linux/CMakeLists.txt').readAsStringSync(),
      contains('set(APPLICATION_ID "$linuxApplicationId")'),
    );
  });

  test('the directory is under XDG_DATA_HOME and made if missing', () {
    final directory = linuxSupportDirectory({
      'XDG_DATA_HOME': home.path,
      'HOME': '/nowhere',
    });

    expect(directory.path, endsWith(linuxApplicationId));
    expect(directory.existsSync(), isTrue);
  });

  test('without XDG_DATA_HOME it is under the home directory', () {
    final directory = linuxSupportDirectory({'HOME': home.path});

    expect(
      directory.path,
      pathIn(pathIn(pathIn(home.path, '.local'), 'share'), linuxApplicationId),
    );
  });

  test('a directory of the executable name is kept where it exists', () {
    final share = pathIn(pathIn(home.path, '.local'), 'share');
    Directory(pathIn(share, linuxLegacyDirectoryName))
        .createSync(recursive: true);

    final directory = linuxSupportDirectory({'HOME': home.path});

    expect(directory.path, pathIn(share, linuxLegacyDirectoryName));
  });
}
