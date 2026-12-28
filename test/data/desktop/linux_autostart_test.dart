import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/desktop/linux_autostart.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('autostart');
    addTearDown(() => directory.delete(recursive: true));
  });

  LinuxAutostart autostart({String executable = '/opt/verqis/verqis'}) =>
      LinuxAutostart(configHome: directory.path, executable: executable);

  File entry() => File('${directory.path}/autostart/io.verqis.client.desktop');

  test('nothing is on before an entry is written', () {
    expect(autostart().isEnabled, isFalse);
    expect(autostart().startsMinimized, isFalse);
  });

  test('turning it on writes an entry that starts in the tray', () {
    autostart().setEnabled(enabled: true);

    expect(autostart().isEnabled, isTrue);
    expect(autostart().startsMinimized, isTrue);
    expect(
      entry().readAsStringSync(),
      contains('Exec="/opt/verqis/verqis" --tray'),
    );
  });

  test('a start with the window comes without the tray argument', () {
    autostart().setEnabled(enabled: true, minimized: false);

    expect(autostart().isEnabled, isTrue);
    expect(autostart().startsMinimized, isFalse);
  });

  test('turning it off removes the entry', () {
    autostart()
      ..setEnabled(enabled: true)
      ..setEnabled(enabled: false);

    expect(entry().existsSync(), isFalse);
    expect(autostart().isEnabled, isFalse);
  });

  test('an entry the desktop hid is off', () {
    autostart().setEnabled(enabled: true);
    entry().writeAsStringSync('Hidden=true\n', mode: FileMode.append);

    expect(autostart().isEnabled, isFalse);
  });

  test('a path with spaces and quotes stays one argument', () {
    autostart(executable: r'/home/a b/"v"/$x').setEnabled(enabled: true);

    expect(
      entry().readAsStringSync(),
      contains(r'Exec="/home/a b/\"v\"/\$x" --tray'),
    );
  });
}
