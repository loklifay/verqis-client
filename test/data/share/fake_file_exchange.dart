import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/share/file_exchange.dart';

/// Stands in for the native plugins: the test sets picks, reads what went out.
final class FakeFileExchange implements FileExchange {
  final List<({String fileName, Uint8List bytes, String text})> saved = [];
  final List<({String fileName, String text})> sentFiles = [];
  final List<String> sentTexts = [];

  /// What the next pick returns. Null stands for a dismissed dialog.
  String? pickedText;

  /// Set instead of [pickedText] for a file that is not text.
  Uint8List? pickedBytes;

  /// Set instead of [pickedText] for a file the picker refuses to read.
  AppFailure? pickFailure;

  /// What the next pick of several files returns, or [pickFailure].
  List<NamedFile>? pickedFiles;

  /// What the next path pick returns.
  String? pickedPath;

  /// What the next folder pick returns.
  String? pickedFolder;

  /// What the next picture pick returns.
  List<Uint8List> pickedPictures = const [];

  /// How often the reader of a series held it back while busy with a picture.
  int seriesHeld = 0;

  bool saveSucceeds = true;

  /// Set to stand for a television: a save goes to Downloads under this name.
  String? downloadsName;

  /// What the file system says about a path. Anything not named is present.
  final Map<String, PathPresence> presence = <String, PathPresence>{};

  @override
  Future<Result<Uint8List?>> readFile({
    List<String> extensions = const [],
  }) async {
    if (pickFailure case final failure?) return Result.failure(failure);
    final text = pickedText;
    return Result.success(
      pickedBytes ??
          (text == null ? null : Uint8List.fromList(utf8.encode(text))),
    );
  }

  @override
  Future<Result<List<NamedFile>?>> readFiles() async => switch (pickFailure) {
    final failure? => Result.failure(failure),
    null => Result.success(pickedFiles),
  };

  /// The first of [pickedPictures], or [pickFailure].
  @override
  Future<Result<Uint8List?>> readImageFile() async {
    if (pickFailure case final failure?) return Result.failure(failure);
    return Result.success(pickedPictures.firstOrNull);
  }

  @override
  Stream<Uint8List> readImageFiles() {
    final pictures = pickedPictures.iterator;
    final series = StreamController<Uint8List>();
    void next() {
      if (series.isPaused || series.isClosed) return;
      if (!pictures.moveNext()) {
        unawaited(series.close());
        return;
      }
      series.add(pictures.current);
      Timer.run(next);
    }

    series
      ..onListen = next
      ..onPause = (() => seriesHeld++)
      ..onResume = next;
    return series.stream;
  }

  @override
  Future<String?> pickFilePath({List<String> extensions = const []}) async =>
      pickedPath;

  @override
  Future<String?> pickFolderPath() async => pickedFolder;

  @override
  Future<Result<SavedFile?>> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    if (saveSucceeds) {
      saved.add((
        fileName: fileName,
        bytes: bytes,
        text: utf8.decode(bytes, allowMalformed: true),
      ));
    }
    return Result.success(saveSucceeds ? (downloadsName: downloadsName) : null);
  }

  @override
  Future<PathPresence> presenceOf(String path) async =>
      presence[path] ?? PathPresence.here;

  @override
  Future<void> shareText(String text, {String? subject}) async =>
      sentTexts.add(text);

  @override
  Future<void> shareTextFile({
    required String fileName,
    required String text,
  }) async => sentFiles.add((fileName: fileName, text: text));
}
