import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:verqis_client/app/theme/custom_font_providers.dart';
import 'package:verqis_client/app/theme/wallpaper_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/storage/chosen_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'memory_file_store.dart';

void main() {
  test('every chosen file is one a reset takes', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    for (final store in [
      container.read(customFontStoreProvider),
      container.read(wallpaperStoreProvider),
    ]) {
      expect(
        store,
        isA<SupportFileStore>().having(
          (store) => store.fileName,
          'fileName',
          isIn(chosenFileNames),
        ),
      );
    }
  });

  test('a write that fails part way leaves the file before it', () async {
    final directory = Directory.systemTemp.createTempSync('verqis-chosen');
    addTearDown(() => directory.deleteSync(recursive: true));
    Future<Directory?> here() async => directory;
    await SupportFileStore(
      wallpaperFileName,
      directory: here,
    ).write(Uint8List.fromList([1, 2, 3, 4]));

    final written = await IOOverrides.runZoned(
      () => SupportFileStore(
        wallpaperFileName,
        directory: here,
      ).write(Uint8List.fromList([9, 9, 9, 9, 9, 9])),
      createFile: (path) => _TornFile(Zone.root.run(() => File(path))),
    );

    expect(
      written,
      isA<Failure<void>>().having(
        (failure) => failure.failure,
        'failure',
        const StorageFailure(StorageFailureReason.writeFailed),
      ),
    );
    expect(await SupportFileStore(wallpaperFileName, directory: here).read(), [
      1,
      2,
      3,
      4,
    ]);
    expect(directory.listSync(), hasLength(1));
  });

  group('in a backup', () {
    test('a file goes as Base64 and comes back as itself', () async {
      final wallpaper = MemoryFileStore()
        ..bytes = Uint8List.fromList([1, 2, 3]);
      final here = ChosenFilesStore({
        wallpaperBackupKey: wallpaper,
        interfaceFontBackupKey: MemoryFileStore(),
      });
      final document = switch (await here.load()) {
        Success(:final value) => value,
        Failure() => fail('expected a document'),
      };
      expect(document.keys, [wallpaperBackupKey]);

      final elsewhere = MemoryFileStore();
      final font = MemoryFileStore()..bytes = Uint8List.fromList([9]);
      await ChosenFilesStore({
        wallpaperBackupKey: elsewhere,
        interfaceFontBackupKey: font,
      }).save(document);

      expect(elsewhere.bytes, [1, 2, 3]);
      expect(font.bytes, [9], reason: 'a file the backup lacks stays');
    });
  });
}

/// A file whose every write stops after half its bytes, as a full disk does.
final class _TornFile implements File {
  _TornFile(this._file);

  final File _file;

  @override
  String get path => _file.path;

  @override
  Directory get parent => _file.parent;

  @override
  Future<bool> exists() => _file.exists();

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) async {
    await _file.writeAsBytes(bytes.sublist(0, bytes.length ~/ 2), flush: true);
    throw FileSystemException('No space left on device', path);
  }

  @override
  Future<File> rename(String newPath) => _file.rename(newPath);

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      _file.delete(recursive: recursive);

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
