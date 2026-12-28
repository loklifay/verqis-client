// Derives every platform's icons from `tool/app_glyph.png` (the mark in
// colour) and `tool/app_mark.png` (the same mark as coverage alone).
//
//   dart run tool/generate_app_icons.dart

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:verqis_client/app/theme/app_icon.dart';
import 'package:verqis_client/app/theme/icon_gradient.dart';
import 'package:image/image.dart';

const String _glyphMaster = 'tool/app_glyph.png';
const String _markMaster = 'tool/app_mark.png';

const int _tileBackdrop = 0x171720;
const double _markOnTile = 0.76;
const double _tileOnCanvas = 0.89;
const double _tileCorner = 0.272;
const double _haloRadius = 0.05;
const double _haloOpacity = 0.55;

/// Apple's corner is closely approximated by a superellipse of this degree.
const int _cornerDegree = 5;

const int _samples = 4;

const String _windowsIcon = 'windows/runner/resources/app_icon.ico';

/// The format caps an entry at 256 px, the most the taskbar and Alt-Tab draw.
const List<int> _icoSizes = <int>[16, 24, 32, 48, 64, 128, 256];

const double _shapedOnCanvas = 0.94;

const String _androidResources = 'android/app/src/main/res';
const String _macIcons = 'macos/Runner/Assets.xcassets/AppIcon.appiconset';
const String _iosIcons = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
const String _linuxIcons = 'linux/runner/resources/icons/hicolor';
const String _linuxApplicationId = 'io.verqis.client';

/// Large enough for one sample per dot at 300 %.
const String _installerLogo = 'windows/installer/ba/resources/logo.png';
const int _installerLogoEdge = 256;

const Map<String, double> _densities = <String, double>{
  'mdpi': 1,
  'hdpi': 1.5,
  'xhdpi': 2,
  'xxhdpi': 3,
  'xxxhdpi': 4,
};

/// A TV launcher masks nothing and writes no label, so the backdrop fills it.
const String _tvBanner =
    'android/app/src/main/res/drawable-xhdpi/tv_banner.png';
const int _tvBannerWidth = 320;
const int _tvBannerHeight = 180;

const int _adaptiveLayer = 108;
const int _safeZone = 72;

/// The system clips it into a circle.
const int _notificationIcon = 24;
const int _notificationGlyph = 22;

const String _markColourKey = 'io.verqis.client.markColor';

const String _brandMark = 'assets/brand/mark.webp';

/// In one frame with [_brandMark], so the two swap without the row moving.
const String _brandGlyph = 'assets/brand/glyph.webp';
const int _brandMarkEdge = 256;

/// macOS masks nothing, so the icon draws Apple's grid itself.
const int _macCanvas = 1024;
const int _macContent = 824;
const double _macCorner = 185.4;

const List<int> _macSizes = <int>[16, 32, 64, 128, 256, 512, 1024];

const Map<String, int> _iosSizes = <String, int>{
  'Icon-App-20x20@1x': 20,
  'Icon-App-20x20@2x': 40,
  'Icon-App-20x20@3x': 60,
  'Icon-App-29x29@1x': 29,
  'Icon-App-29x29@2x': 58,
  'Icon-App-29x29@3x': 87,
  'Icon-App-40x40@1x': 40,
  'Icon-App-40x40@2x': 80,
  'Icon-App-40x40@3x': 120,
  'Icon-App-60x60@2x': 120,
  'Icon-App-60x60@3x': 180,
  'Icon-App-76x76@1x': 76,
  'Icon-App-76x76@2x': 152,
  'Icon-App-83.5x83.5@2x': 167,
  'Icon-App-1024x1024@1x': 1024,
};

const List<int> _linuxSizes = <int>[16, 24, 32, 48, 64, 128, 256, 512];

/// Everything between the two markers is rewritten.
const String _aliasesBegin = '<!-- BEGIN launcher aliases -->';
const String _aliasesEnd = '<!-- END launcher aliases -->';
const String _manifest = 'android/app/src/main/AndroidManifest.xml';

