// Shared with `tool/generate_app_icons.dart` so the in-app preview and the
// launcher icon come from the same arithmetic. No `dart:ui`: the tool runs on
// the plain VM. Colours are `0xRRGGBB`.
library;

import 'dart:math';
import 'dart:typed_data';

/// Past five a mesh stops reading as one picture.
const int minPaletteColours = 2;
const int maxPaletteColours = 5;

/// Degrees from the x axis, y growing downwards.
const double _linearAngle = 115;
const double _meshPower = 2.6;

/// Shares of the edge, other counts are spread around a circle.
const Map<int, List<Point<double>>> _meshPoints = <int, List<Point<double>>>{
  2: <Point<double>>[Point<double>(0.18, 0.18), Point<double>(0.82, 0.82)],
  3: <Point<double>>[
    Point<double>(0.50, 0.10),
    Point<double>(0.12, 0.86),
    Point<double>(0.88, 0.86),
  ],
  4: <Point<double>>[
    Point<double>(0.14, 0.14),
    Point<double>(0.86, 0.16),
    Point<double>(0.16, 0.86),
    Point<double>(0.86, 0.86),
  ],
};

const double _meshRing = 0.38;

/// Two colours make a linear ramp, more a mesh, the kind follows from the
/// length so the palette alone is stored.
class IconGradient {
  IconGradient(Iterable<int> colours)
    : colours = List<int>.unmodifiable(
        colours.map((colour) => colour & 0xFFFFFF),
      ) {
    if (this.colours.length < minPaletteColours ||
        this.colours.length > maxPaletteColours) {
      throw ArgumentError.value(
        this.colours.length,
        'colours',
        'a palette carries $minPaletteColours to $maxPaletteColours colours',
      );
    }
  }

  final List<int> colours;

  bool get isRamp => colours.length == 2;

  /// Persisted, and the key of the rendered-field cache.
  String get signature =>
      colours.map((c) => c.toRadixString(16).padLeft(6, '0')).join('-');

  static IconGradient? parse(String signature) {
    final colours = <int>[];
    for (final part in signature.split('-')) {
      final colour = int.tryParse(part, radix: 16);
      if (colour == null || part.length != 6) return null;
      colours.add(colour);
    }
    if (colours.length < minPaletteColours ||
        colours.length > maxPaletteColours) {
      return null;
    }
    return IconGradient(colours);
  }

  @override
  bool operator ==(Object other) =>
      other is IconGradient && other.signature == signature;

  @override
  int get hashCode => signature.hashCode;

  @override
  String toString() => 'IconGradient($signature)';
}

/// Keyed by the name both the resources and the settings use.
final Map<String, IconGradient> iconGradientPresets =
    Map<String, IconGradient>.unmodifiable(<String, IconGradient>{
      'ocean': IconGradient(const <int>[0x00C6FB, 0x005BEA]),
      'sunset': IconGradient(const <int>[0xFF8C42, 0xFF3CAC, 0x7A2FF3]),
      'mint': IconGradient(const <int>[0x5EFCE8, 0x736EFE]),
      'candy': IconGradient(const <int>[0xFF9A9E, 0xFAD0C4, 0xA18CD1]),
      'lime': IconGradient(const <int>[0xB4EC51, 0x429321]),
      'peach': IconGradient(const <int>[0xFFB347, 0xFF7B54, 0xD62976]),
      'grape': IconGradient(const <int>[0x8E2DE2, 0x4A00E0]),
      'fire': IconGradient(const <int>[0xF83600, 0xFE8C00, 0xFFD200]),
      'ice': IconGradient(const <int>[0xA1C4FD, 0xC2E9FB]),
      'neon': IconGradient(const <int>[0x00F5A0, 0x00D9F5, 0x7B2FF7]),
      'berry': IconGradient(const <int>[0xFF0F7B, 0xF89B29]),
      'cosmic': IconGradient(const <int>[0x5B2C8D, 0x302B63, 0x24243E]),
      'spring': IconGradient(const <int>[0xA8FF78, 0x78FFD6]),
      'gold': IconGradient(const <int>[0xFFD700, 0xFFA500, 0xFF6347]),
      'aurora': IconGradient(const <int>[
        0x00DBDE,
        0x4FACFE,
        0xB721FF,
        0xFC00FF,
      ]),
      'bordeaux': IconGradient(const <int>[0xC31432, 0x7A0E2E, 0x240B36]),
      'mono': IconGradient(const <int>[0xB0BEC5, 0x37474F]),
    });

