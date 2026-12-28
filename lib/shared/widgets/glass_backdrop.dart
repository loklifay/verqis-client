import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/glass_copies.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../app/theme/wallpaper_providers.dart';
import '../../core/logging/app_logger.dart';
import '../../data/wallpaper/wallpaper_picture.dart';
import '../../domain/settings/glass_look.dart';
import 'app_surface.dart';
import 'wallpaper_backdrop.dart';

const AppLogger _logger = AppLogger('appearance');

/// The wallpaper or the blobs under a glass screen, and the same blurred once.
/// A pane that stays put cuts its piece out of that copy. Every screen stands
/// in one so the tree keeps its shape whatever [backdrop] is.
class GlassBackdropScope extends ConsumerStatefulWidget {
  const GlassBackdropScope({required this.child, this.backdrop, super.key});

  final Widget child;

  /// Drawn behind [child]. Nothing when null.
  final Widget? backdrop;

  /// Null outside a glass screen or before the copy is ready.
  static GlassBackdropSample? sampleOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassBackdropScope>()?.sample;

  @override
  ConsumerState<GlassBackdropScope> createState() => _GlassBackdropScopeState();
}

/// Panes side by side that share one backdrop: each screen draws the whole
/// [size] and shows the piece at [offset], so no seam runs between them.
/// Holds for a screen that fills its pane.
class BackdropSpan extends InheritedWidget {
  const BackdropSpan({
    required this.size,
    required this.offset,
    required super.child,
    super.key,
  });

  final Size size;

  /// The pane's top left corner within [size].
  final Offset offset;

  static BackdropSpan? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<BackdropSpan>();

  @override
  bool updateShouldNotify(BackdropSpan oldWidget) =>
      size != oldWidget.size || offset != oldWidget.offset;
}

/// [image] covers [box] moved back by [shift] at [pixelRatio].
@immutable
final class GlassBackdropSample {
  const GlassBackdropSample({
    required this.image,
    required this.box,
    required this.shift,
    required this.pixelRatio,
  });

  final ui.Image image;
  final GlobalKey box;
  final Offset shift;
  final double pixelRatio;
}

class _GlassBackdropScopeState extends ConsumerState<GlassBackdropScope> {
  final GlobalKey _box = GlobalKey();

  /// Resolved as [WallpaperBackdrop] resolves it, so the image cache decodes
  /// one picture for both.
  MemoryImage? _picture;
  ImageStream? _stream;
  late final ImageStreamListener _listener = ImageStreamListener(
    _decoded,
    onError: (error, stackTrace) => _logger.warning(
      'The wallpaper could not be decoded',
      error,
      stackTrace,
    ),
  );

