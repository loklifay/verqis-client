import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/logging/redaction.dart';
import '../../core/text/line_diff.dart';

enum JsonTokenKind { key, string, number, literal, punctuation, redacted }

typedef JsonToken = ({JsonTokenKind kind, String text});

final RegExp _jsonToken = RegExp(
  r'"(?:[^"\\]|\\.)*"|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?|true|false|null',
);

/// A line is enough: the encoder escapes every break inside a string.
List<JsonToken> jsonLineTokens(String line) {
  final tokens = <JsonToken>[];
  var position = 0;
  for (final match in _jsonToken.allMatches(line)) {
    if (match.start > position) {
      tokens.add((
        kind: JsonTokenKind.punctuation,
        text: line.substring(position, match.start),
      ));
    }
    final text = line.substring(match.start, match.end);
    tokens.add((kind: _kindOf(text, line.substring(match.end)), text: text));
    position = match.end;
  }
  if (position < line.length) {
    tokens.add((
      kind: JsonTokenKind.punctuation,
      text: line.substring(position),
    ));
  }
  return tokens;
}

JsonTokenKind _kindOf(String token, String rest) => switch (token) {
  _ when token == '"$redactedPlaceholder"' => JsonTokenKind.redacted,
  _ when token.startsWith('"') =>
    rest.trimLeft().startsWith(':') ? JsonTokenKind.key : JsonTokenKind.string,
  'true' || 'false' || 'null' => JsonTokenKind.literal,
  _ => JsonTokenKind.number,
};

/// Only the lines in view are built: a site list runs to tens of thousands.
/// Fixed hues, since the accent is neutral until picked.
class JsonView extends StatelessWidget {
  const JsonView({required List<String> this._lines, this.padding, super.key})
    : _changes = null;

  /// Each line marked with what became of it.
  const JsonView.changes({
    required List<DiffLine> this._changes,
    this.padding,
    super.key,
  }) : _lines = null;

  final List<String>? _lines;
  final List<DiffLine>? _changes;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final styles = _JsonStyles(context.colors, context.typography.mono);
    final lines = _lines;
    final changes = _changes;

    return SelectionArea(
      child: ListView.builder(
        padding: padding,
        itemCount: changes?.length ?? lines?.length ?? 0,
        itemBuilder: (context, index) => switch ((changes, lines)) {
          (final List<DiffLine> changes, _) => _ChangedLine(
            line: changes[index],
            styles: styles,
          ),
          (_, final List<String> lines) => Text.rich(
            styles.spans(lines[index]),
            style: styles.base,
          ),
          _ => const SizedBox.shrink(),
        },
      ),
    );
  }
}

const double _changeTint = 0.12;

final class _JsonStyles {
  _JsonStyles(this.colors, TextStyle mono)
    : base = mono.copyWith(color: colors.textMuted);

  final AppColors colors;
  final TextStyle base;

  late final Map<JsonTokenKind, TextStyle> _byKind = {
    JsonTokenKind.key: base.copyWith(color: colors.info),
    JsonTokenKind.string: base.copyWith(color: colors.success),
    JsonTokenKind.number: base.copyWith(color: colors.warning),
    JsonTokenKind.literal: base.copyWith(color: colors.warning),
    JsonTokenKind.punctuation: base,
    JsonTokenKind.redacted: base.copyWith(color: colors.emphasis),
  };

  TextSpan spans(String line) => TextSpan(
    children: [
      for (final token in jsonLineTokens(line))
        TextSpan(text: token.text, style: _byKind[token.kind]),
    ],
  );
}

class _ChangedLine extends StatelessWidget {
  const _ChangedLine({required this.line, required this.styles});

  final DiffLine line;
  final _JsonStyles styles;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final (marker, tint) = switch (line.kind) {
      DiffLineKind.removed => ('-', colors.danger),
      DiffLineKind.added => ('+', colors.success),
      DiffLineKind.same || DiffLineKind.skipped => (' ', null),
    };
    if (line.kind == DiffLineKind.skipped) {
      return Text('...', style: styles.base);
    }

    final text = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$marker ',
            style: styles.base.copyWith(color: tint),
          ),
          styles.spans(line.text),
        ],
      ),
      style: styles.base,
    );
    return switch (tint) {
      final Color tint => ColoredBox(
        color: tint.withValues(alpha: _changeTint),
        child: text,
      ),
      null => text,
    };
  }
}
