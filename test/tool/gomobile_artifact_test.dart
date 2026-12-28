import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/gomobile_artifact.dart';

void main() {
  test('the engines are bound for the minSdk of the app', () {
    expect(
      androidApiOf(
        '# verqis.minSdk=21\nverqis.compileSdk=37\nverqis.minSdk=26\r\n',
      ),
      '26',
    );
    expect(
      int.parse(androidApiOf(File(gradleProperties).readAsStringSync())),
      greaterThanOrEqualTo(21),
    );
  });

  group('what a bind wrote', () {
    Uint8List zipOf(Map<String, List<int>> entries) {
      final Archive archive = Archive();
      for (final MapEntry(key: name, value: bytes) in entries.entries) {
        archive.add(ArchiveFile.noCompress(name, bytes.length, bytes));
      }
      return ZipEncoder().encodeBytes(archive);
    }

    final Map<String, List<int>> classes = <String, List<int>>{
      'go/Seq.class': <int>[1],
      'io/verqis/engines/libXray/LibXray.class': <int>[2],
      'io/verqis/engines/awgrouter/Awgrouter.class': <int>[3],
    };
    final Map<String, List<int>> entries = <String, List<int>>{
      'AndroidManifest.xml': <int>[4],
      'classes.jar': zipOf(classes),
      'jni/arm64-v8a/libgojni.so': 'the arm64 library'.codeUnits,
      'jni/armeabi-v7a/libgojni.so': 'the arm library'.codeUnits,
    };
    List<String> complaintsOf(Uint8List aar) => artifactComplaints(
      aar,
      javaPackage: 'io.verqis.engines',
      bound: const <String, String>{
        'libXray': 'example.org/libxray',
        'awgrouter': 'verqis-awg-router',
      },
    );
    List<String> without(String name) =>
        complaintsOf(zipOf(<String, List<int>>{...entries}..remove(name)));
    List<String> withEntry(String name) => complaintsOf(
      zipOf(<String, List<int>>{
        ...entries,
        name: <int>[5],
      }),
    );

    test('passes whole', () {
      expect(complaintsOf(zipOf(entries)), isEmpty);
    });

    test('fails without one of the ABIs', () {
      expect(without('jni/armeabi-v7a/libgojni.so'), [
        contains('jni/armeabi-v7a/libgojni.so'),
      ]);
    });

    test('fails on a library nobody asked for', () {
      expect(withEntry('jni/arm64-v8a/libother.so'), [
        contains('jni/arm64-v8a/libother.so'),
      ]);
      expect(withEntry('jni/x86_64/libgojni.so'), [
        contains('jni/x86_64/libgojni.so'),
      ]);
    });

    test('fails on an asset', () {
      expect(withEntry('assets/geoip.dat'), [contains('geoip.dat')]);
    });

    test('fails without the classes of a bound module', () {
      expect(without('classes.jar'), [contains('classes.jar')]);
      final Uint8List jar = zipOf(
        <String, List<int>>{...classes}
          ..remove('io/verqis/engines/awgrouter/Awgrouter.class'),
      );
      expect(
        complaintsOf(
          zipOf(<String, List<int>>{...entries, 'classes.jar': jar}),
        ),
        [contains('verqis-awg-router')],
      );
    });

    test('fails on a library that does not match its checksum', () {
      final Uint8List aar = zipOf(entries);
      final int at = String.fromCharCodes(aar).indexOf('the arm64 library');
      aar[at] ^= 0xff;
      expect(complaintsOf(aar), [contains('does not read back')]);
    });

    test('fails cut short', () {
      final Uint8List aar = zipOf(entries);
      expect(complaintsOf(Uint8List.sublistView(aar, 0, aar.length ~/ 2)), [
        contains('does not read back'),
      ]);
    });
  });

  group('the artifact moved into place', () {
    late Directory scratch;
    setUp(() => scratch = Directory.systemTemp.createTempSync('verqis_aar'));
    tearDown(() => scratch.deleteSync(recursive: true));

    test('replaces the previous one and leaves no second copy', () async {
      final File built = File('${scratch.path}/built.aar')
        ..writeAsStringSync('new');
      final File target = File('${scratch.path}/engines/engines.aar')
        ..createSync(recursive: true)
        ..writeAsStringSync('old');

      await moveInto(built, target);

      expect(target.readAsStringSync(), 'new');
      expect(built.existsSync(), isFalse);
      expect(target.parent.listSync(), hasLength(1));
    });

    test(
      'a target that cannot be replaced stays, and so does the build',
      () async {
        final File built = File('${scratch.path}/built.aar')
          ..writeAsStringSync('new');
        final Directory taken = Directory('${scratch.path}/engines/engines.aar')
          ..createSync(recursive: true);

        await expectLater(
          moveInto(built, File(taken.path)),
          throwsA(isA<FileSystemException>()),
        );

        expect(built.readAsStringSync(), 'new');
        expect(taken.parent.listSync().single.path, endsWith('engines.aar'));
      },
    );
  });
}
