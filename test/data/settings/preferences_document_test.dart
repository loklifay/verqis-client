import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:verqis_client/data/settings/preferences_document.dart';
import 'package:verqis_client/data/settings/preferences_migration.dart';
import 'package:verqis_client/data/settings/preferences_platform.dart';

void main() {
  late Directory directory;
  late PreferencesDocument document;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('verqis-preferences');
    document = PreferencesDocument.inside(directory);
  });

  tearDown(() => directory.deleteSync(recursive: true));

  group('the document', () {
    test('a file that is not there reads as no settings', () {
      expect(document.read(), isEmpty);
    });

    test('what is written comes back', () {
      document.update((entries) => entries['app.mtu'] = 1280);

      expect(document.read()['app.mtu'], 1280);
    });

    test('the shape on disk is the one the plugin writes', () {
      document.update((entries) => entries['app.logging'] = true);

      final written = jsonDecode(
        File(
          '${directory.path}${Platform.pathSeparator}'
          '${PreferencesDocument.fileName}',
        ).readAsStringSync(),
      );
      expect(written, <String, Object?>{'app.logging': true});
    });

    test('a document nobody can parse reads as no settings', () {
      File(
        '${directory.path}${Platform.pathSeparator}'
        '${PreferencesDocument.fileName}',
      ).writeAsStringSync('{not json');

      expect(document.read(), isEmpty);
    });

    test('a document nobody can parse is set aside, not written over', () {
      final file = File(
        '${directory.path}${Platform.pathSeparator}'
        '${PreferencesDocument.fileName}',
      )..writeAsStringSync('{not json');

      document.update((entries) => entries['app.mtu'] = 1280);

      expect(document.read(), <String, Object?>{'app.mtu': 1280});
      expect(File('${file.path}.unreadable').readAsStringSync(), '{not json');
    });

    test('a write that did not land says so', () {
      Directory(document.file.path).createSync();

      expect(document.update((entries) => entries['app.mtu'] = 1280), isFalse);
    });

    test('a write leaves nothing staged beside the document', () {
      document.update((entries) => entries['app.mtu'] = 1280);

      expect(
        directory.listSync().map((entity) => entity.uri.pathSegments.last),
        unorderedEquals(<String>[
          PreferencesDocument.fileName,
          '${PreferencesDocument.fileName}.lock',
        ]),
      );
    });

    /// The plugin loads the file once per process.
    test('a change made by somebody else survives the next write', () {
      document.update((entries) => entries['app.mtu'] = 1280);

      PreferencesDocument.inside(directory)
          .update((entries) => entries['app.logging'] = true);
      document.update((entries) => entries['app.reconnect'] = false);

      expect(document.read(), <String, Object?>{
        'app.mtu': 1280,
        'app.logging': true,
        'app.reconnect': false,
      });
    });
  });

  group('migrating the document', () {
    test('a document from before the version is stamped with this one', () {
      document.update((entries) => entries['app.mtu'] = 1280);

      document.migrate();

      expect(document.read(), <String, Object?>{
        'app.mtu': 1280,
        storageVersionKey: preferencesVersion,
      });
    });

    test('a document from a newer build is not written at all', () {
      const newer = '{ "$storageVersionKey": ${preferencesVersion + 1} }';
      document.file.writeAsStringSync(newer);

      document.migrate();

      expect(document.file.readAsStringSync(), newer);
    });
  });

  group('the store the application reads it through', () {
    late DocumentPreferencesStore store;

    setUp(() => store = DocumentPreferencesStore(document));

    test('every kind of value goes there and back', () async {
      const options = SharedPreferencesOptions();
      await store.setString('string', 'text', options);
      await store.setBool('bool', true, options);
      await store.setInt('int', 7, options);
      await store.setDouble('double', 1.5, options);
      await store.setStringList('list', <String>['a', 'b'], options);

      expect(await store.getString('string', options), 'text');
      expect(await store.getBool('bool', options), isTrue);
      expect(await store.getInt('int', options), 7);
      expect(await store.getDouble('double', options), 1.5);
      expect(await store.getStringList('list', options), <String>['a', 'b']);
    });

    test('a value that did not land is an error, not a quiet success', () {
      Directory(document.file.path).createSync();

      expect(
        store.setInt('app.mtu', 1280, const SharedPreferencesOptions()),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('the allow list is what limits a read', () async {
      const options = SharedPreferencesOptions();
      await store.setInt('kept', 1, options);
      await store.setInt('dropped', 2, options);

      final read = await store.getPreferences(
        const GetPreferencesParameters(
          filter: PreferencesFilters(allowList: <String>{'kept'}),
        ),
        options,
      );

      expect(read, <String, Object?>{'kept': 1});
    });

    test('clearing takes only what the filter names', () async {
      const options = SharedPreferencesOptions();
      await store.setInt('kept', 1, options);
      await store.setInt('dropped', 2, options);

      await store.clear(
        const ClearPreferencesParameters(
          filter: PreferencesFilters(allowList: <String>{'dropped'}),
        ),
        options,
      );

      expect(document.read(), <String, Object?>{'kept': 1});
    });
  });
}
