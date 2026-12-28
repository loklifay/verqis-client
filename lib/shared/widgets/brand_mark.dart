import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/app_icon.dart';
import '../../app/theme/gradient_field.dart';
import '../../app/theme/icon_gradient.dart';
import '../../app/theme/mark_raster.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../icons/app_icons.dart';

const String _silhouette = 'assets/brand/mark.webp';
const String _artwork = 'assets/brand/glyph.webp';

/// Cut from the same master as the notification icon and launcher foreground
/// by `tool/generate_app_icons.dart`, with the same palette arithmetic.
class BrandMark extends ConsumerWidget {
  const BrandMark({
    this.size = AppIconSize.lg,
    this.color,
    this.paint,
    this.passing = false,
    super.key,
  });

  final double size;

  /// Forces a silhouette in this one colour, whatever the setting says.
  final Color? color;

  /// Overrides the setting, for a preview of a choice. Null follows it.
  final AppMarkSettings? paint;

  /// Set while the palette is being dragged: its image is not cached, as every
  /// frame makes a new one.
  final bool passing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppMarkSettings resolved =
        paint ?? ref.watch(appMarkControllerProvider);

    if (color == null) {
      if (resolved.palette case final IconGradient gradient) {
        return _GradientMark(gradient: gradient, size: size, passing: passing);
      }
      if (resolved.isArtwork) return _markImage(context, _artwork, size: size);
    }
    return _markImage(
      context,
      _silhouette,
      size: size,
      tint: color ?? context.colors.textPrimary,
    );
  }
}

/// Decoded at the drawn size: scaling the 256 px file down to 24 while drawing
/// leaves a staircase.
Widget _markImage(
  BuildContext context,
  String asset, {
  required double size,
  Color? tint,
}) {
  final pixels = (size * MediaQuery.devicePixelRatioOf(context)).round();
  return Image.asset(
    asset,
    width: size,
    height: size,
    // Decoration: the name beside it or the control around it carries the label.
    excludeFromSemantics: true,
    cacheWidth: pixels,
    cacheHeight: pixels,
    color: tint,
    filterQuality: FilterQuality.medium,
    errorBuilder: (context, error, stackTrace) => Icon(
      AppIcons.connect,
      size: size,
      color: tint ?? context.colors.textPrimary,
    ),
  );
}

/// The gradient is an image because the launcher resources are cut from one.
/// Until it is built the mark stands in its first colour.
class _GradientMark extends StatefulWidget {
  const _GradientMark({
    required this.gradient,
    required this.size,
    required this.passing,
  });

  final IconGradient gradient;
  final double size;
  final bool passing;

  @override
  State<_GradientMark> createState() => _GradientMarkState();
}

class _GradientMarkState extends State<_GradientMark> {
  ui.Image? _field;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant _GradientMark old) {
    super.didUpdateWidget(old);
    if (old.gradient != widget.gradient) _resolve();
  }

  void _resolve() {
    final wanted = widget.gradient;
    _field = GradientFields.instance.peek(wanted);
    if (_field != null) return;

    final fields = GradientFields.instance;
    unawaited(
      (widget.passing ? fields.resolvePassing(wanted) : fields.resolve(wanted))
          .then((image) {
            if (mounted && widget.gradient == wanted) {
              setState(() => _field = image);
            }
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final field = _field;
    if (field == null) {
      return _markImage(
        context,
        _silhouette,
        size: widget.size,
        tint: Color(0xFF000000 | widget.gradient.colours.first),
      );
    }
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => artworkShader(field, bounds),
      child: _markImage(context, _silhouette, size: widget.size),
    );
  }
}