void main() {
  final glyph = _read(_glyphMaster);
  final mark = _read(_markMaster);
  if (glyph == null || mark == null) {
    exitCode = 1;
    return;
  }
  if (glyph.width != mark.width || glyph.height != mark.height) {
    stderr.writeln(
      '$_markMaster: ${mark.width}x${mark.height} against '
      '${glyph.width}x${glyph.height} — the masters share one canvas',
    );
    exitCode = 1;
    return;
  }

  final frame = _bounds(mark, 1);
  final colour = _squareCrop(glyph, frame);
  final coverage = _squareCrop(mark, frame);

  final edge = (colour.width / _markOnTile).round();

  final foregrounds = <String, Image>{
    for (final MapEntry(key: name, value: hex) in _inks.entries)
      name: _inked(coverage, hex),
    AppIconMark.legacy.name: colour,
    for (final mark in AppIconMark.values)
      if (mark.gradient case final IconGradient gradient)
        mark.name: _painted(coverage, gradient),
  };

  final installed =
      foregrounds[launcherForeground(
        defaultAppIconMark,
        defaultAppIconBackdrop,
      )];
  if (installed == null) {
    stderr.writeln('no foreground for ${defaultAppIconMark.name}');
    exitCode = 1;
    return;
  }

  final tinted = _centred(
    _resize(coverage, (edge * _markOnTile).round()),
    edge,
  );
  final haloed = _haloed(installed, edge);
  final tile = _tiled(haloed, _tileBackdrop);
  final flattened = _flatten(tile, _colour(_tileBackdrop));
  final onCanvas = _centred(tile, (edge / _tileOnCanvas).round());

  _windows(installed);
  _android(foregrounds, tinted, coverage, edge, {
    for (final mark in AppIconMark.values)
      if (mark != AppIconMark.silhouette)
        if (foregrounds[mark.name] case final Image painted)
          mark: _meanColour(painted),
  });
  _tv(haloed);
  _apple(flattened);
  _linux(onCanvas);
  _installer(installed);
  _brand(coverage, colour);
  _readme(foregrounds);
}

const Map<String, int> _inks = <String, int>{
  'white': 0xFFFFFF,
  'black': 0x000000,
};

Image _inked(Image coverage, int hex) {
  final ink = _colour(hex);
  final inked = coverage.clone();
  for (final pixel in inked) {
    pixel
      ..r = ink.r
      ..g = ink.g
      ..b = ink.b;
  }
  return inked;
}

Image _painted(Image coverage, IconGradient gradient) {
  final field = renderGradientField(gradient, coverage.width);
  final painted = coverage.clone();
  for (final pixel in painted) {
    final base = (pixel.y * painted.width + pixel.x) * 4;
    pixel
      ..r = field[base]
      ..g = field[base + 1]
      ..b = field[base + 2];
  }
  return painted;
}

Image? _read(String path) {
  final decoded = decodePng(File(path).readAsBytesSync());
  if (decoded == null) {
    stderr.writeln('$path: not a PNG the decoder understands');
  }
  return decoded;
}

void _brand(Image coverage, Image colour) {
  for (final MapEntry(key: path, value: mark) in <String, Image>{
    _brandMark: coverage,
    _brandGlyph: colour,
  }.entries) {
    _writeImage(
      path,
      _centred(
        _resize(mark, (_brandMarkEdge * brandMarkArtworkShare).round()),
        _brandMarkEdge,
      ),
    );
  }
}

void _installer(Image mark) {
  _writeImage(_installerLogo, _resize(mark, _installerLogoEdge));
}

void _windows(Image mark) {
  final shaped = _centred(mark, (mark.width / _shapedOnCanvas).round());
  final frames = <Image>[for (final size in _icoSizes) _resize(shaped, size)];
  File(_windowsIcon)
    ..createSync(recursive: true)
    ..writeAsBytesSync(IcoEncoder().encodeImages(frames));
  stdout.writeln('$_windowsIcon — ${_icoSizes.join(', ')} px');
}

void _android(
  Map<String, Image> foregrounds,
  Image tinted,
  Image glyph,
  int edge,
  Map<AppIconMark, int> markColours,
) {
  final haloed = <String, Image>{
    for (final MapEntry(key: name, value: mark) in foregrounds.entries)
      name: _haloed(mark, edge),
  };

  final layers = <String>{};
  for (final MapEntry(key: density, value: scale) in _densities.entries) {
    final mipmap = '$_androidResources/mipmap-$density';
    final layer = (_adaptiveLayer * scale).round();
    final safeZone = (_safeZone * scale).round();

    for (final MapEntry(key: name, value: mark) in haloed.entries) {
      final path = '$mipmap/ic_launcher_${name}_foreground.webp';
      _writeImage(path, _centred(_resize(mark, safeZone), layer));
      layers.add(path);
    }

    // The system tints the monochrome layer, so one serves every mark.
    final monochrome = '$mipmap/ic_launcher_monochrome.webp';
    _writeImage(monochrome, _centred(_resize(tinted, safeZone), layer));
    layers.add(monochrome);

    _writeImage(
      '$_androidResources/drawable-$density/ic_notification.png',
      _centred(
        _resize(glyph, (_notificationGlyph * scale).round()),
        (_notificationIcon * scale).round(),
      ),
    );
  }

  _clearLaunchers(keep: layers);
  _writeAdaptiveIcons();
  _writeBackdrops();
  _writeManifestAliases(markColours);
}

