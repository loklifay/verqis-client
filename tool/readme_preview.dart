// The README preview: a dark desktop window and a phone in the page's theme,
// one image per GitHub theme, from the screens `test/readme_preview.dart`
// renders.
//
//   flutter test test/readme_preview.dart --update-goldens
//   dart run tool/readme_preview.dart

import 'dart:io';
import 'dart:math';

import 'package:image/image.dart';

import 'script_support.dart';

const String _shots = 'build/readme';
const int _width = 2400;
const int _height = 1500;

final class _Theme {
  const _Theme(this.name, this.frame, this.edge, this.shadow);

  final String name;

  final int frame;

  final int edge;

  final int shadow;
}

const List<_Theme> _themes = <_Theme>[
  _Theme('dark', 0x2A2A33, 0x3A3A45, 150),
  _Theme('light', 0x101014, 0xD8D8DE, 70),
];

void main() {
  for (final theme in _themes) {
    final desktop = _read('$_shots/desktop.png');
    final phone = _read('$_shots/phone-${theme.name}.png');
    final canvas = Image(width: _width, height: _height, numChannels: 4);

    final windowWidth = 1800;
    final windowHeight = (desktop.height * windowWidth / desktop.width).round();
    final window = _framed(
      copyResize(
        desktop,
        width: windowWidth,
        interpolation: Interpolation.cubic,
      ),
      border: 6,
      radius: 30,
      frame: _themes.first.frame,
      edge: theme.edge,
    );
    _place(canvas, window, x: 30, y: 60, shadow: theme.shadow);

    final phoneHeight = 1280;
    final screen = copyResize(
      phone,
      height: phoneHeight,
      interpolation: Interpolation.cubic,
    );
    final handset = _framed(
      screen,
      border: 22,
      radius: 86,
      frame: theme.frame,
      edge: theme.edge,
    );
    _place(
      canvas,
      handset,
      x: _width - handset.width - 40,
      y: _height - handset.height - 60,
      shadow: theme.shadow,
    );

    final path = '.github/preview-${theme.name}.webp';
    File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(encodeWebP(canvas));
    stdout.writeln(
      '$path — ${canvas.width}x${canvas.height}, window ${windowWidth}x$windowHeight',
    );
  }
}

Image _read(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    fail(
      'No $path: run flutter test test/readme_preview.dart --update-goldens.',
    );
  }
  final image = decodePng(file.readAsBytesSync());
  if (image == null) fail('$path is not a PNG.');
  return image.convert(numChannels: 4);
}

Image _framed(
  Image inner, {
  required int border,
  required int radius,
  required int frame,
  required int edge,
}) {
  final width = inner.width + border * 2;
  final height = inner.height + border * 2;
  final out = Image(width: width, height: height, numChannels: 4);
  final innerRadius = max(radius - border, 0);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final outer = _coverage(x, y, width, height, radius.toDouble());
      if (outer == 0) continue;
      final rim =
          outer - _coverage(x - 2, y - 2, width - 4, height - 4, radius - 2.0);
      final ix = x - border;
      final iy = y - border;
      final inside = _coverage(
        ix,
        iy,
        inner.width,
        inner.height,
        innerRadius.toDouble(),
      );
      int r;
      int g;
      int b;
      if (inside > 0) {
        final p = inner.getPixel(ix, iy);
        r = _mix(_channel(frame, 16), p.r.toInt(), inside);
        g = _mix(_channel(frame, 8), p.g.toInt(), inside);
        b = _mix(_channel(frame, 0), p.b.toInt(), inside);
      } else {
        r = _channel(frame, 16);
        g = _channel(frame, 8);
        b = _channel(frame, 0);
      }
      if (rim > 0) {
        r = _mix(r, _channel(edge, 16), rim);
        g = _mix(g, _channel(edge, 8), rim);
        b = _mix(b, _channel(edge, 0), rim);
      }
      out.setPixelRgba(x, y, r, g, b, (outer * 255).round());
    }
  }
  return out;
}

void _place(
  Image canvas,
  Image image, {
  required int x,
  required int y,
  required int shadow,
}) {
  const scale = 8;
  const spread = 40;
  final small = Image(
    width: (image.width + spread * 2) ~/ scale,
    height: (image.height + spread * 2) ~/ scale,
    numChannels: 4,
  );
  for (var sy = 0; sy < small.height; sy++) {
    for (var sx = 0; sx < small.width; sx++) {
      final ix = sx * scale - spread;
      final iy = sy * scale - spread;
      final a = ix >= 0 && iy >= 0 && ix < image.width && iy < image.height
          ? image.getPixel(ix, iy).a.toInt()
          : 0;
      small.setPixelRgba(sx, sy, 0, 0, 0, a * shadow ~/ 255);
    }
  }
  final blurred = copyResize(
    gaussianBlur(small, radius: 5),
    width: image.width + spread * 2,
    height: image.height + spread * 2,
    interpolation: Interpolation.linear,
  );
  compositeImage(canvas, blurred, dstX: x - spread, dstY: y - spread + 24);
  compositeImage(canvas, image, dstX: x, dstY: y);
}

double _coverage(int x, int y, int width, int height, double radius) {
  if (x < 0 || y < 0 || x >= width || y >= height) return 0;
  final cx = x + 0.5;
  final cy = y + 0.5;
  final dx = cx < radius
      ? radius - cx
      : cx > width - radius
      ? cx - (width - radius)
      : 0.0;
  final dy = cy < radius
      ? radius - cy
      : cy > height - radius
      ? cy - (height - radius)
      : 0.0;
  if (dx == 0 || dy == 0) return 1;
  return (radius + 0.5 - sqrt(dx * dx + dy * dy)).clamp(0.0, 1.0);
}

int _channel(int rgb, int shift) => (rgb >> shift) & 0xFF;

int _mix(int from, int to, double amount) =>
    (from + (to - from) * amount).round();
