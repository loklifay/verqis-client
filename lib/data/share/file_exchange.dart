import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import 'network_drive.dart';

const AppLogger _logger = AppLogger('share');

const int _fileLimit = 32 * 1024 * 1024;

/// A phone camera at its largest writes about 30 MB per shot.
const int _pictureLimit = 64 * 1024 * 1024;

/// [volumeAway]: the drive is unplugged, so the path must be kept, not dropped.
enum PathPresence { here, gone, volumeAway }

/// `C:\`, a UNC share or `/`, empty for a relative path.
String volumeOf(String path) {
  if (_driveLetter.hasMatch(path)) return path.substring(0, 3);
  if (_uncShare.stringMatch(path) case final String share) return share;
  return path.startsWith('/') ? '/' : '';
}

final RegExp _driveLetter = RegExp(r'^[A-Za-z]:[\\/]');
final RegExp _uncShare = RegExp(r'^[\\/]{2}[^\\/]+[\\/][^\\/]+');

/// Where a saved file went: [downloadsName] is set when no picker could ask
/// and the file went straight to Downloads under that name.
typedef SavedFile = ({String? downloadsName});

/// Saves into Downloads where no document picker can ask where. Null when the
/// storage permission was refused.
typedef _DownloadsSaver = Future<String?> Function(
  String fileName,
  Uint8List bytes,
);

typedef NamedFile = ({String name, Uint8List bytes});

abstract interface class FileExchange {
  /// Success with null when nothing was picked, a failure when unreadable or
  /// too large.
  Future<Result<Uint8List?>> readFile({List<String> extensions});

  /// Success with null when nothing was picked, a failure when unreadable or
  /// too large.
  Future<Result<Uint8List?>> readImageFile();

  /// Several at once with their names, held together: success with null when
  /// nothing was picked, a failure when one is unreadable or all too large.
  Future<Result<List<NamedFile>?>> readFiles();

  /// Several at once, for a series of QR codes. Each is read once the one
  /// before it is released, so a series of photos is never held whole.
  Stream<Uint8List> readImageFiles();

  /// Null if nothing was picked.
  Future<String?> pickFilePath({List<String> extensions});

  /// A folder on the desktop, null if nothing was picked.
  Future<String?> pickFolderPath();

  /// Success with null when the dialog was dismissed or the storage permission
  /// refused.
  Future<Result<SavedFile?>> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
  });

  /// Behind the seam because real file system calls never settle under a
  /// widget test's clock.
  Future<PathPresence> presenceOf(String path);

  Future<void> shareText(String text, {String? subject});

  Future<void> shareTextFile({required String fileName, required String text});
}

extension FileExchangeText on FileExchange {
  Future<Result<String?>> readTextFile({
    List<String> extensions = const [],
  }) async => switch (await readFile(extensions: extensions)) {
    Success(:final value) => Result.success(
      value == null ? null : utf8.decode(value, allowMalformed: true),
    ),
    Failure(:final failure) => Result.failure(failure),
  };

  Future<Result<SavedFile?>> saveTextFile({
    required String fileName,
    required String text,
  }) => saveFile(
    fileName: fileName,
    bytes: Uint8List.fromList(utf8.encode(text)),
    mimeType: 'text/plain',
  );
}

/// Android and iOS filter the document picker by MIME type, which drops an
/// extension with no registered type (`.backup`, `.conf`) and greys the file
/// out, so there every file is shown. Desktop pickers match the extension.
bool _filterByExtension(List<String> extensions) =>
    extensions.isNotEmpty && !Platform.isAndroid && !Platform.isIOS;

final class PluginFileExchange implements FileExchange {
  const PluginFileExchange({this._downloads});

  /// Set only where there is no picker to save with.
  final _DownloadsSaver? _downloads;

  @override
  Future<Result<Uint8List?>> readFile({
    List<String> extensions = const [],
  }) async {
    final byExtension = _filterByExtension(extensions);
    final picked = await FilePicker.pickFile(
      type: byExtension ? FileType.custom : FileType.any,
      allowedExtensions: byExtension ? extensions : null,
    );
    if (picked == null) return const Result.success(null);
    if (await _overTheLimit(picked, _fileLimit)) {
      return const Result.failure(FileFailure(FileFailureReason.tooLarge));
    }
    try {
      return Result.success(await picked.readAsBytes());
    } on Exception catch (error, stackTrace) {
      _logger.warning('Picked file could not be read', error, stackTrace);
      return const Result.failure(FileFailure(FileFailureReason.unreadable));
    }
  }

