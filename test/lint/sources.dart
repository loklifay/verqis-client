import 'dart:io';

/// A Dart file read whole, with its path spelled the way a finding quotes it.
class DartSource {
  DartSource(this.path, this.text);

  final String path;
  final String text;

  /// [maskedOf] the text, worked out once however many scans ask.
  late final String masked = maskedOf(text);

  /// The matches of [pattern] in the masked code. A file that spells none of
  /// [names] cannot match, since masking only blanks characters, so it is not
  /// masked at all.
  Iterable<RegExpMatch> maskedMatches(RegExp pattern, List<String> names) =>
      names.any(text.contains) ? pattern.allMatches(masked) : const [];

  String at(int offset) =>
      '$path:${text.substring(0, offset).split('\n').length}';
}

/// The code of a file: comments and string text dropped, interpolations kept,
/// since `'$name'` asks for the name.
String codeOf(String text) {
  final code = StringBuffer();
  var index = 0;
  while (index < text.length) {
    final String char = text[index];
    if (char == '/' && text.startsWith('//', index)) {
      final int line = text.indexOf('\n', index);
      index = line == -1 ? text.length : line;
      continue;
    }
    if (char == '/' && text.startsWith('/*', index)) {
      final int end = text.indexOf('*/', index + 2);
      index = end == -1 ? text.length : end + 2;
      continue;
    }
    if (char == "'" || char == '"') {
      index = _pastString(text, index, code);
      continue;
    }
    code.write(char);
    index += 1;
  }
  return code.toString();
}

/// Comments and string literals blanked at the same length and on the same
/// lines, so an offset found in it is an offset in [text].
String maskedOf(String text) {
  final masked = StringBuffer();
  void blank(int start, int end) {
    for (var index = start; index < end; index++) {
      masked.write(text[index] == '\n' ? '\n' : ' ');
    }
  }

  var index = 0;
  while (index < text.length) {
    final String char = text[index];
    final int pastComment = _pastComment(text, index);
    if (pastComment != index) {
      blank(index, pastComment);
      index = pastComment;
      continue;
    }
    if (char == "'" || char == '"') {
      final int end = pastString(text, index);
      blank(index, end);
      index = end;
      continue;
    }
    masked.write(char);
    index += 1;
  }
  return masked.toString();
}

/// The index just past the string literal that starts at [start].
int pastString(String text, int start) =>
    _pastString(text, start, StringBuffer());

/// Stands for what a text takes in when the program runs.
const String gap = '\u0000';

/// A string literal as the program reads it, adjacent ones joined and each
/// interpolation a [gap].
typedef StringLiteral = ({int start, int end, String value});

/// The string literals of the code in [text], comments left out.
List<StringLiteral> stringLiterals(String text) {
  final literals = <StringLiteral>[];
  var index = 0;
  while (index < text.length) {
    final int pastComment = _pastComment(text, index);
    if (pastComment != index) {
      index = pastComment;
      continue;
    }
    if (text[index] != "'" && text[index] != '"') {
      index += 1;
      continue;
    }
    final int end = pastString(text, index);
    final String value = _valueOf(text, index, end);
    if (literals.lastOrNull case final previous?
        when _joined.hasMatch(text.substring(previous.end, index))) {
      literals.last = (
        start: previous.start,
        end: end,
        value: '${previous.value}$value',
      );
    } else {
      literals.add((start: index, end: end, value: value));
    }
    index = end;
  }
  return literals;
}

/// What may stand between adjacent literals, the `r` of a raw one included.
final RegExp _joined = RegExp(r'^\s+r?$');

final RegExp _escape = RegExp(
  r'\\(?:u\{([0-9a-fA-F]+)\}|u([0-9a-fA-F]{4})|x([0-9a-fA-F]{2})|([\s\S]))',
);

