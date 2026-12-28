import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/build_service.dart';
import '../../tool/script_support.dart';
import '../../tool/windows_arch.dart';

void main() {
  group('the service laid into a checkout elsewhere', () {
    late Directory root;
    late String checkout;

    setUp(() {
      root = Directory.systemTemp.createTempSync('build_service');
      checkout = '${root.path}/client';
      Directory(checkout).createSync();
    });

    tearDown(() => root.deleteSync(recursive: true));

    void built(WindowsArch arch) {
      for (final name in [
        'verqis-service.exe',
        'wintun.dll',
        'mullvad-split-tunnel.sys',
        'mullvad-split-tunnel.cat',
        'mullvad-split-tunnel.inf',
      ]) {
        File('$checkout/${arch.serviceBin}/$name')
          ..createSync(recursive: true)
          ..writeAsStringSync('${arch.name} $name');
      }
    }

    test('goes into its bundle with the drivers and drops the tables', () {
      built(WindowsArch.x64);
      final bundle = '$checkout/${WindowsArch.x64.flutterBundle('Release')}';
      File('$bundle/geo/geoip.dat').createSync(recursive: true);
      final said = <String>[];

      layService(WindowsArch.x64, checkout: checkout, say: said.add);

      expect(
        File('$bundle/verqis-service.exe').readAsStringSync(),
        'x64 verqis-service.exe',
      );
      expect(File('$bundle/wintun.dll').readAsStringSync(), 'x64 wintun.dll');
      expect(Directory('$bundle/geo').existsSync(), isFalse);
      expect(said, contains('→ $bundle'));
    });

    test('stays where it was built without a bundle of its own', () {
      built(WindowsArch.arm64);
      final x64 = Directory(
        '$checkout/${WindowsArch.x64.flutterBundle('Release')}',
      )..createSync(recursive: true);
      final said = <String>[];

      layService(WindowsArch.arm64, checkout: checkout, say: said.add);

      expect(x64.listSync(), isEmpty);
      expect(said.single, startsWith('No arm64 bundle'));
    });

    test('is refused when a driver is missing', () {
      built(WindowsArch.x64);
      File('$checkout/${WindowsArch.x64.serviceBin}/wintun.dll').deleteSync();

      expect(
        () => layService(WindowsArch.x64, checkout: checkout),
        throwsA(
          isA<ScriptFailure>().having(
            (failure) => failure.message,
            'message',
            contains('fetch_wintun.dart --arch x64'),
          ),
        ),
      );
    });
  });

  test('the modules the service takes from the client are found', () {
    const String goMod = '''
module verqis-service

require verqis.local/dpiprobe v0.0.0

replace verqis.local/dpiprobe => ../verqis-client/server/dpiprobe

replace (
	verqis.local/pqpsk => ../verqis-client/server/pqpsk
	github.com/xtls/xray-core => C:/build/libxray/xray-core
)
''';
    expect(clientReplacements(goMod), <({String module, String path})>[
      (module: 'verqis.local/dpiprobe', path: 'server/dpiprobe'),
      (module: 'verqis.local/pqpsk', path: 'server/pqpsk'),
    ]);
  });

  test('a modfile points them at this checkout', () async {
    final Directory root = Directory.systemTemp.createTempSync('build_service');
    addTearDown(() => root.deleteSync(recursive: true));
    // Go takes the module root from the service's own go.mod even with a modfile.
    File('${root.path}/go.mod').writeAsStringSync('module verqis-service\n');
    final File modFile = File('${root.path}/build.mod')
      ..writeAsStringSync('''
module verqis-service

go 1.27

replace verqis.local/dpiprobe => ../verqis-client/server/dpiprobe
''');

    await pointAtThisCheckout(modFile.path, root);

    final String here = Directory.current.absolute.path.replaceAll(r'\', '/');
    expect(
      modFile.readAsStringSync(),
      contains('verqis.local/dpiprobe => $here/server/dpiprobe'),
    );
    expect(modFile.readAsStringSync(), isNot(contains('../verqis-client')));
  });
}