  /// The last picture decoded, [_picture] once its own pixels arrive.
  ({MemoryImage picture, ImageInfo decoded})? _source;
  GlassCopy? _blurred;

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _source?.decoded.dispose();
    _blurred?.release();
    super.dispose();
  }

  void _show(Uint8List? bytes) {
    final picture = bytes == null ? null : MemoryImage(bytes);
    if (picture == _picture) return;
    _picture = picture;
    _stream?.removeListener(_listener);
    _stream = picture?.resolve(ImageConfiguration.empty);
    if (picture == null) {
      _source?.decoded.dispose();
      _source = null;
    }
    _stream?.addListener(_listener);
  }

  /// A picture decoded already arrives at once, within [build].
  void _decoded(ImageInfo decoded, bool synchronous) {
    final picture = _picture;
    if (picture == null) return decoded.dispose();
    void take() {
      _source?.decoded.dispose();
      _source = (picture: picture, decoded: decoded);
    }

    synchronous ? take() : setState(take);
  }

  /// Drawn as [WallpaperBackdrop] draws it, then blurred and faded the same.
  /// [blobs] stand in for the picture when they are the kind.
  ui.Image? _blurOf(
    Size size,
    double pixelRatio, {
    required GlassFinish? glass,
    required BlobsPainter? blobs,
    required int fade,
    required WallpaperFocus focus,
    required AppColors colors,
  }) {
    final source = blobs == null ? _source : null;
    final held = _blurred;
    if ((source == null && blobs == null) || glass == null || size.isEmpty) {
      held?.release();
      _blurred = null;
      return null;
    }
    final key = (
      source?.picture,
      blobs?.tone,
      blobs?.pattern,
      glass,
      size,
      pixelRatio,
      fade,
      focus,
      colors,
    );
    if (held != null && held.key == key) return held.image;

    final copy = ref.read(glassCopiesProvider).hold(key, () {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..scale(pixelRatio);
      final area = Offset.zero & size;
      canvas.saveLayer(area, Paint()..imageFilter = glassFilterOf(glass));
      if (source != null) {
        paintImage(
          canvas: canvas,
          rect: area,
          image: source.decoded.image,
          fit: BoxFit.cover,
          alignment: Alignment(focus.x * 2 - 1, focus.y * 2 - 1),
        );
      } else {
        blobs?.paint(canvas, size);
      }
      canvas
        ..restore()
        ..drawRect(
          area,
          Paint()..color = colors.background.withValues(alpha: fade / 100),
        );
      return recorder.endRecording().toImageSync(
        (size.width * pixelRatio).ceil(),
        (size.height * pixelRatio).ceil(),
      );
    });
    held?.release();
    _blurred = copy;
    return copy.image;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final glass = context.glass;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    // A solid theme, or a screen built without providers, reads no wallpaper.
    final kind = glass == null
        ? WallpaperKind.none
        : ref.watch(wallpaperKindControllerProvider);
    // A moving backdrop has no blurred copy, so the panes lay their tint alone.
    final still =
        kind == WallpaperKind.blobs &&
        !ref.watch(blobsMovingControllerProvider);
    final blobs = still
        ? BlobsPainter(
            colors: colors,
            tone: ref.watch(blobToneControllerProvider),
            pattern: ref.watch(blobPatternControllerProvider),
          )
        : null;
    final bytes = kind == WallpaperKind.picture
        ? ref.watch(shownWallpaperProvider)
        : null;
    _show(bytes);
    final fade = kind == WallpaperKind.none
        ? 0
        : ref.watch(wallpaperFadeControllerProvider);
    final focus = bytes == null
        ? WallpaperFocus.centre
        : ref.watch(wallpaperFocusControllerProvider);
    final span = BackdropSpan.maybeOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final area = span?.size ?? constraints.biggest;
        final shift = span?.offset ?? Offset.zero;
        final image = _blurOf(
          area,
          pixelRatio,
          glass: glass,
          blobs: blobs,
          fade: fade,
          focus: focus,
          colors: colors,
        );
        return Stack(
          key: _box,
          fit: StackFit.expand,
          children: [
            Positioned(
              left: -shift.dx,
              top: -shift.dy,
              width: area.width,
              height: area.height,
              child: widget.backdrop ?? const SizedBox.shrink(),
            ),
            _GlassBackdropScope(
              sample: image == null
                  ? null
                  : GlassBackdropSample(
                      image: image,
                      box: _box,
                      shift: shift,
                      pixelRatio: pixelRatio,
                    ),
              child: widget.child,
            ),
          ],
        );
      },
    );
  }
}

class _GlassBackdropScope extends InheritedWidget {
  const _GlassBackdropScope({required this.sample, required super.child});

  final GlassBackdropSample? sample;

  @override
  bool updateShouldNotify(_GlassBackdropScope oldWidget) =>
      oldWidget.sample?.image != sample?.image ||
      oldWidget.sample?.shift != sample?.shift;
}

/// The piece of [sample] behind this box, read again as the nearest scroll
/// moves: a list keeps its rows on their own layers and would otherwise slide
/// the piece along with the row.
class GlassSample extends LeafRenderObjectWidget {
  const GlassSample({required this.sample, required this.scroll, super.key});

  final GlassBackdropSample sample;
  final Listenable? scroll;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderGlassSample(sample: sample, scroll: scroll);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderGlassSample renderObject,
  ) {
    renderObject
      ..sample = sample
      ..scroll = scroll;
  }
}

class RenderGlassSample extends RenderBox {
  RenderGlassSample({required this._sample, required this._scroll});

  GlassBackdropSample _sample;
  set sample(GlassBackdropSample value) {
    if (identical(value, _sample)) return;
    _sample = value;
    markNeedsPaint();
  }

  Listenable? _scroll;
  set scroll(Listenable? value) {
    if (identical(value, _scroll)) return;
    if (attached) _scroll?.removeListener(markNeedsPaint);
    _scroll = value;
    if (attached) _scroll?.addListener(markNeedsPaint);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _scroll?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _scroll?.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void paint(PaintingContext context, Offset offset) {
    final box = _sample.box.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached) return;
    final ratio = _sample.pixelRatio;
    final origin = localToGlobal(Offset.zero, ancestor: box) + _sample.shift;
    context.canvas.drawImageRect(
      _sample.image,
      Rect.fromLTWH(
        origin.dx * ratio,
        origin.dy * ratio,
        size.width * ratio,
        size.height * ratio,
      ),
      offset & size,
      Paint()..filterQuality = FilterQuality.low,
    );
  }
}
