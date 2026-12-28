import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:meta/meta.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import '../storage/platform_storage.dart';
import '../../app/theme/app_icon.dart';
import '../../app/theme/gradient_field.dart';
import '../../app/theme/mark_raster.dart';
import '../../core/file_paths.dart';
import '../../core/logging/app_logger.dart';

const AppLogger _logger = AppLogger('desktop');

/// The format caps an entry at 256 px, also the largest the shell draws.
const List<int> _sizes = <int>[16, 24, 32, 48, 64, 128, 256];

/// Drawn, not shipped: a palette built on screen has no file to use.
class WindowIcon {
  const WindowIcon({this.bundle, this.directory});

  final AssetBundle? bundle;
  final Directory? directory;

  AssetBundle get _assets => bundle ?? rootBundle;

  /// Null off Windows. Named after its look, so a palette is drawn once, and
  /// staged then renamed, so a torn write never stands for it. A new one takes
  /// the others away, one caller at a time. [brightness] is the system theme's.
  Future<String?> write(
    AppMarkSettings settings, {
    required Brightness brightness,
  }) async {
    if (!Platform.isWindows) return null;

    final folder = directory ?? await platformSupportFolder('icons');
    final file = File(
      pathIn(folder.path, 'window_${_name(settings, brightness)}.ico'),
    );
    if (file.existsSync()) return file.path;

    final icon = await encode(settings, brightness: brightness);
    await folder.create(recursive: true);
    final staged = File('${file.path}.part');
    await staged.writeAsBytes(icon, flush: true);
    await staged.rename(file.path);
    await _forgetOthers(folder, file);
    return file.path;
  }

  Future<void> _forgetOthers(Directory folder, File kept) async {
    await for (final entity in folder.list()) {
      final name = entity.uri.pathSegments.last;
      if (entity is! File ||
          entity.path == kept.path ||
          !name.startsWith('window_') ||
          !name.endsWith('.ico')) {
        continue;
      }
      try {
        await entity.delete();
      } on FileSystemException catch (error) {
        _logger.debug('An earlier window icon stays: $error');
      }
    }
  }

  @visibleForTesting
  Future<Uint8List> encode(
    AppMarkSettings settings, {
    required Brightness brightness,
  }) async {
    final source = await decodeMark(_assets, artwork: settings.isArtwork);
    final palette = settings.palette;
    final field = palette == null
        ? null
        : await GradientFields.instance.resolve(palette);
    final ink = settings.isSilhouette ? _ink(brightness) : null;

    try {
      return _ico(<Uint8List>[
        for (final size in _sizes) await _frame(source, field, ink, size),
      ]);
    } finally {
      source.dispose();
    }
  }

  Future<Uint8List> _frame(
    ui.Image source,
    ui.Image? field,
    Color? ink,
    int size,
  ) async {
    final rect = Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble());
    final recorder = ui.PictureRecorder();
    paintMark(Canvas(recorder), rect, source, field: field, ink: ink);
    return encodeFrame(recorder.endRecording(), size);
  }

  /// The silhouette stands bare on the taskbar, which follows the system theme.
  Color _ink(Brightness brightness) => brightness == Brightness.dark
      ? const Color(0xFFFFFFFF)
      : const Color(0xFF000000);

  String _name(AppMarkSettings settings, Brightness brightness) {
    if (settings.palette case final palette?) return palette.signature;
    if (settings.isArtwork) return AppIconMark.legacy.name;
    return '${AppIconMark.silhouette.name}_${brightness.name}';
  }
}

/// Frames are PNG, which every Windows since Vista reads and which keeps 256 px
/// small. An edge of 256 is written as 0: the field is one byte wide.
Uint8List _ico(List<Uint8List> frames) {
  const int header = 6;
  const int entry = 16;

  final bytes = BytesBuilder();
  final directory = ByteData(header + entry * frames.length);
  directory.setUint16(0, 0, Endian.little);
  directory.setUint16(2, 1, Endian.little);
  directory.setUint16(4, frames.length, Endian.little);

  var offset = header + entry * frames.length;
  for (final (index, frame) in frames.indexed) {
    final at = header + entry * index;
    final edge = _sizes[index];
    directory
      ..setUint8(at, edge & 0xFF)
      ..setUint8(at + 1, edge & 0xFF)
      ..setUint8(at + 2, 0)
      ..setUint8(at + 3, 0)
      ..setUint16(at + 4, 1, Endian.little)
      ..setUint16(at + 6, 32, Endian.little)
      ..setUint32(at + 8, frame.length, Endian.little)
      ..setUint32(at + 12, offset, Endian.little);
    offset += frame.length;
  }

  bytes.add(directory.buffer.asUint8List());
  for (final frame in frames) {
    bytes.add(frame);
  }
  return bytes.toBytes();
}