void _tv(Image haloed) {
  final banner = Image(
    width: _tvBannerWidth,
    height: _tvBannerHeight,
    numChannels: 3,
  );
  fill(banner, color: _colour(defaultAppIconBackdrop.tile));
  final mark = _resize(haloed, _tvBannerHeight);
  _writeImage(
    _tvBanner,
    compositeImage(
      banner,
      mark,
      dstX: (_tvBannerWidth - mark.width) ~/ 2,
      dstY: (_tvBannerHeight - mark.height) ~/ 2,
    ),
  );
}

/// Runs after the writing. No build complains about a stale foreground.
void _clearLaunchers({required Set<String> keep}) {
  for (final density in <String>['anydpi-v26', ..._densities.keys]) {
    final directory = Directory('$_androidResources/mipmap-$density');
    if (!directory.existsSync()) continue;
    for (final entry in directory.listSync().whereType<File>()) {
      final name = entry.uri.pathSegments.last;
      if (name.startsWith('ic_launcher') &&
          !keep.contains('${directory.path}/$name')) {
        entry.deleteSync();
      }
    }
  }
}

void _writeAdaptiveIcons() {
  var written = 0;
  for (final mark in AppIconMark.values) {
    for (final backdrop in AppIconBackdrop.values) {
      final path =
          '$_androidResources/mipmap-anydpi/'
          '${launcherIcon(mark, backdrop)}.xml';
      File(path)
        ..createSync(recursive: true)
        ..writeAsStringSync('''
<?xml version="1.0" encoding="utf-8"?>
<!-- Generated by tool/generate_app_icons.dart -->
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background_${backdrop.name}"/>
    <foreground android:drawable="@mipmap/ic_launcher_${launcherForeground(mark, backdrop)}_foreground"/>
    <monochrome android:drawable="@mipmap/ic_launcher_monochrome"/>
</adaptive-icon>
''');
      written++;
    }
  }
  stdout.writeln('$_androidResources/mipmap-anydpi — $written icons');
}

int _meanColour(Image mark) {
  var red = 0.0, green = 0.0, blue = 0.0, weight = 0.0;
  for (final pixel in mark) {
    final alpha = pixel.aNormalized.toDouble();
    red += pixel.r * alpha;
    green += pixel.g * alpha;
    blue += pixel.b * alpha;
    weight += alpha;
  }
  if (weight == 0) return 0;
  int channel(double sum) => (sum / weight).round().clamp(0, 255);
  return channel(red) << 16 | channel(green) << 8 | channel(blue);
}

/// Everything outside the markers is left as found.
void _writeManifestAliases(Map<AppIconMark, int> markColours) {
  final manifest = File(_manifest);
  final source = manifest.readAsStringSync();
  final begin = source.indexOf(_aliasesBegin);
  final end = source.indexOf(_aliasesEnd);
  if (begin < 0 || end < begin) {
    stderr.writeln(
      '$_manifest: no $_aliasesBegin … $_aliasesEnd to write into',
    );
    exitCode = 1;
    return;
  }

  final aliases = <String>[
    for (final mark in AppIconMark.values)
      for (final backdrop in AppIconBackdrop.values)
        '''
        <activity-alias
            android:name="io.verqis.client.${launcherAlias(mark, backdrop)}"
            android:targetActivity="io.verqis.client.MainActivity"
            android:exported="true"
            android:enabled="${mark == defaultAppIconMark && backdrop == defaultAppIconBackdrop}"
            android:icon="@mipmap/${launcherIcon(mark, backdrop)}">
            <intent-filter>
                <action android:name="android.intent.action.MAIN"/>
                <category android:name="android.intent.category.LAUNCHER"/>
            </intent-filter>${switch (markColours[mark]) {
          final int colour => '''

            <meta-data
                android:name="$_markColourKey"
                android:value="${formatHexColour(colour)}"/>''',
          null => '',
        }}
        </activity-alias>''',
  ];

  final written = _withApplicationIcon(
    '${source.substring(0, begin + _aliasesBegin.length)}\n'
    '${aliases.join('\n\n')}\n\n        '
    '${source.substring(end)}',
  );
  if (written == null) return;

  manifest.writeAsStringSync(written);
  stdout.writeln(
    '$_manifest — ${aliases.length} aliases on '
    '${launcherIcon(defaultAppIconMark, defaultAppIconBackdrop)}',
  );
}

