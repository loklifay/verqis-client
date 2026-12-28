import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:verqis_client/app/theme/app_icon.dart';
import 'package:verqis_client/app/theme/icon_gradient.dart';
import 'package:verqis_client/data/desktop/window_icon.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// `LoadImage` answers nothing rather than an error for a bad header.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late WindowIcon icons;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('window_icon');
    icons = WindowIcon(bundle: _SquareBundle(), directory: directory);
  });

  tearDown(() => directory.deleteSync(recursive: true));

  Future<String?> write(AppMarkSettings settings) =>
      icons.write(settings, brightness: Brightness.light);

  Future<Uint8List> encode(AppMarkSettings settings) =>
      icons.encode(settings, brightness: Brightness.light);

  test(
    'the container names a frame at every size the shell asks for',
    () async {
      final icon = await encode(const AppMarkSettings(mark: AppIconMark.ocean));
      final header = ByteData.sublistView(icon);

      expect(header.getUint16(0, Endian.little), 0, reason: 'reserved');
      expect(
        header.getUint16(2, Endian.little),
        1,
        reason: 'an icon, not a cursor',
      );
      final frames = header.getUint16(4, Endian.little);
      expect(frames, greaterThan(1));

      var offset = 6 + 16 * frames;
      for (var index = 0; index < frames; index++) {
        final entry = 6 + 16 * index;
        final length = header.getUint32(entry + 8, Endian.little);
        expect(
          header.getUint32(entry + 12, Endian.little),
          offset,
          reason: 'frame $index does not start where the one before ended',
        );
        expect(header.getUint8(entry + 1), header.getUint8(entry));
        expect(header.getUint16(entry + 6, Endian.little), 32, reason: 'depth');

        final frame = Uint8List.sublistView(icon, offset, offset + length);
        expect(frame.sublist(0, 8), _png, reason: 'frame $index is not a PNG');
        offset += length;
      }
      expect(offset, icon.length, reason: 'bytes past the last frame');
    },
  );

  test('the largest frame writes its edge as zero', () async {
    final icon = await encode(const AppMarkSettings(mark: AppIconMark.ocean));
    final header = ByteData.sublistView(icon);
    final frames = header.getUint16(4, Endian.little);
    expect(header.getUint8(6 + 16 * (frames - 1)), 0);
  });

  test('a palette is drawn once and read from the file after that', () async {
    final settings = AppMarkSettings(
      custom: IconGradient(const <int>[0x00C6FB, 0x005BEA]),
      useCustom: true,
    );
    final path = await write(settings);
    if (!Platform.isWindows) {
      expect(path, isNull, reason: 'no window here whose icon this is');
      return;
    }

    expect(path, isNotNull);
    final file = File(path!);
    expect(file.existsSync(), isTrue);
    expect(path, contains(settings.custom!.signature));

    final written = file.statSync().modified;
    expect(await write(settings), path);
    expect(file.statSync().modified, written, reason: 'drawn a second time');
  });

  test('marks that look different are written to different files', () async {
    final paths = <String?>{
      await write(const AppMarkSettings(mark: AppIconMark.silhouette)),
      await write(const AppMarkSettings(mark: AppIconMark.legacy)),
      await write(const AppMarkSettings(mark: AppIconMark.fire)),
      await write(const AppMarkSettings(mark: AppIconMark.ice)),
    };
    expect(paths, hasLength(4));
  }, skip: _windowsOnly);

  test('the silhouette is named after the theme it was drawn for', () async {
    const silhouette = AppMarkSettings(mark: AppIconMark.silhouette);

    final light = await icons.write(silhouette, brightness: Brightness.light);
    final dark = await icons.write(silhouette, brightness: Brightness.dark);

    expect(light, contains(Brightness.light.name));
    expect(dark, contains(Brightness.dark.name));
  }, skip: _windowsOnly);

  test('a new look takes away the icons drawn before it', () async {
    final first = await write(const AppMarkSettings(mark: AppIconMark.fire));
    final second = await write(const AppMarkSettings(mark: AppIconMark.ice));

    expect(File(first!).existsSync(), isFalse);
    expect(File(second!).existsSync(), isTrue);
  }, skip: _windowsOnly);
}

final Object? _windowsOnly = Platform.isWindows
    ? null
    : 'no window here whose icon this is';

const List<int> _png = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// The real asset does not decode in this environment.
class _SquareBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    const int edge = 64;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawCircle(
      const ui.Offset(edge / 2, edge / 2),
      edge / 2 - 2,
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );
    final image = await recorder.endRecording().toImage(edge, edge);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return png!;
  }
}
