import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/traffic/dpi_handshake_sketch.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../l10n/app_localizations.dart';

/// Where the positions being typed cut a handshake, redrawn on every change.
class DpiHandshakeView extends StatelessWidget {
  const DpiHandshakeView({required this.stream, super.key});

  final DpiStream stream;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final spacing = context.spacing;
    final sketch = DpiHandshakeSketch.of(stream);
    final kinds = {for (final piece in sketch.pieces) piece.kind};
    final muted = context.typography.label.copyWith(color: colors.textMuted);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: SizedBox(
            height: _DpiHandshakePainter.height,
            child: CustomPaint(
              painter: _DpiHandshakePainter(
                sketch: sketch,
                colors: colors,
                letters: context.typography.mono.copyWith(
                  color: colors.textPrimary,
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: spacing.sm),
        Text(
          sketch.pieces.length == 1
              ? l10n.dpiSketchWhole
              : l10n.dpiSketchPieces(sketch.pieces.length),
          style: context.typography.label,
        ),
        SizedBox(height: spacing.xs),
        Wrap(
          spacing: spacing.md,
          runSpacing: spacing.xs,
          children: [
            if (kinds.contains(DpiPieceKind.decoy))
              _LegendItem(color: colors.warning, label: l10n.dpiSketchDecoy),
            if (kinds.contains(DpiPieceKind.late))
              _LegendItem(color: colors.info, label: l10n.dpiSketchLate),
            if (sketch.records.isNotEmpty)
              _LegendItem(
                color: colors.accentText,
                label: l10n.dpiSketchRecord,
                tick: true,
              ),
            if (sketch.outOfBand)
              _LegendItem(color: colors.danger, label: l10n.dpiSketchOutOfBand),
          ],
        ),
        SizedBox(height: spacing.xs),
        Text(l10n.dpiSketchNote(DpiHandshakeSketch.name), style: muted),
      ],
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.color,
    required this.label,
    this.tick = false,
  });

  final Color color;
  final String label;
  final bool tick;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: tick ? 2 : 10,
        height: 10,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(tick ? 1 : 3),
        ),
      ),
      SizedBox(width: context.spacing.xs),
      Text(label, style: context.typography.label),
    ],
  );
}

/// The name is drawn wider than its bytes: at scale it would be a sliver, and
/// it is what every position is aimed at.
class _DpiHandshakePainter extends CustomPainter {
  _DpiHandshakePainter({
    required this.sketch,
    required this.colors,
    required this.letters,
  });

  static const double height = 44;
  static const double _barTop = 10;
  static const double _barHeight = 26;
  static const double _gap = 3;
  static const double _minWidth = 4;
  static const double _prefixShare = 0.28;
  static const double _nameShare = 0.44;

  final DpiHandshakeSketch sketch;
  final AppColors colors;
  final TextStyle letters;

  @override
  void paint(Canvas canvas, Size size) {
    double x(int offset) {
      final prefix = size.width * _prefixShare;
      final name = size.width * _nameShare;
      final suffix = size.width - prefix - name;
      if (offset <= sketch.nameStart) {
        return prefix * offset / sketch.nameStart;
      }
      if (offset <= sketch.nameEnd) {
        return prefix +
            name * (offset - sketch.nameStart) / DpiHandshakeSketch.name.length;
      }
      return prefix +
          name +
          suffix * (offset - sketch.nameEnd) / (sketch.length - sketch.nameEnd);
    }

    for (final piece in sketch.pieces) {
      var left = x(piece.start) + (piece.start == 0 ? 0 : _gap / 2);
      var right = x(piece.end) - (piece.end == sketch.length ? 0 : _gap / 2);
      if (right - left < _minWidth) {
        final middle = (left + right) / 2;
        left = middle - _minWidth / 2;
        right = middle + _minWidth / 2;
      }
      final rect = RRect.fromLTRBR(
        left,
        _barTop,
        right,
        _barTop + _barHeight,
        const Radius.circular(4),
      );
      canvas.drawRRect(
        rect,
        Paint()
          ..color = switch (piece.kind) {
            DpiPieceKind.plain => colors.textMuted.withValues(alpha: 0.28),
            DpiPieceKind.decoy => colors.warning.withValues(alpha: 0.75),
            DpiPieceKind.late => colors.info.withValues(alpha: 0.6),
          },
      );
    }

    final name = DpiHandshakeSketch.name;
    for (var index = 0; index < name.length; index++) {
      final painter = TextPainter(
        text: TextSpan(text: name[index], style: letters),
        textDirection: TextDirection.ltr,
      )..layout();
      final left = x(sketch.nameStart + index);
      final width = x(sketch.nameStart + index + 1) - left;
      painter.paint(
        canvas,
        Offset(
          left + (width - painter.width) / 2,
          _barTop + (_barHeight - painter.height) / 2,
        ),
      );
      painter.dispose();
    }

    final tick = Paint()
      ..color = colors.accentText
      ..strokeWidth = 2;
    for (final record in sketch.records) {
      final at = x(record);
      canvas.drawLine(Offset(at, 0), Offset(at, height), tick);
    }

    if (sketch.outOfBand) {
      canvas.drawCircle(
        Offset(x(sketch.pieces.first.end), _barTop / 2),
        3.5,
        Paint()..color = colors.danger,
      );
    }
  }

  @override
  bool shouldRepaint(_DpiHandshakePainter oldDelegate) =>
      oldDelegate.sketch != sketch ||
      oldDelegate.colors != colors ||
      oldDelegate.letters != letters;
}
