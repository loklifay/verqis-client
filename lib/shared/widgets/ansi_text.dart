import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/text/ansi.dart';

const double _dimAlpha = 0.6;

/// Terminal colours drawn in the theme's hues, so they stay readable on a
/// light background as well as a dark one.
class AnsiText extends StatelessWidget {
  const AnsiText({
    required this.lines,
    this.color,
    this.selectable = true,
    super.key,
  });

  final List<AnsiLine> lines;

  /// Of the text no code colours, the panel's secondary text when null.
  final Color? color;

  /// Off for output still arriving, which a selection could not hold onto.
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final base = context.typography.mono.copyWith(
      color: color ?? colors.textSecondary,
    );
    final span = TextSpan(
      style: base,
      children: [
        for (final (index, line) in lines.indexed) ...[
          if (index > 0) const TextSpan(text: '\n'),
          for (final run in line.runs)
            TextSpan(text: run.text, style: _styleOf(run.style, colors, base)),
        ],
      ],
    );

    return selectable ? SelectableText.rich(span) : Text.rich(span);
  }
}

TextStyle? _styleOf(AnsiStyle style, AppColors colors, TextStyle base) {
  if (style == AnsiStyle.plain) return null;
  final hue = switch (style.color) {
    null => base.color ?? colors.textSecondary,
    AnsiColor.black => colors.textMuted,
    AnsiColor.red => colors.danger,
    AnsiColor.green => colors.success,
    AnsiColor.yellow => colors.warning,
    AnsiColor.blue || AnsiColor.cyan => colors.info,
    AnsiColor.magenta => colors.emphasis,
    AnsiColor.white => colors.textPrimary,
  };
  return TextStyle(
    color: style.dim ? hue.withValues(alpha: _dimAlpha) : hue,
    fontWeight: style.bold ? FontWeight.w700 : null,
    fontStyle: style.italic ? FontStyle.italic : null,
    decoration: style.underline ? TextDecoration.underline : null,
  );
}