  @override
  Future<Result<Uint8List?>> readImageFile() async {
    final picked = await FilePicker.pickFile(type: FileType.image);
    if (picked == null) return const Result.success(null);
    if (await _overTheLimit(picked, _pictureLimit)) {
      return const Result.failure(FileFailure(FileFailureReason.tooLarge));
    }
    try {
      return Result.success(await picked.readAsBytes());
    } on Exception catch (error, stackTrace) {
      _logger.warning('Picked picture could not be read', error, stackTrace);
      return const Result.failure(FileFailure(FileFailureReason.unreadable));
    }
  }

  @override
  Future<Result<List<NamedFile>?>> readFiles() async {
    final List<PlatformFile> picked = await FilePicker.pickFiles(
      type: FileType.any,
    );
    if (picked.isEmpty) return const Result.success(null);
    final files = <NamedFile>[];
    var held = 0;
    for (final PlatformFile file in picked) {
      if (await _overTheLimit(file, _fileLimit - held)) {
        return const Result.failure(FileFailure(FileFailureReason.tooLarge));
      }
      try {
        final bytes = await file.readAsBytes();
        held += bytes.length;
        files.add((name: file.name, bytes: bytes));
      } on Exception catch (error, stackTrace) {
        _logger.warning('Picked file could not be read', error, stackTrace);
        return const Result.failure(FileFailure(FileFailureReason.unreadable));
      }
    }
    return Result.success(files);
  }

  @override
  Stream<Uint8List> readImageFiles() async* {
    final List<PlatformFile> picked = await FilePicker.pickFiles(
      type: FileType.image,
    );
    for (final PlatformFile file in picked) {
      if (await _overTheLimit(file, _pictureLimit)) continue;
      final Uint8List bytes;
      try {
        bytes = await file.readAsBytes();
      } on Exception catch (error, stackTrace) {
        _logger.warning('Picked picture could not be read', error, stackTrace);
        continue;
      }
      yield bytes;
    }
  }

  @override
  Future<String?> pickFilePath({List<String> extensions = const []}) async {
    final byExtension = _filterByExtension(extensions);
    final picked = await FilePicker.pickFile(
      type: byExtension ? FileType.custom : FileType.any,
      allowedExtensions: byExtension ? extensions : null,
    );
    return switch (picked?.path) {
      final String path => sharedNameOf(path),
      null => null,
    };
  }

  @override
  Future<String?> pickFolderPath() async {
    final picked = await FilePicker.pickDirectory();
    if (picked == null || !picked.isScheme('file')) return null;
    return sharedNameOf(picked.toFilePath());
  }

  @override
  Future<Result<SavedFile?>> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    if (_downloads case final downloads?) {
      try {
        final name = await downloads(fileName, bytes);
        return Result.success(name == null ? null : (downloadsName: name));
      } on AppFailure catch (failure) {
        return Result.failure(failure);
      }
    }
    final saved = await FilePicker.saveFile(
      fileName: fileName,
      bytes: bytes,
      mimeType: mimeType,
    );
    return Result.success(saved == null ? null : (downloadsName: null));
  }

  @override
  Future<PathPresence> presenceOf(String path) async {
    if (await File(path).exists()) return PathPresence.here;
    final volume = volumeOf(path);
    if (volume.isEmpty || await Directory(volume).exists()) {
      return PathPresence.gone;
    }
    return PathPresence.volumeAway;
  }

  /// Falls back to the file system where the picker reports no size (Windows).
  /// An unmeasurable file is left to the read.
  Future<bool> _overTheLimit(PlatformFile file, int limit) async {
    final int? bytes = file.lengthSync() ?? await file.length();
    if (bytes == null) {
      _logger.warning('Picked file could not be measured');
      return false;
    }
    if (bytes <= limit) return false;
    _logger.warning('Picked file is $bytes bytes, over the limit of $limit');
    return true;
  }

  @override
  Future<void> shareText(String text, {String? subject}) =>
      SharePlus.instance.share(ShareParams(text: text, subject: subject));

  /// Windows before 17763 has no file share sheet and `share_plus` throws
  /// there, so the file is saved instead.
  @override
  Future<void> shareTextFile({
    required String fileName,
    required String text,
  }) async {
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              Uint8List.fromList(utf8.encode(text)),
              name: fileName,
              mimeType: 'text/plain',
            ),
          ],
          fileNameOverrides: [fileName],
        ),
      );
    } on UnimplementedError catch (error, stackTrace) {
      _logger.warning('No share sheet for files here', error, stackTrace);
      await saveTextFile(fileName: fileName, text: text);
    }
  }
}
