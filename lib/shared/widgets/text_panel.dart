import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../features/settings/privacy_providers.dart';
import '../../core/text/ansi.dart';
import '../../core/text/line_diff.dart';
import '../icons/app_icons.dart';
import 'ansi_text.dart';
import 'json_view.dart';
import 'private_cover.dart';
import 'focus_ring.dart';

/// The actions float over its corners: a row of them below runs off a phone
/// screen.
class TextPanel extends StatelessWidget {
  const TextPanel({
    required this.text,
    this.placeholder,
    this.privacy,
    this.reverse = false,
    this.controller,
    this.highlight,
    this.jsonLines,
    this.jsonChanges,
    this.ansiLines,
    this.topAction,
    this.bottomAction,
    super.key,
  });

  final String? text;

  /// Shown centred in place of the text. Null shows the text.
  final String? placeholder;

  /// Covers the whole panel, held down to read. Null where the text is already
  /// redacted.
  final PrivacyCategory? privacy;

  /// Opens at the end of the text, where a log is read from.
  final bool reverse;

  final ScrollController? controller;

  /// Marked wherever it occurs in plain [text], ignoring case.
  final String? highlight;

  /// Pre-cut lines of a `JsonEncoder.withIndent` document, drawn highlighted.
  /// Null draws [text] as is.
  final List<String>? jsonLines;

  /// Drawn in place of [jsonLines] when present, with [text] as their unified
  /// form.
  final List<DiffLine>? jsonChanges;

  /// Program output with its terminal colours, with [text] as its plain form.
  final List<AnsiLine>? ansiLines;

  final Widget? topAction;
  final Widget? bottomAction;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surfaceRaised,
        borderRadius: context.radii.mdAll,
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: Padding(
              padding: EdgeInsets.all(spacing.md),
              child: _content(context),
            ),
          ),
          if (topAction case final Widget action)
            PositionedDirectional(top: 0, end: 0, child: action),
          if (bottomAction case final Widget action)
            PositionedDirectional(bottom: 0, end: 0, child: action),
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    final spacing = context.spacing;

    if (placeholder case final String message) {
      return Center(
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: context.typography.body.copyWith(
            color: context.colors.textMuted,
          ),
        ),
      );
    }

    final value = text;
    if (value == null) return const SizedBox.shrink();

    final padding = EdgeInsetsDirectional.only(
      end: spacing.xxl,
      top: spacing.sm,
      bottom: spacing.sm,
    );
    final scroll = switch ((jsonChanges, jsonLines, ansiLines)) {
      (final List<DiffLine> changes, _, _) => JsonView.changes(
        changes: changes,
        padding: padding,
      ),
      (_, final List<String> lines, _) => JsonView(
        lines: lines,
        padding: padding,
      ),
      (_, _, final List<AnsiLine> lines) => SingleChildScrollView(
        reverse: reverse,
        padding: padding,
        child: AnsiText(lines: lines),
      ),
      _ => SingleChildScrollView(
        reverse: reverse,
        controller: controller,
        padding: padding,
        child: SelectableText.rich(
          TextSpan(children: _marked(context, value)),
          style: context.typography.mono.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
      ),
    };

    final category = privacy;
    return category == null
        ? scroll
        : PrivateCover(category: category, child: scroll);
  }

  List<InlineSpan> _marked(BuildContext context, String value) {
    final needle = highlight?.toLowerCase() ?? '';
    if (needle.isEmpty) return [TextSpan(text: value)];
    final lowered = value.toLowerCase();
    // Lowercasing may change the length, and the offsets would then drift.
    if (lowered.length != value.length) return [TextSpan(text: value)];
    final colors = context.colors;
    final mark = TextStyle(
      backgroundColor: colors.flood(colors.accent),
      color: colors.textPrimary,
    );
    final spans = <InlineSpan>[];
    var start = 0;
    for (
      var found = lowered.indexOf(needle);
      found >= 0;
      found = lowered.indexOf(needle, start)
    ) {
      if (found > start) {
        spans.add(TextSpan(text: value.substring(start, found)));
      }
      start = found + needle.length;
      spans.add(TextSpan(text: value.substring(found, start), style: mark));
    }
    if (start < value.length) spans.add(TextSpan(text: value.substring(start)));
    return spans;
  }
}

class PanelAction extends StatelessWidget {
  const PanelAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.danger = false,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool danger;

  /// Pressed through a [kMinInteractiveDimension] box, so the panel anchors the
  /// button in the very corner.
  static const double _size = 36;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Tooltip(
      message: tooltip,
      child: FocusRing(
        circle: true,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Opacity(
              opacity: onPressed == null ? 0.4 : 1,
              child: SizedBox.square(
                dimension: kMinInteractiveDimension,
                child: Center(
                  child: Container(
                    width: _size,
                    height: _size,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: colors.surface.withValues(alpha: 0.9),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      icon,
                      size: AppIconSize.md,
                      color: danger ? colors.danger : colors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
