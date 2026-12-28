// Draws the tray icons into `assets/tray/`: `.ico` for Windows, `.svg` for the
// Linux status notifier.
//
//   dart run tool/generate_tray_icons.dart

import 'dart:io';
import 'dart:typed_data';

const List<int> _sizes = <int>[16, 20, 24, 32, 40, 48];

const int _samples = 4;

const String _grey = '8A8F98';
const String _green = '35C08A';

const double _ringOuter = 0.44;
const double _ringInner = 0.31;
const double _discRadius = 0.40;

void main() {
  _write('assets/tray/disconnected.ico', (size) => _ring(size, _grey));
  _write('assets/tray/connected.ico', (size) => _disc(size, _green));
  _writeSvg(
    'assets/tray/io.verqis.client-tray-disconnected.svg',
    '<circle cx="32" cy="32" r="${(_ringOuter + _ringInner) / 2 * 64}" '
        'fill="none" stroke="#$_grey" '
        'stroke-width="${((_ringOuter - _ringInner) * 64).toStringAsFixed(2)}"/>',
  );
  _writeSvg(
    'assets/tray/io.verqis.client-tray-connected.svg',
    '<circle cx="32" cy="32" r="${_discRadius * 64}" fill="#$_green"/>',
  );
}

void _writeSvg(String path, String shape) {
  File(path).writeAsStringSync(
    '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" '
    'viewBox="0 0 64 64">$shape</svg>\n',
  );
  stdout.writeln(path);
}

typedef Painter = Uint8List Function(int size);

void _write(String path, Painter paint) {
  final images = <int, Uint8List>{
    for (final size in _sizes) size: _icon(size, paint(size)),
  };

  final directory = BytesBuilder()
    ..add(_word(0))
    ..add(_word(1))
    ..add(_word(images.length));

  var offset = 6 + 16 * images.length;
  for (final entry in images.entries) {
    directory
      ..add(<int>[entry.key, entry.key, 0, 0])
      ..add(_word(1))
      ..add(_word(32))
      ..add(_dword(entry.value.length))
      ..add(_dword(offset));
    offset += entry.value.length;
  }
  for (final image in images.values) {
    directory.add(image);
  }

  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(directory.toBytes());
  stdout.writeln('$path — ${_sizes.join(', ')} px');
}

/// A 32-bit DIB, as `LoadImage` reads PNG entries only in some sizes.
Uint8List _icon(int size, Uint8List pixels) {
  final maskStride = ((size + 31) ~/ 32) * 4;
  final header = BytesBuilder()
    ..add(_dword(40))
    ..add(_dword(size))
    ..add(_dword(size * 2))
    ..add(_word(1))
    ..add(_word(32))
    ..add(_dword(0))
    ..add(_dword(pixels.length + maskStride * size))
    ..add(_dword(0))
    ..add(_dword(0))
    ..add(_dword(0))
    ..add(_dword(0));

  return Uint8List.fromList(<int>[
    ...header.toBytes(),
    ...pixels,
    ...List<int>.filled(maskStride * size, 0),
  ]);
}

Uint8List _disc(int size, String colour) =>
    _paint(size, (x, y) => _inDisc(x, y, size, _discRadius), colour);

Uint8List _ring(int size, String colour) => _paint(
  size,
  (x, y) => _inDisc(x, y, size, _ringOuter) && !_inDisc(x, y, size, _ringInner),
  colour,
);

bool _inDisc(double x, double y, int size, double radius) {
  final centre = size / 2;
  final dx = x - centre;
  final dy = y - centre;
  return dx * dx + dy * dy <= (radius * size) * (radius * size);
}

/// Bottom-up BGRA rows, supersampled.
Uint8List _paint(
  int size,
  bool Function(double x, double y) covered,
  String colour,
) {
  final rgb = int.parse(colour, radix: 16);
  final red = rgb >> 16;
  final green = (rgb >> 8) & 0xFF;
  final blue = rgb & 0xFF;
  final pixels = Uint8List(size * size * 4);
  for (var row = 0; row < size; row++) {
    final y = size - 1 - row;
    for (var column = 0; column < size; column++) {
      var hits = 0;
      for (var sy = 0; sy < _samples; sy++) {
        for (var sx = 0; sx < _samples; sx++) {
          final sampleX = column + (sx + 0.5) / _samples;
          final sampleY = y + (sy + 0.5) / _samples;
          if (covered(sampleX, sampleY)) hits++;
        }
      }
      if (hits == 0) continue;
      final alpha = (255 * hits / (_samples * _samples)).round();
      final offset = (row * size + column) * 4;
      pixels[offset] = blue;
      pixels[offset + 1] = green;
      pixels[offset + 2] = red;
      pixels[offset + 3] = alpha;
    }
  }
  return pixels;
}

List<int> _word(int value) => <int>[value & 0xFF, (value >> 8) & 0xFF];

List<int> _dword(int value) => <int>[
  value & 0xFF,
  (value >> 8) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 24) & 0xFF,
];
