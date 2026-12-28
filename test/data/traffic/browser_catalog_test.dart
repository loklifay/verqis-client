import 'dart:io';

import 'package:verqis_client/data/platform/linux_applications.dart';
import 'package:verqis_client/data/platform/pigeon/system.g.dart';
import 'package:verqis_client/data/traffic/browser_catalog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final class _SystemHost extends SystemHostApi {
  List<String> browsers = [];
  Object? failure;

  @override
  Future<List<String>> browserPackages() async {
    if (failure case final Object failure) throw failure;
    return browsers;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('browsers', () {
    test('a package matches as spelt', () {
      final browsers = Browsers(['org.mozilla.firefox']);

      expect(browsers.contains('org.mozilla.firefox'), isTrue);
      expect(browsers.contains('org.Mozilla.Firefox'), isFalse);
    });

    test('a Windows path matches in any case', () {
      final browsers = Browsers([
        r'C:\Program Files\Mozilla Firefox\firefox.exe',
      ]);

      expect(
        browsers.contains(r'c:\program files\mozilla firefox\FIREFOX.EXE'),
        isTrue,
      );
    });

    test('a Linux path matches as spelt', () {
      final browsers = Browsers(['/usr/bin/firefox']);

      expect(browsers.contains('/usr/bin/firefox'), isTrue);
      expect(browsers.contains('/usr/bin/Firefox'), isFalse);
    });
  });

  group('Android', () {
    test('the packages the system names are browsers', () async {
      final host = _SystemHost()..browsers = ['com.android.chrome'];

      final browsers = await AndroidBrowserCatalog(api: host).browsers();

      expect(browsers?.contains('com.android.chrome'), isTrue);
    });

    test('a refusing system leaves the browsers unknown', () async {
      final host = _SystemHost()
        ..failure = PlatformException(code: 'system-unavailable');

      final browsers = await AndroidBrowserCatalog(api: host).browsers();

      expect(browsers, isNull);
    });

    test('a build without the plugin leaves the browsers unknown', () async {
      final browsers = await AndroidBrowserCatalog().browsers();

      expect(browsers, isNull);
    });
  });

  group('the program a Windows command starts', () {
    test('is the quoted path past its arguments', () {
      expect(
        programOfCommand(
          r'"C:\Program Files\Mozilla Firefox\firefox.exe" -osint -url "%1"',
        ),
        r'C:\Program Files\Mozilla Firefox\firefox.exe',
      );
    });

    test('is the path up to .exe when unquoted', () {
      expect(
        programOfCommand(r'C:\Program Files\Internet Explorer\iexplore.exe'),
        r'C:\Program Files\Internet Explorer\iexplore.exe',
      );
    });

    test('is none for an empty command', () {
      expect(programOfCommand('  '), isNull);
      expect(programOfCommand('""'), isNull);
    });
  });

  group('Linux', () {
    test('the programs whose entry takes http links are browsers', () async {
      final root = Directory.systemTemp.createTempSync('xdg');
      addTearDown(() => root.deleteSync(recursive: true));
      final bin = Directory('${root.path}/bin')..createSync();
      for (final program in ['browser', 'editor']) {
        File('${bin.path}/$program').writeAsStringSync('');
      }
      final applications = Directory('${root.path}/data/applications')
        ..createSync(recursive: true);
      File('${applications.path}/browser.desktop').writeAsStringSync(
        '[Desktop Entry]\nType=Application\nName=Browser\nExec=browser %u\n'
        'MimeType=text/html;x-scheme-handler/http;x-scheme-handler/https;\n',
      );
      File('${applications.path}/editor.desktop').writeAsStringSync(
        '[Desktop Entry]\nType=Application\nName=Editor\nExec=editor %F\n'
        'MimeType=text/html;\n',
      );

      final browsers = await LinuxBrowserCatalog(
        directories: XdgDirectories(
          data: ['${root.path}/data'],
          searchPath: [bin.path],
        ),
      ).browsers();

      expect(
        browsers?.contains(
          File('${bin.path}/browser').resolveSymbolicLinksSync(),
        ),
        isTrue,
      );
      expect(
        browsers?.contains(
          File('${bin.path}/editor').resolveSymbolicLinksSync(),
        ),
        isFalse,
      );
    });
  });
}