String _valueOf(String text, int start, int end) {
  final int quotes = text.startsWith(text[start] * 3, start) ? 3 : 1;
  if (end - start < quotes * 2) return '';
  final String body = text.substring(start + quotes, end - quotes);
  if (start > 0 && text[start - 1] == 'r') return body;
  final value = StringBuffer();
  var index = 0;
  while (index < body.length) {
    if (body[index] == r'$') {
      final int past = _pastInterpolation(body, index, StringBuffer());
      value.write(past == index + 1 ? r'$' : gap);
      index = past;
      continue;
    }
    final int past = index + (body[index] == r'\' ? 2 : 1);
    final Match? escape = _escape.matchAsPrefix(body, index);
    value.write(escape == null ? body[index] : _unescaped(escape));
    index = escape?.end ?? past;
  }
  return value.toString();
}

String _unescaped(Match match) {
  final String? code = match.group(1) ?? match.group(2) ?? match.group(3);
  if (code != null) return String.fromCharCode(int.parse(code, radix: 16));
  return switch (match.group(4)!) {
    'n' => '\n',
    't' => '\t',
    'r' => '\r',
    final String other => other,
  };
}

int _pastString(String text, int start, StringBuffer code) {
  final String quote = text[start];
  final String closing = text.startsWith(quote * 3, start) ? quote * 3 : quote;
  final bool raw = start > 0 && text[start - 1] == 'r';
  var index = start + closing.length;
  while (index < text.length) {
    if (text.startsWith(closing, index)) return index + closing.length;
    if (!raw && text[index] == r'\') {
      index += 2;
      continue;
    }
    if (!raw && text[index] == r'$') {
      index = _pastInterpolation(text, index, code);
      continue;
    }
    index += 1;
  }
  return text.length;
}

int _pastInterpolation(String text, int start, StringBuffer code) {
  code.write(' ');
  if (!text.startsWith(r'${', start)) {
    final RegExpMatch? name = RegExp(r'^[A-Za-z_]\w*')
        .firstMatch(text.substring(start + 1));
    if (name == null) return start + 1;
    code.write(name.group(0));
    return start + 1 + name.end;
  }
  var depth = 0;
  var index = start + 1;
  while (index < text.length) {
    if (text[index] == '{') depth += 1;
    if (text[index] == '}') {
      depth -= 1;
      if (depth == 0) {
        code.write(text.substring(start + 2, index));
        return index + 1;
      }
    }
    index += 1;
  }
  return text.length;
}

/// The index just past the comment that starts at [start], or [start] itself
/// where none does. A comma inside one is prose, and so is a bracket.
int _pastComment(String text, int start) {
  if (text.startsWith('//', start)) {
    final int line = text.indexOf('\n', start);
    return line == -1 ? text.length : line;
  }
  if (text.startsWith('/*', start)) {
    final int end = text.indexOf('*/', start + 2);
    return end == -1 ? text.length : end + 2;
  }
  return start;
}

/// The index of the bracket closing the call opened just before [open].
/// Brackets in strings, comments and nested calls are skipped.
int callEnd(String text, int open) {
  var depth = 1;
  var index = open;
  while (index < text.length) {
    final String char = text[index];
    if (char == "'" || char == '"') {
      index = pastString(text, index);
      continue;
    }
    if (char == '/') {
      final int past = _pastComment(text, index);
      if (past != index) {
        index = past;
        continue;
      }
    }
    if (char == '(' || char == '[' || char == '{') depth += 1;
    if (char == ')' || char == ']' || char == '}') {
      depth -= 1;
      if (depth == 0) return index;
    }
    index += 1;
  }
  return text.length;
}

/// The arguments of that call, comments dropped so each starts with its name.
List<String> callArguments(String text, int open) {
  final segments = <String>[];
  final buffer = StringBuffer();
  var depth = 1;
  var index = open;
  while (index < text.length) {
    final String char = text[index];
    if (char == "'" || char == '"') {
      final int past = pastString(text, index);
      buffer.write(text.substring(index, past));
      index = past;
      continue;
    }
    if (char == '/') {
      final int past = _pastComment(text, index);
      if (past != index) {
        index = past;
        continue;
      }
    }
    if (char == '(' || char == '[' || char == '{') depth += 1;
    if (char == ')' || char == ']' || char == '}') {
      depth -= 1;
      if (depth == 0) break;
    }
    if (char == ',' && depth == 1) {
      segments.add(buffer.toString());
      buffer.clear();
    } else {
      buffer.write(char);
    }
    index += 1;
  }
  segments.add(buffer.toString());
  return segments;
}

/// The names the call gives its own arguments, nested calls left out.
final RegExp _argumentName = RegExp(r'^\s*(\w+):');

Set<String> argumentNames(String text, int open) => <String>{
  for (final String argument in callArguments(text, open))
    ?_argumentName.firstMatch(argument)?.group(1),
};

bool isGenerated(String path) =>
    path.endsWith('.g.dart') || path.startsWith('lib/l10n/app_localizations');

List<DartSource> dartSources(Iterable<String> roots, {bool generated = false}) {
  final sources = <DartSource>[];
  for (final root in roots) {
    final int before = sources.length;
    for (final entity in Directory(root).listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll(r'\', '/');
      if (!generated && isGenerated(path)) continue;
      sources.add(DartSource(path, entity.readAsStringSync()));
    }
    if (sources.length == before) {
      throw StateError(
        'no Dart file under $root: a scan that reads nothing '
        'passes, so say so instead',
      );
    }
  }
  sources.sort((first, second) => first.path.compareTo(second.path));
  return sources;
}
