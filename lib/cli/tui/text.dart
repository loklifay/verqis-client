/// Console layout by columns, not characters: CJK takes two columns, escape
/// sequences none.
library;

const String _escape = '\x1b';

final RegExp _sequence = RegExp('$_escape\\[[0-9;?]*[A-Za-z]');

int displayWidth(String text) {
  var width = 0;
  for (final piece in _outsideSequences(text)) {
    for (final rune in piece.runes) {
      if (_isCombining(rune)) continue;
      width += _isWide(rune) ? 2 : 1;
    }
  }
  return width;
}

String pad(String text, int columns) {
  final cut = truncate(text, columns);
  return cut + ' ' * (columns - displayWidth(cut));
}

/// Escape sequences pass through whole.
String truncate(String text, int columns) {
  if (columns <= 0) return '';
  if (displayWidth(text) <= columns) return text;
  final buffer = StringBuffer();
  var width = 0;
  var index = 0;
  while (index < text.length) {
    final match = _sequence.matchAsPrefix(text, index);
    if (match != null) {
      buffer.write(match.group(0));
      index = match.end;
      continue;
    }
    final (:rune, :units) = _runeAt(text, index);
    final runeWidth = _isCombining(rune) ? 0 : (_isWide(rune) ? 2 : 1);
    if (width + runeWidth > columns - 1) break;
    buffer.writeCharCode(rune);
    width += runeWidth;
    index += units;
  }
  return '$buffer…';
}

/// Re-applies the reversal after every inner reset, or the highlight would end
/// at the first coloured piece.
String reverse(String text) =>
    '$_escape[7m${text.replaceAll('$_escape[0m', '$_escape[0m$_escape[7m')}'
    '$_escape[0m';

String dim(String text) => '$_escape[2m$text$_escape[0m';

String bold(String text) => '$_escape[1m$text$_escape[0m';

String green(String text) => '$_escape[32m$text$_escape[0m';

String yellow(String text) => '$_escape[33m$text$_escape[0m';

String red(String text) => '$_escape[31m$text$_escape[0m';

({int rune, int units}) _runeAt(String text, int index) {
  final unit = text.codeUnitAt(index);
  final leading = unit >= 0xD800 && unit <= 0xDBFF && index + 1 < text.length;
  if (!leading) return (rune: unit, units: 1);
  final trailing = text.codeUnitAt(index + 1);
  return (
    rune: 0x10000 + ((unit - 0xD800) << 10) + (trailing - 0xDC00),
    units: 2,
  );
}

Iterable<String> _outsideSequences(String text) sync* {
  var index = 0;
  for (final match in _sequence.allMatches(text)) {
    if (match.start > index) yield text.substring(index, match.start);
    index = match.end;
  }
  if (index < text.length) yield text.substring(index);
}

/// Unicode East Asian Width wide ranges.
bool _isWide(int rune) =>
    (rune >= 0x1100 && rune <= 0x115F) ||
    (rune >= 0x2E80 && rune <= 0xA4CF && rune != 0x303F) ||
    (rune >= 0xAC00 && rune <= 0xD7A3) ||
    (rune >= 0xF900 && rune <= 0xFAFF) ||
    (rune >= 0xFE30 && rune <= 0xFE6F) ||
    (rune >= 0xFF00 && rune <= 0xFF60) ||
    (rune >= 0xFFE0 && rune <= 0xFFE6) ||
    (rune >= 0x1F300 && rune <= 0x1F64F) ||
    (rune >= 0x1F900 && rune <= 0x1F9FF) ||
    (rune >= 0x20000 && rune <= 0x3FFFD);

bool _isCombining(int rune) =>
    (rune >= 0x0300 && rune <= 0x036F) ||
    (rune >= 0x0483 && rune <= 0x0489) ||
    (rune >= 0x0591 && rune <= 0x05BD) ||
    (rune >= 0x0610 && rune <= 0x061A) ||
    (rune >= 0x064B && rune <= 0x065F) ||
    rune == 0x0670 ||
    (rune >= 0x06D6 && rune <= 0x06DC) ||
    (rune >= 0x0900 && rune <= 0x0903) ||
    (rune >= 0x093A && rune <= 0x094F && rune != 0x093B && rune != 0x093D) ||
    (rune >= 0x0951 && rune <= 0x0957) ||
    (rune >= 0x200B && rune <= 0x200F) ||
    (rune >= 0xFE00 && rune <= 0xFE0F);