/// Opaque RGBA rows from the top, the caller multiplies in the silhouette.
Uint8List renderGradientField(IconGradient gradient, int edge) {
  final colours = <_Oklab>[
    for (final colour in gradient.colours) _toOklab(colour),
  ];
  final pixels = Uint8List(edge * edge * 4);
  final field = gradient.isRamp
      ? _ramp(colours, edge)
      : _mesh(colours, edge, _meshLayout(colours.length));

  for (var index = 0; index < edge * edge; index++) {
    final rgb = _toRgb(field[index]);
    pixels[index * 4] = (rgb >> 16) & 0xFF;
    pixels[index * 4 + 1] = (rgb >> 8) & 0xFF;
    pixels[index * 4 + 2] = rgb & 0xFF;
    pixels[index * 4 + 3] = 0xFF;
  }
  return pixels;
}

/// [colour] is the first stop, unclamped.
/// The ramp runs away from mid lightness so a dark colour does not go black.
List<int> derivedPalette(int colour, int count) {
  final lch = _toLch(colour);
  final direction = lch.lightness > 0.5 ? -1.0 : 1.0;
  final step = count - 1;
  return <int>[
    for (var index = 0; index < count; index++)
      _fromLch(
        _Lch(
          lch.lightness + direction * 0.26 * index / step,
          lch.chroma * (1 + 0.22 * index / step),
          lch.hue + direction * 0.62 * index / step,
        ),
      ),
  ];
}

String formatHexColour(int colour) =>
    '#${(colour & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// Accepts three or six digits with an optional hash, null otherwise.
int? parseHexColour(String input) {
  final digits = input.trim().replaceFirst('#', '');
  if (!RegExp(r'^[0-9A-Fa-f]+$').hasMatch(digits)) return null;
  if (digits.length == 3) {
    return int.parse(
      digits.split('').map((digit) => '$digit$digit').join(),
      radix: 16,
    );
  }
  return digits.length == 6 ? int.parse(digits, radix: 16) : null;
}

/// Colour-wheel schemes darkening along the stops.
/// Picked in HSV, which cannot leave the gamut.
List<int> randomPalette(Random random, int count) {
  final base = random.nextDouble();
  final neighbour = 0.05 + random.nextDouble() * 0.07;
  final offsets = switch (random.nextInt(4)) {
    0 => <double>[
      for (var index = 0; index < count; index++) index * neighbour,
    ],
    1 => <double>[for (var index = 0; index < count; index++) index / 3],
    2 => const <double>[0, 0.5, 0.08, 0.58, 0.42],
    _ => const <double>[0, 0.42, 0.58, 0.15, 0.5],
  };

  return <int>[
    for (var index = 0; index < count; index++)
      _fromHsv(
        base + offsets[index],
        0.62 + random.nextDouble() * 0.33,
        (0.95 -
                0.22 * index / max(1, count - 1) +
                (random.nextDouble() - 0.5) * 0.1)
            .clamp(0.45, 1.0),
      ),
  ];
}

List<Point<double>> _meshLayout(int count) =>
    _meshPoints[count] ??
    <Point<double>>[
      for (var index = 0; index < count; index++)
        Point<double>(
          0.5 + _meshRing * cos(2 * pi * index / count - pi / 2),
          0.5 + _meshRing * sin(2 * pi * index / count - pi / 2),
        ),
    ];

/// Divided by the square's width along the direction, so both ends are reached
/// at any angle.
List<_Oklab> _ramp(List<_Oklab> colours, int edge) {
  final radians = _linearAngle * pi / 180;
  final dx = cos(radians);
  final dy = sin(radians);
  final span = 2 * (dx.abs() + dy.abs()) * 0.5;
  final steps = colours.length - 1;

  return <_Oklab>[
    for (var y = 0; y < edge; y++)
      for (var x = 0; x < edge; x++)
        () {
          final u = (x + 0.5) / edge;
          final v = (y + 0.5) / edge;
          final position =
              (((u - 0.5) * dx + (v - 0.5) * dy) / span + 0.5).clamp(0.0, 1.0) *
              steps;
          final low = position.floor().clamp(0, steps - 1);
          return _lerp(colours[low], colours[low + 1], position - low);
        }(),
  ];
}

