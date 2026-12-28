import 'dart:io';

import 'package:verqis_client/data/platform/linux_applications.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:flutter_test/flutter_test.dart';

String _entry(String body) => '[Desktop Entry]\nType=Application\n$body\n';

/// A data directory and a search path of the test's own, with [programs] in
/// the search path.
({XdgDirectories directories, Directory root}) _machine(List<String> programs) {
  final root = Directory.systemTemp.createTempSync('xdg');
  addTearDown(() => root.deleteSync(recursive: true));
  final bin = Directory('${root.path}/bin')..createSync();
  for (final program in programs) {
    File('${bin.path}/$program').writeAsStringSync('');
  }
  Directory('${root.path}/data/applications').createSync(recursive: true);
  return (
    directories: XdgDirectories(
      data: ['${root.path}/data'],
      searchPath: [bin.path],
    ),
    root: root,
  );
}

void _install(Directory root, String name, String text) =>
    File('${root.path}/data/applications/$name').writeAsStringSync(text);

void main() {
  group('a desktop entry', () {
    test('names the application in the language asked first', () {
      final entry = parseDesktopEntry(
        _entry('Name=Browser\nName[ru]=Браузер\nExec=browser %u'),
        locales: ['ru_RU', 'ru'],
      );

      expect(entry?.name, 'Браузер');
    });

    test('that is not an application or is hidden is skipped', () {
      expect(
        parseDesktopEntry('[Desktop Entry]\nType=Link\nName=A\nExec=a'),
        isNull,
      );
      expect(parseDesktopEntry(_entry('Name=A\nExec=a\nHidden=true')), isNull);
    });

    test('reads only its own group', () {
      final entry = parseDesktopEntry(
        '${_entry('Name=Editor\nExec=editor')}'
        '[Desktop Action new]\nName=New window\nExec=editor --new\n',
      );

      expect(entry?.name, 'Editor');
      expect(entry?.exec, 'editor');
    });
  });

  group('the program an Exec line starts', () {
    test('is its first argument without field codes', () {
      expect(commandOf('firefox %u'), 'firefox');
    });

    test('keeps the spaces of a quoted path', () {
      expect(commandOf(r'"/opt/My App/run" --flag %F'), '/opt/My App/run');
    });

    test('is past env and the variables it sets', () {
      expect(
        commandOf('env GDK_BACKEND=x11 -u LANG telegram -- %u'),
        'telegram',
      );
    });

    test('is none on an empty line', () {
      expect(commandOf('   '), isNull);
    });
  });

  group('the applications of the menu', () {
    test('are found through the search path, one per program', () {
      final machine = _machine(['browser']);
      _install(machine.root, 'a.desktop', _entry('Name=Browser\nExec=browser'));
      _install(
        machine.root,
        'b.desktop',
        _entry('Name=Private\nExec=browser -p'),
      );

      final apps = readApplications(machine.directories);

      expect(apps.map((app) => app.name), ['Browser']);
      expect(
        apps.single.executable,
        File('${machine.root.path}/bin/browser').resolveSymbolicLinksSync(),
      );
    });

    test('leave out a program that is not there and a sandbox launcher', () {
      final machine = _machine(['flatpak']);
      _install(machine.root, 'gone.desktop', _entry('Name=Gone\nExec=gone'));
      _install(
        machine.root,
        'sandboxed.desktop',
        _entry('Name=Sandboxed\nExec=flatpak run org.example.App'),
      );
      _install(
        machine.root,
        'try.desktop',
        _entry('Name=Tried\nExec=flatpak\nTryExec=absent'),
      );

      expect(readApplications(machine.directories), isEmpty);
    });

    test('leave out this program', () {
      final machine = _machine(['verqis']);
      _install(machine.root, 'v.desktop', _entry('Name=Verqis\nExec=verqis'));
      final own = File('${machine.root.path}/bin/verqis')
          .resolveSymbolicLinksSync();

      expect(readApplications(machine.directories, exclude: own), isEmpty);
    });

    test('mark a browser by any entry of its program', () {
      final machine = _machine(['browser']);
      _install(machine.root, 'a.desktop', _entry('Name=Browser\nExec=browser'));
      _install(
        machine.root,
        'b.desktop',
        _entry('Name=Links\nExec=browser %u\nMimeType=x-scheme-handler/http;'),
      );

      final app = readApplications(machine.directories).single;

      expect(app.name, 'Browser');
      expect(app.browser, isTrue);
    });

    test('mark one kept off the menu as a system one', () {
      final machine = _machine(['helper']);
      _install(
        machine.root,
        'h.desktop',
        _entry('Name=Helper\nExec=helper\nNoDisplay=true'),
      );

      expect(readApplications(machine.directories).single.hidden, isTrue);
    });
  });

  group('an icon', () {
    test('is the nearest size not smaller than asked', () {
      final machine = _machine([]);
      for (final size in [32, 128, 256]) {
        File(
          '${machine.root.path}/data/icons/hicolor/${size}x$size/apps/app.png',
        ).createSync(recursive: true);
      }

      expect(
        findIcon('app', 96, machine.directories),
        endsWith('128x128/apps/app.png'),
      );
    });

    test('falls back to pixmaps, and an SVG is none', () {
      final machine = _machine([]);
      File('${machine.root.path}/data/pixmaps/app.png')
          .createSync(recursive: true);

      expect(findIcon('app', 48, machine.directories), endsWith('app.png'));
      expect(
        findIcon('/usr/share/icons/app.svg', 48, machine.directories),
        isNull,
      );
    });
  });

  group('Linux', () {
    test('lists the menu with icons named and helpers as system', () async {
      final machine = _machine(['browser', 'helper']);
      _install(
        machine.root,
        'a.desktop',
        _entry('Name=Browser\nExec=browser\nIcon=browser'),
      );
      _install(
        machine.root,
        'h.desktop',
        _entry('Name=Helper\nExec=helper\nNoDisplay=true'),
      );
      final channel = LinuxSystemChannel(
        directories: machine.directories,
        ownExecutable: '/opt/verqis/verqis_client',
        localeName: 'en_US.UTF-8',
      );

      final apps = await channel.installedApps();

      expect(apps.map((app) => (app.label, app.hasIcon, app.isSystem)), [
        ('Browser', true, false),
        ('Helper', false, true),
      ]);
    });
  });
}
