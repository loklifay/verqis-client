import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/install/awg_source_image.dart';

import '../../tool/awg_server_image.dart';

void main() {
  group('the AmneziaWG server image context', () {
    test('builds the patched engine and carries every file it copies in', () {
      final Directory out = Directory.systemTemp.createTempSync('awg-image-');
      addTearDown(() => out.deleteSync(recursive: true));
      File('${out.path}/stale').writeAsStringSync('left from before');

      writeAwgServerImage(out);

      final String dockerfile = File('${out.path}/Dockerfile')
          .readAsStringSync();
      expect(dockerfile, contains('go mod download'));
      expect(dockerfile, isNot(contains('amneziavpn/amneziawg-go:latest')));
      for (final String name in awgEngineServerSources) {
        expect(
          File('${out.path}/src/$name').existsSync(),
          isTrue,
          reason: name,
        );
      }
      expect(File('${out.path}/stale').existsSync(), isFalse);
    });
  });
}