String? _withApplicationIcon(String manifest) {
  final tag = RegExp(r'<application[^>]*>').firstMatch(manifest);
  if (tag == null ||
      !manifest.substring(tag.start, tag.end).contains('android:icon="')) {
    stderr.writeln('$_manifest: no <application> with an android:icon');
    exitCode = 1;
    return null;
  }
  final icon = launcherIcon(defaultAppIconMark, defaultAppIconBackdrop);
  return manifest.substring(0, tag.start) +
      manifest
          .substring(tag.start, tag.end)
          .replaceFirst(
            RegExp(r'android:icon="[^"]*"'),
            'android:icon="@mipmap/$icon"',
          ) +
      manifest.substring(tag.end);
}

void _apple(Image flattened) {
  for (final size in _macSizes) {
    final content = (size * _macContent / _macCanvas).round();
    _writeImage(
      '$_macIcons/app_icon_$size.png',
      _centred(
        _rounded(_resize(flattened, content), _macCorner / _macContent),
        size,
      ),
    );
  }

  // The App Store rejects an alpha channel, and iOS rounds the corners itself.
  for (final MapEntry(key: name, value: size) in _iosSizes.entries) {
    _writeImage('$_iosIcons/$name.png', _resize(flattened, size));
  }
}

void _linux(Image onCanvas) {
  for (final size in _linuxSizes) {
    _writeImage(
      '$_linuxIcons/${size}x$size/apps/$_linuxApplicationId.png',
      _resize(onCanvas, size),
    );
  }
}

/// Blurred at a small size and enlarged, as full size costs minutes.
Image _haloed(Image mark, int edge) {
  const int blurred = 320;
  final centred = _centred(_resize(mark, (edge * _markOnTile).round()), edge);
  final halo = _unpremultiply(
    gaussianBlur(
      _premultiply(_resize(centred, blurred)),
      radius: (blurred * _haloRadius).round(),
    ),
  );
  for (final pixel in halo) {
    pixel.a = pixel.a * _haloOpacity;
  }
  return compositeImage(_resize(halo, edge), centred);
}

void _readme(Map<String, Image> foregrounds) {
  for (final ink in _inks.keys) {
    final mark = foregrounds[ink];
    if (mark == null) continue;
    _writeImage('.github/logo-$ink.png', _resize(mark, 256));
  }
}

Image _tiled(Image haloed, int backdrop) {
  final square = Image(
    width: haloed.width,
    height: haloed.height,
    numChannels: 4,
  );
  fill(square, color: _colour(backdrop));
  return compositeImage(_rounded(square, _tileCorner), haloed);
}

({int left, int top, int right, int bottom}) _bounds(Image image, int opacity) {
  var left = image.width;
  var top = image.height;
  var right = 0;
  var bottom = 0;
  for (final pixel in image) {
    if (pixel.a < opacity) continue;
    left = min(left, pixel.x);
    top = min(top, pixel.y);
    right = max(right, pixel.x);
    bottom = max(bottom, pixel.y);
  }
  return (left: left, top: top, right: right, bottom: bottom);
}

Image _squareCrop(
  Image image,
  ({int left, int top, int right, int bottom}) bounds,
) {
  final edge = max(
    bounds.right - bounds.left + 1,
    bounds.bottom - bounds.top + 1,
  );
  return copyCrop(
    image,
    x: (bounds.left + bounds.right + 1 - edge) ~/ 2,
    y: (bounds.top + bounds.bottom + 1 - edge) ~/ 2,
    width: edge,
    height: edge,
  );
}

