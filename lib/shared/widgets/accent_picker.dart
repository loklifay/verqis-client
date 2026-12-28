import 'dart:ui' show VertexMode, Vertices;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/accent.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../l10n/app_localizations.dart';
import 'accent_hex_field.dart';
import 'accent_preview.dart';
import 'app_sheet.dart';

/// Hue across, saturation down. Lightness is left to the theme.
Future<void> showAccentPicker(BuildContext context) => showAppSheet<void>(
  context: context,
  title: AppLocalizations.of(context).appearancePickerTitle,
  builder: (context) => const _AccentPicker(),
);

class _AccentPicker extends ConsumerStatefulWidget {
  const _AccentPicker();

  @override
  ConsumerState<_AccentPicker> createState() => _AccentPickerState();
}

class _AccentPickerState extends ConsumerState<_AccentPicker>
    with AccentPreview {
  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final slot = slotAccentControllerProvider(Theme.of(context).brightness);
    final accent = ref.watch(slot);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AccentPlane(
          accent: accent,
          onChanged: (value) => previewAccent(ref.read(slot.notifier), value),
          onCommitted: keepAccent,
        ),
        SizedBox(height: spacing.lg),
        const AccentHexField(),
      ],
    );
  }
}

class AccentPlane extends StatefulWidget {
  const AccentPlane({
    required this.accent,
    required this.onChanged,
    required this.onCommitted,
    super.key,
  });

  final AccentSettings accent;
  final ValueChanged<AccentSettings> onChanged;

  /// After a press, a key or the end of a drag.
  final VoidCallback onCommitted;

  static const double height = 220;
  static const double _cursor = 26;

  @override
  State<AccentPlane> createState() => _AccentPlaneState();
}

class _AccentPlaneState extends State<AccentPlane> {
  /// Resolved once per palette: [accentFill] runs a contrast search, far too slow
  /// for every `paint`.
  _AccentGrid? _grid;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final palette = context.colors;
    if (_grid?.background != palette.background) {
      _grid = _AccentGrid.resolve(palette);
    }
  }

  void _report(Offset local, Size size) {
    if (size.isEmpty) return;
    widget.onChanged(
      AccentSettings(
        hue: (local.dx / size.width).clamp(0.0, 1.0) * 360,
        saturation: 1 - (local.dy / size.height).clamp(0.0, 1.0),
      ),
    );
  }

  /// Arrow keys too, like the sliders beside it.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final coarse = HardwareKeyboard.instance.isShiftPressed;
    final accent = widget.accent;

    final (hue, saturation) = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => (-(coarse ? 10.0 : 2.0), 0.0),
      LogicalKeyboardKey.arrowRight => (coarse ? 10.0 : 2.0, 0.0),
      LogicalKeyboardKey.arrowUp => (0.0, coarse ? 0.1 : 0.02),
      LogicalKeyboardKey.arrowDown => (0.0, -(coarse ? 0.1 : 0.02)),
      _ => (0.0, 0.0),
    };
    if (hue == 0 && saturation == 0) return KeyEventResult.ignored;

    widget.onChanged(
      AccentSettings(
        hue: (accent.hue + hue) % 360,
        saturation: (accent.saturation + saturation).clamp(0.0, 1.0),
      ),
    );
    widget.onCommitted();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final accent = widget.accent;
    final grid = _grid;

    return Semantics(
      slider: true,
      label: AppLocalizations.of(context).appearancePickerTitle,
      value: '${accent.hue.round()}°, ${(accent.saturation * 100).round()}%',
      child: Focus(
        onKeyEvent: _onKey,
        child: SizedBox(
          height: AccentPlane.height,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, constraints.maxHeight);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (details) {
                  Focus.of(context).requestFocus();
                  _report(details.localPosition, size);
                  widget.onCommitted();
                },
                onPanStart: (details) => _report(details.localPosition, size),
                onPanUpdate: (details) => _report(details.localPosition, size),
                onPanEnd: (_) => widget.onCommitted(),
                child: ClipRRect(
                  borderRadius: context.radii.lgAll,
                  child: Stack(
                    children: [
                      if (grid != null)
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: _AccentPlanePainter(grid),
                            ),
                          ),
                        ),
                      Positioned(
                        left:
                            accent.hue / 360 * size.width -
                            AccentPlane._cursor / 2,
                        top:
                            (1 - accent.saturation) * size.height -
                            AccentPlane._cursor / 2,
                        child: _Cursor(
                          color: accentFill(accent, colors),
                          border: colors.background,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Cursor extends StatelessWidget {
  const _Cursor({required this.color, required this.border});

  final Color color;
  final Color border;

  @override
  Widget build(BuildContext context) => Container(
    width: AccentPlane._cursor,
    height: AccentPlane._cursor,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: color,
      border: Border.all(color: border, width: 3),
    ),
  );
}

/// Colours at the corners of a coarse grid, interpolated by the GPU.
@immutable
class _AccentGrid {
  const _AccentGrid({
    required this.background,
    required this.colours,
    required this.columns,
    required this.rows,
  });

  static const int _columns = 36;
  static const int _rows = 10;

  factory _AccentGrid.resolve(AppColors palette) => _AccentGrid(
    background: palette.background,
    columns: _columns,
    rows: _rows,
    colours: <Color>[
      for (var row = 0; row <= _rows; row++)
        for (var column = 0; column <= _columns; column++)
          accentFill(
            AccentSettings(
              hue: column / _columns * 360,
              saturation: 1 - row / _rows,
            ),
            palette,
          ),
    ],
  );

  /// The fill is clamped for contrast with it, so a new background changes
  /// every colour.
  final Color background;

  final List<Color> colours;
  final int columns;
  final int rows;

  Color colourAt(int column, int row) => colours[row * (columns + 1) + column];
}

class _AccentPlanePainter extends CustomPainter {
  const _AccentPlanePainter(this.grid);

  final _AccentGrid grid;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = Size(size.width / grid.columns, size.height / grid.rows);
    final positions = <Offset>[];
    final colours = <Color>[];

    void vertex(int column, int row) {
      positions.add(Offset(column * cell.width, row * cell.height));
      colours.add(grid.colourAt(column, row));
    }

    for (var row = 0; row < grid.rows; row++) {
      for (var column = 0; column < grid.columns; column++) {
        vertex(column, row);
        vertex(column + 1, row);
        vertex(column, row + 1);
        vertex(column + 1, row);
        vertex(column + 1, row + 1);
        vertex(column, row + 1);
      }
    }

    canvas.drawVertices(
      Vertices(VertexMode.triangles, positions, colors: colours),
      BlendMode.dst,
      Paint(),
    );
  }

  @override
  bool shouldRepaint(_AccentPlanePainter oldDelegate) =>
      grid.background != oldDelegate.grid.background;
}