/// Shepard's inverse-distance weighting.
List<_Oklab> _mesh(List<_Oklab> colours, int edge, List<Point<double>> points) {
  return <_Oklab>[
    for (var y = 0; y < edge; y++)
      for (var x = 0; x < edge; x++)
        () {
          final u = (x + 0.5) / edge;
          final v = (y + 0.5) / edge;
          var lightness = 0.0;
          var green = 0.0;
          var blue = 0.0;
          var total = 0.0;
          for (var index = 0; index < colours.length; index++) {
            final du = u - points[index].x;
            final dv = v - points[index].y;
            final weight = pow(
              du * du + dv * dv + 1e-6,
              -_meshPower / 2,
            ).toDouble();
            lightness += weight * colours[index].lightness;
            green += weight * colours[index].green;
            blue += weight * colours[index].blue;
            total += weight;
          }
          return _Oklab(lightness / total, green / total, blue / total);
        }(),
  ];
}

_Oklab _lerp(_Oklab from, _Oklab to, double t) => _Oklab(
  from.lightness + (to.lightness - from.lightness) * t,
  from.green + (to.green - from.green) * t,
  from.blue + (to.blue - from.blue) * t,
);

/// Mixing in sRGB would pass through a grey between two saturated colours.
class _Oklab {
  const _Oklab(this.lightness, this.green, this.blue);

  final double lightness;
  final double green;
  final double blue;
}

class _Lch {
  const _Lch(this.lightness, this.chroma, this.hue);

  final double lightness;
  final double chroma;
  final double hue;
}

_Oklab _toOklab(int colour) {
  final r = _toLinear(((colour >> 16) & 0xFF) / 255);
  final g = _toLinear(((colour >> 8) & 0xFF) / 255);
  final b = _toLinear((colour & 0xFF) / 255);

  final long = _cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  final medium = _cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  final short = _cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);

  return _Oklab(
    0.2104542553 * long + 0.7936177850 * medium - 0.0040720468 * short,
    1.9779984951 * long - 2.4285922050 * medium + 0.4505937099 * short,
    0.0259040371 * long + 0.7827717662 * medium - 0.8086757660 * short,
  );
}

int _toRgb(_Oklab colour) {
  final long =
      colour.lightness +
      0.3963377774 * colour.green +
      0.2158037573 * colour.blue;
  final medium =
      colour.lightness -
      0.1055613458 * colour.green -
      0.0638541728 * colour.blue;
  final short =
      colour.lightness -
      0.0894841775 * colour.green -
      1.2914855480 * colour.blue;

  final l = long * long * long;
  final m = medium * medium * medium;
  final s = short * short * short;

  return _channel(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s) <<
          16 |
      _channel(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s) << 8 |
      _channel(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s);
}

_Lch _toLch(int colour) {
  final lab = _toOklab(colour);
  return _Lch(
    lab.lightness,
    sqrt(lab.green * lab.green + lab.blue * lab.blue),
    atan2(lab.blue, lab.green),
  );
}

int _fromLch(_Lch colour) => _toRgb(
  _Oklab(
    colour.lightness,
    colour.chroma * cos(colour.hue),
    colour.chroma * sin(colour.hue),
  ),
);

/// [hue] is in turns, not degrees.
int _fromHsv(double hue, double saturation, double value) {
  final sector = (hue % 1.0) * 6;
  final index = sector.floor();
  final fraction = sector - index;
  final down = value * (1 - saturation);
  final falling = value * (1 - saturation * fraction);
  final rising = value * (1 - saturation * (1 - fraction));

  final (red, green, blue) = switch (index % 6) {
    0 => (value, rising, down),
    1 => (falling, value, down),
    2 => (down, value, rising),
    3 => (down, falling, value),
    4 => (rising, down, value),
    _ => (value, down, falling),
  };
  return _byte(red) << 16 | _byte(green) << 8 | _byte(blue);
}

int _byte(double channel) => (channel.clamp(0.0, 1.0) * 255).round();

double _toLinear(double channel) => channel <= 0.04045
    ? channel / 12.92
    : pow((channel + 0.055) / 1.055, 2.4).toDouble();

int _channel(double linear) {
  final encoded = linear <= 0.0031308
      ? linear * 12.92
      : 1.055 * pow(linear, 1 / 2.4) - 0.055;
  return (encoded.clamp(0.0, 1.0) * 255).round();
}

/// Clamped at zero, as the reference implementation does.
double _cbrt(double value) => value <= 0 ? 0 : pow(value, 1 / 3).toDouble();