Color _colour(int hex) =>
    ColorRgb8((hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF);

Image _flatten(Image tile, Color backdrop) {
  final flattened = Image(
    width: tile.width,
    height: tile.height,
    numChannels: 3,
  );
  fill(flattened, color: backdrop);
  return compositeImage(flattened, tile);
}

Image _rounded(Image tile, double corner) {
  final shaped = tile.convert(numChannels: 4);
  final radius = shaped.width * corner;
  for (final pixel in shaped) {
    var hits = 0;
    for (var sampleY = 0; sampleY < _samples; sampleY++) {
      for (var sampleX = 0; sampleX < _samples; sampleX++) {
        final inside = _inCorner(
          pixel.x + (sampleX + 0.5) / _samples,
          pixel.y + (sampleY + 0.5) / _samples,
          shaped.width,
          radius,
        );
        if (inside) hits++;
      }
    }
    pixel.a = pixel.a * hits / (_samples * _samples);
  }
  return shaped;
}

bool _inCorner(double x, double y, int side, double radius) {
  final cornerX = max(radius - x, x - (side - radius));
  final cornerY = max(radius - y, y - (side - radius));
  if (cornerX <= 0 || cornerY <= 0) return true;
  return pow(cornerX / radius, _cornerDegree) +
          pow(cornerY / radius, _cornerDegree) <=
      1;
}

Image _centred(Image artwork, int canvas) => compositeImage(
  Image(width: canvas, height: canvas, numChannels: 4),
  artwork,
  dstX: (canvas - artwork.width) ~/ 2,
  dstY: (canvas - artwork.height) ~/ 2,
);

/// Averaged straight, the black of transparent pixels bleeds into the edge.
Image _premultiply(Image artwork) {
  for (final pixel in artwork) {
    final alpha = pixel.a / 255;
    pixel
      ..r = pixel.r * alpha
      ..g = pixel.g * alpha
      ..b = pixel.b * alpha;
  }
  return artwork;
}

Image _unpremultiply(Image artwork) {
  for (final pixel in artwork) {
    if (pixel.a == 0) continue;
    final alpha = pixel.a / 255;
    pixel
      ..r = pixel.r / alpha
      ..g = pixel.g / alpha
      ..b = pixel.b / alpha;
  }
  return artwork;
}

/// Returns early at the same size, as premultiplication is lossy.
Image _resize(Image artwork, int edge) {
  if (edge == artwork.width) return artwork.clone();

  final resized = copyResize(
    _premultiply(artwork.clone()),
    width: edge,
    height: edge,
    interpolation: edge < artwork.width
        ? Interpolation.average
        : Interpolation.cubic,
  );
  return _unpremultiply(resized);
}

void _writeImage(String path, Image image) {
  final file = File(path);
  final webp = path.endsWith('.webp');
  final Uint8List encoded = webp ? encodeWebP(image) : encodePng(image);
  if (_samePixels(file, encoded, webp ? decodeWebP : decodePng)) {
    stdout.writeln('$path — ${image.width}x${image.height}, unchanged');
    return;
  }
  file
    ..createSync(recursive: true)
    ..writeAsBytesSync(encoded);
  stdout.writeln('$path — ${image.width}x${image.height}');
}

/// An `image` bump changes PNG bytes alone.
bool _samePixels(
  File file,
  Uint8List encoded,
  Image? Function(Uint8List) decode,
) {
  if (!file.existsSync()) return false;
  final existing = decode(file.readAsBytesSync());
  final written = decode(encoded);
  if (existing == null ||
      written == null ||
      existing.width != written.width ||
      existing.height != written.height) {
    return false;
  }
  final want = _rgba(written);
  final have = _rgba(existing);
  if (want.length != have.length) return false;
  for (var i = 0; i < want.length; i++) {
    if (want[i] != have[i]) return false;
  }
  return true;
}

Uint8List _rgba(Image image) => image
    .convert(format: Format.uint8, numChannels: 4)
    .getBytes(order: ChannelOrder.rgba);

void _writeBackdrops() {
  final colours = <String>[
    for (final backdrop in AppIconBackdrop.values)
      '    <color name="ic_launcher_background_${backdrop.name}">'
          '#${backdrop.tile.toRadixString(16).padLeft(6, '0')}'
          '</color>',
  ];
  const path = '$_androidResources/values/ic_launcher_background.xml';
  File(path).writeAsStringSync('''
<?xml version="1.0" encoding="utf-8"?>
<!-- Generated by tool/generate_app_icons.dart -->
<resources>
${colours.join('\n')}
</resources>
''');
  stdout.writeln('$path — ${colours.length} colours');
}
