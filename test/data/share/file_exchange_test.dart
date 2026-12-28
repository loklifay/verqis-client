import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/share/file_exchange.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the volume a path names', () {
    test('is the drive of a Windows path, whichever slash it uses', () {
      expect(volumeOf(r'C:\Program Files\Browser\browser.exe'), r'C:\');
      expect(volumeOf('c:/tools/app.exe'), 'c:/');
    });

    test('is the share of a UNC path', () {
      expect(volumeOf(r'\\server\share\app.exe'), r'\\server\share');
    });

    test('is the root of a POSIX path', () {
      expect(volumeOf('/usr/bin/browser'), '/');
    });

    test('is nothing at all for a relative one', () {
      expect(volumeOf('browser.exe'), isEmpty);
      expect(volumeOf(r'Browser\browser.exe'), isEmpty);
    });
  });

  /// Windows reports no size with the pick, so the limit is measured by a read.
  group('a picked text file', () {
    const exchange = PluginFileExchange();

    void pick(_PickedFile file) {
      final previous = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _OnePick(file);
      addTearDown(() => FilePickerPlatform.instance = previous);
    }

    test('over the limit is refused before it is read', () async {
      pick(_PickedFile('config.vpn', length: 64 * 1024 * 1024));

      final result = await exchange.readTextFile();

      expect(
        (result as Failure<String?>).failure,
        const FileFailure(FileFailureReason.tooLarge),
      );
    });

    test('that could not be measured is left to the read', () async {
      pick(_PickedFile('config.vpn', length: null));

      final result = await exchange.readTextFile();

      expect((result as Success<String?>).value, 'vpn://config');
    });
  });
}

final class _PickedFile extends PlatformFile {
  _PickedFile(this.name, {required this._length});

  @override
  final String name;

  final int? _length;

  @override
  Uri get uri => Uri.file(name);

  @override
  get xFile => throw UnimplementedError();

  @override
  int? lengthSync() => null;

  @override
  Future<int?> length() async => _length;

  @override
  Future<Uint8List> readAsBytes() async =>
      Uint8List.fromList(utf8.encode('vpn://config'));

  @override
  Stream<Uint8List> readAsByteStream() => Stream.fromFuture(readAsBytes());
}

final class _OnePick extends FilePickerPlatform {
  _OnePick(this._file);

  final PlatformFile _file;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => _file;
}
