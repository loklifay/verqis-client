import 'dart:async';
import 'dart:ui' as ui;

import 'icon_gradient.dart';

/// Small on purpose: a gradient has no detail to lose when stretched.
const int gradientFieldEdge = 128;

/// Eviction disposes, which is safe only because the cached palettes change on
/// a tap, never on a frame, so the least recent is not being drawn.
class GradientFields {
  GradientFields._();

  static final GradientFields instance = GradientFields._();

  static const int _capacity = 48;

  /// Several, so the disposed one is surely no longer drawn.
  static const int _passingDepth = 4;

  final Map<String, ui.Image> _images = <String, ui.Image>{};
  final Map<String, Future<ui.Image>> _pending = <String, Future<ui.Image>>{};
  final List<ui.Image> _passing = <ui.Image>[];

  /// Never builds, so a widget can paint the cached field on its first frame.
  ui.Image? peek(IconGradient gradient) {
    final image = _images.remove(gradient.signature);
    if (image == null) return null;
    return _images[gradient.signature] = image;
  }

  Future<ui.Image> resolve(IconGradient gradient) {
    final cached = peek(gradient);
    if (cached != null) return Future<ui.Image>.value(cached);
    return _pending[gradient.signature] ??= _build(gradient);
  }

  /// For a palette being dragged: kept out of the cache, where per-frame
  /// palettes would evict and dispose images the tiles still paint.
  Future<ui.Image> resolvePassing(IconGradient gradient) async {
    final cached = peek(gradient);
    if (cached != null) return cached;

    final image = await _decode(gradient);
    _passing.add(image);
    while (_passing.length > _passingDepth) {
      _passing.removeAt(0).dispose();
    }
    return image;
  }

  Future<ui.Image> _build(IconGradient gradient) async {
    try {
      final image = await _decode(gradient);
      _images[gradient.signature] = image;
      while (_images.length > _capacity) {
        _images.remove(_images.keys.first)?.dispose();
      }
      return image;
    } finally {
      unawaited(_pending.remove(gradient.signature));
    }
  }

  static Future<ui.Image> _decode(IconGradient gradient) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(
      renderGradientField(gradient, gradientFieldEdge),
    );
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: gradientFieldEdge,
      height: gradientFieldEdge,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final codec = await descriptor.instantiateCodec();
    final frame = await codec.getNextFrame();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return frame.image;
  }
}
