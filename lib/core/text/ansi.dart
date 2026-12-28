/// Terminal colour codes read out of program output, the rest of the escape
/// sequences dropped.
library;

import 'package:meta/meta.dart';

/// Bright and normal variants share a colour: a theme has one hue for each.
enum AnsiColor { black, red, green, yellow, blue, magenta, cyan, white }

@immutable
final class AnsiStyle {
  const AnsiStyle({
    this.color,
    this.bold = false,
    this.dim = false,
    this.italic = false,
    this.underline = false,
  });

  static const AnsiStyle plain = AnsiStyle();

  final AnsiColor? color;
  final bool bold;
  final bool dim;
  final bool italic;
  final bool underline;

  @override
  bool operator ==(Object other) =>
      other is AnsiStyle &&
      other.color == color &&
      other.bold == bold &&
      other.dim == dim &&
      other.italic == italic &&
      other.underline == underline;

  @override
  int get hashCode => Object.hash(color, bold, dim, italic, underline);
}

typedef AnsiRun = ({String text, AnsiStyle style});

@immutable
final class AnsiLine {
  const AnsiLine(this.runs);

  final List<AnsiRun> runs;

  String get text => runs.map((run) => run.text).join();
}

const int _escape = 0x1b;
const int _bell = 0x07;
const int _carriageReturn = 0x0d;

/// The style is a terminal's: it carries into the next line until reset, so
/// the second value is what that line starts with. A carriage return rewrites
/// the line, as a progress bar does.
(AnsiLine, AnsiStyle) readAnsiLine(
  String raw, {
  AnsiStyle start = AnsiStyle.plain,
}) {
  final (line, :end, tail: _) = _readLine(raw, start);
  return (line, end);
}

/// Where the part of a line that is still on screen begins, and its style there.
typedef _Tail = ({int offset, AnsiStyle style});

/// [readAnsiLine] of a line still arriving. What comes before the tail's offset
/// no longer affects it, whatever is appended.
(AnsiLine, ({int offset, AnsiStyle style})) readOpenAnsiLine(
  String raw, {
  AnsiStyle start = AnsiStyle.plain,
}) {
  final (line, end: _, :tail) = _readLine(raw, start);
  return (line, tail);
}

(AnsiLine, {AnsiStyle end, _Tail tail}) _readLine(String raw, AnsiStyle start) {
  final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
  final runs = <AnsiRun>[];
  final text = StringBuffer();
  var style = start;
  var tail = (offset: 0, style: start);

  void flush() {
    if (text.isEmpty) return;
    if (runs.isNotEmpty && runs.last.style == style) {
      runs.last = (text: '${runs.last.text}$text', style: style);
    } else {
      runs.add((text: text.toString(), style: style));
    }
    text.clear();
  }

  var index = 0;
  while (index < line.length) {
    final unit = line.codeUnitAt(index);
    if (unit == _carriageReturn) {
      text.clear();
      runs.clear();
      index++;
      tail = (offset: index, style: style);
    } else if (unit == _escape) {
      flush();
      final (end, parameters) = _escapeAt(line, index);
      if (parameters != null) style = _withSgr(style, parameters);
      index = end;
    } else {
      text.writeCharCode(unit);
      index++;
    }
  }
  flush();
  return (AnsiLine(List<AnsiRun>.unmodifiable(runs)), end: style, tail: tail);
}

/// Where the sequence at [start] ends, and its parameters when it sets the
/// style. One cut off at the end of [line] runs to the end.
(int, String?) _escapeAt(String line, int start) {
  final introducer = start + 1;
  if (introducer >= line.length) return (line.length, null);
  switch (line[introducer]) {
    case '[':
      var index = introducer + 1;
      while (index < line.length && _within(line, index, 0x30, 0x3f)) {
        index++;
      }
      final parametersEnd = index;
      while (index < line.length && _within(line, index, 0x20, 0x2f)) {
        index++;
      }
      if (index >= line.length) return (line.length, null);
      final isSgr = line[index] == 'm' && index == parametersEnd;
      return (
        index + 1,
        isSgr ? line.substring(introducer + 1, parametersEnd) : null,
      );
    case ']':
      for (var index = introducer + 1; index < line.length; index++) {
        final unit = line.codeUnitAt(index);
        if (unit == _bell) return (index + 1, null);
        if (unit == _escape && index + 1 < line.length) {
          return (index + 2, null);
        }
      }
      return (line.length, null);
    default:
      var index = introducer;
      while (index < line.length && _within(line, index, 0x20, 0x2f)) {
        index++;
      }
      return (index + 1 > line.length ? line.length : index + 1, null);
  }
}

bool _within(String line, int index, int low, int high) {
  final unit = line.codeUnitAt(index);
  return unit >= low && unit <= high;
}

AnsiStyle _withSgr(AnsiStyle style, String parameters) {
  var AnsiStyle(:color, :bold, :dim, :italic, :underline) = style;
  final codes = parameters.split(';');
  for (var index = 0; index < codes.length; index++) {
    final parts = codes[index].split(':');
    final code = parts.first.isEmpty ? 0 : int.tryParse(parts.first);
    switch (code) {
      case 0:
        (color, bold, dim, italic, underline) = (
          null,
          false,
          false,
          false,
          false,
        );
      case 1:
        bold = true;
      case 2:
        dim = true;
      case 3:
        italic = true;
      case 4:
        underline = true;
      case 22:
        (bold, dim) = (false, false);
      case 23:
        italic = false;
      case 24:
        underline = false;
      case final int code when code >= 30 && code <= 37:
        color = AnsiColor.values[code - 30];
      case final int code when code >= 90 && code <= 97:
        color = AnsiColor.values[code - 90];
      case 39:
        color = null;
      case 38 || 48:
        final extended = parts.length > 1
            ? parts.sublist(1)
            : codes.sublist(index + 1);
        if (parts.length == 1) {
          index += switch (extended.firstOrNull) {
            '5' => 2,
            '2' => 4,
            _ => 0,
          };
        }
        if (code == 38 && extended.firstOrNull == '5') {
          final number = int.tryParse(extended.elementAtOrNull(1) ?? '');
          if (number != null && number < 16) {
            color = AnsiColor.values[number % 8];
          }
        }
    }
  }
  return AnsiStyle(
    color: color,
    bold: bold,
    dim: dim,
    italic: italic,
    underline: underline,
  );
}

/// No more than the first [limit] lines, the text past them is not read.
List<AnsiLine> readAnsiLines(String text, {int? limit}) {
  final lines = <AnsiLine>[];
  var style = AnsiStyle.plain;
  for (int? from = 0; from != null && lines.length != limit;) {
    final end = text.indexOf('\n', from);
    final raw = text.substring(from, end < 0 ? null : end);
    final (line, next) = readAnsiLine(raw, start: style);
    lines.add(line);
    style = next;
    from = end < 0 ? null : end + 1;
  }
  return lines;
}
