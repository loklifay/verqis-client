import 'package:material_ui/material_ui.dart';

typedef _Question = ({
  String text,
  TextStyle style,
  TextScaler scaler,
  TextDirection direction,
  Locale? locale,
  TextHeightBehavior? heightBehavior,
});

const int _capacity = 512;

/// LRU, emptied when the installed fonts change: an earlier answer describes
/// the fallback face.
final Map<_Question, Size> _answers = () {
  final answers = <_Question, Size>{};
  PaintingBinding.instance.systemFonts.addListener(answers.clear);
  return answers;
}();

/// For reserving a line's room without the text, as the folded navigation
/// panel does. Measured as `Text` draws it, with what the inherited style,
/// bold text and the spacing overrides add.
double lineHeightOf(BuildContext context, TextStyle style) =>
    _measure(context, '', style).height;

/// The width [text] takes unwrapped, measured as [lineHeightOf] measures.
double lineWidthOf(BuildContext context, String text, TextStyle style) =>
    _measure(context, text, style).width;

/// Whether [text] wrapped at [maxWidth] takes more than [maxLines], measured
/// as [lineHeightOf] measures.
bool exceedsLines(
  BuildContext context,
  String text,
  TextStyle style, {
  required int maxLines,
  required double maxWidth,
}) {
  final inherited = DefaultTextStyle.of(context);
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: _drawnStyle(context, inherited.style, style),
    ),
    maxLines: maxLines,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
    textHeightBehavior:
        inherited.textHeightBehavior ??
        DefaultTextHeightBehavior.maybeOf(context),
  );
  try {
    painter.layout(maxWidth: maxWidth);
    return painter.didExceedMaxLines;
  } finally {
    painter.dispose();
  }
}

Size _measure(BuildContext context, String text, TextStyle style) {
  final inherited = DefaultTextStyle.of(context);
  final _Question question = (
    text: text,
    style: _drawnStyle(context, inherited.style, style),
    scaler: MediaQuery.textScalerOf(context),
    direction: Directionality.of(context),
    locale: Localizations.maybeLocaleOf(context),
    heightBehavior:
        inherited.textHeightBehavior ??
        DefaultTextHeightBehavior.maybeOf(context),
  );

  if (_answers.remove(question) case final Size known) {
    return _answers[question] = known;
  }

  final painter = TextPainter(
    text: TextSpan(text: text, style: question.style),
    textDirection: question.direction,
    textScaler: question.scaler,
    locale: question.locale,
    textHeightBehavior: question.heightBehavior,
  );
  try {
    painter.layout();
    if (_answers.length >= _capacity) _answers.remove(_answers.keys.first);
    return _answers[question] = painter.size;
  } finally {
    painter.dispose();
  }
}

TextStyle _drawnStyle(
  BuildContext context,
  TextStyle inherited,
  TextStyle style,
) {
  var drawn = style.inherit ? inherited.merge(style) : style;
  if (MediaQuery.boldTextOf(context)) {
    drawn = drawn.merge(const TextStyle(fontWeight: FontWeight.bold));
  }
  final lineHeight = MediaQuery.maybeLineHeightScaleFactorOverrideOf(context);
  final letterSpacing = MediaQuery.maybeLetterSpacingOverrideOf(context);
  final wordSpacing = MediaQuery.maybeWordSpacingOverrideOf(context);
  if (lineHeight == null && letterSpacing == null && wordSpacing == null) {
    return drawn;
  }
  return drawn.merge(
    TextStyle(
      height: lineHeight,
      letterSpacing: letterSpacing,
      wordSpacing: wordSpacing,
    ),
  );
}
