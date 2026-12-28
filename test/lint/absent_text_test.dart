import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'sources.dart';

final RegExp _letter = RegExp(r'\p{L}', unicode: true);

int _lettersOf(String text) => _letter.allMatches(text).length;

/// Punctuation a part of a text was cut with.
final RegExp _edges = RegExp(r'^[^\p{L}\p{N}]+|[^\p{L}\p{N}]+$', unicode: true);

final RegExp _expect = RegExp(r'(?<![\w$.])expect\s*\(');

/// The finders that take a text, and the place of the text among the arguments.
final RegExp _finder = RegExp(
  r'\bfind\s*\.\s*(text|textContaining|byTooltip|bySemanticsLabel|widgetWithText)\s*\(',
);

/// A text an assertion says is not on the screen.
typedef _Absent = ({int start, String text, bool part});

List<_Absent> _absentIn(DartSource source) {
  final literals = stringLiterals(source.text);
  final absent = <_Absent>[];
  for (final match in source.maskedMatches(_expect, const ['findsNothing'])) {
    final int end = callEnd(source.text, match.end);
    final call = source.masked.substring(match.end, end);
    if (!RegExp(r',\s*findsNothing\b').hasMatch(call)) continue;
    for (final finder in _finder.allMatches(call)) {
      final int open = match.end + finder.end;
      final int close = callEnd(source.text, open);
      final String name = finder.group(1)!;
      for (final literal in literals) {
        if (literal.start < open || literal.end > close) continue;
        final int from = name == 'widgetWithText'
            ? open + source.masked.substring(open, close).indexOf(',') + 1
            : open;
        // A literal inside an expression is an argument of something else.
        if (source.masked.substring(from, literal.start).trim().isNotEmpty) {
          continue;
        }
        final String text = literal.value;
        // A number or a sign is no wording that could have changed.
        if (!text.contains(gap) && _letter.hasMatch(text)) {
          absent.add((
            start: literal.start,
            text: text,
            part: name == 'textContaining',
          ));
        }
        break;
      }
    }
  }
  return absent;
}

/// Every text the application or a test can put on a screen.
final class _Sayable {
  final Set<String> _whole = <String>{};
  final List<({RegExp pattern, int letters})> _patterns = [];
  late final String _joined = _whole.join('\n');

  void addText(String text) {
    if (!text.contains(gap)) {
      _whole.add(text);
      return;
    }
    final parts = text.split(gap);
    _whole.addAll(parts.where((part) => part.length > 2));
    _patterns.add((
      pattern: RegExp(
        '^${parts.map(RegExp.escape).join('.+')}\$',
        dotAll: true,
      ),
      letters: _lettersOf(text),
    ));
  }

  void addMessage(String message) => _formsOf(message).forEach(addText);

  bool holds(_Absent absent) =>
      _whole.contains(absent.text) ||
      (absent.part && _joined.contains(absent.text.replaceAll(_edges, ''))) ||
      _fits(absent.text);

  /// A pattern whose own words are under a third of [text] excuses anything:
  /// «{name} by {author}» takes every sentence with a «by» in it.
  bool _fits(String text) {
    final int letters = _lettersOf(text);
    return _patterns.any(
      (each) => each.letters * 3 >= letters && each.pattern.hasMatch(text),
    );
  }
}

final RegExp _placeholder = RegExp(
  r'\{\s*\w+\s*(?:\}|,\s*(plural|select)\s*,)',
);

/// [callEnd] reads the apostrophe of a message as the start of a string.
int _closing(String message, int open) {
  var depth = 0;
  for (var index = open; index < message.length; index++) {
    if (message[index] == '{') depth++;
    if (message[index] == '}' && --depth == 0) return index;
  }
  throw FormatException('a branch without an end', message, open);
}

/// The texts [message] comes out as, one for each branch of a plural.
List<String> _formsOf(String message) {
  final RegExpMatch? match = _placeholder.firstMatch(message);
  if (match == null) return <String>[message];
  final String before = message.substring(0, match.start);
  if (match.group(1) == null) {
    return <String>[
      for (final String rest in _formsOf(message.substring(match.end)))
        '$before$gap$rest',
    ];
  }
  final branches = <String>[];
  var index = match.end;
  while (true) {
    final int open = message.indexOf('{', index);
    final int close = message.indexOf('}', index);
    if (open < 0 || close < open) {
      index = close + 1;
      break;
    }
    final int end = _closing(message, open);
    branches.add(message.substring(open + 1, end).replaceAll('#', gap));
    index = end + 1;
  }
  return <String>[
    for (final String branch in branches.expand(_formsOf))
      for (final String rest in _formsOf(message.substring(index)))
        '$before$branch$rest',
  ];
}

List<String> _unsayable(Iterable<DartSource> tests, _Sayable sayable) {
  final absent = <DartSource, List<_Absent>>{
    for (final source in tests) source: _absentIn(source),
  };
  for (final MapEntry(key: source, value: found) in absent.entries) {
    final asserted = <int>{for (final text in found) text.start};
    for (final literal in stringLiterals(source.text)) {
      if (asserted.contains(literal.start)) continue;
      sayable.addText(literal.value);
    }
  }
  return <String>[
    for (final MapEntry(key: source, value: found) in absent.entries)
      for (final text in found)
        if (!sayable.holds(text)) "${source.at(text.start)} '${text.text}'",
  ];
}

List<String> _unsayableIn(String text, {List<String> messages = const []}) {
  final sayable = _Sayable();
  messages.forEach(sayable.addMessage);
  return _unsayable([DartSource('f.dart', text)], sayable);
}

void main() {
  test('a text said to be absent is one that could be there', () {
    final sayable = _Sayable();
    for (final file in Directory('lib/l10n').listSync().whereType<File>()) {
      if (!file.path.endsWith('.arb')) continue;
      final arb = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
      for (final MapEntry(:key, :value) in arb.entries) {
        if (!key.startsWith('@') && value is String) sayable.addMessage(value);
      }
    }
    for (final source in dartSources(const ['lib'])) {
      for (final literal in stringLiterals(source.text)) {
        sayable.addText(literal.value);
      }
    }

    final found = _unsayable(
      dartSources(const ['test'])
          .where((source) => !source.path.startsWith('test/lint/')),
      sayable,
    );

    expect(found, isEmpty, reason: found.join('\n'));
  });

  group('the scan', () {
    test('names a text no message says any more', () {
      const text = "expect(find.text('Old title'), findsNothing);";

      expect(_unsayableIn(text), ["f.dart:1 'Old title'"]);
      expect(_unsayableIn(text, messages: ['Old title']), isEmpty);
    });

    test('names it for every finder that takes a text', () {
      expect(
        _unsayableIn('''
expect(find.textContaining('gone one'), findsNothing);
expect(find.byTooltip('gone two'), findsNothing);
expect(find.bySemanticsLabel('gone three'), findsNothing);
expect(
  find.descendant(
    of: find.byType(Card),
    matching: find.widgetWithText(AppButton, 'gone four'),
  ),
  findsNothing,
  reason: 'why',
);
'''),
        hasLength(4),
      );
    });

    test('does not take a second absence for a proof of the first', () {
      const line = "expect(find.text('Old title'), findsNothing);";

      expect(_unsayableIn('$line\n$line'), hasLength(2));
    });

    test('takes the text a test puts on the screen itself', () {
      expect(
        _unsayableIn(r'''
open(servers: ['Paris', for (final n in all) 'site$n.example']);
expect(find.text('Paris'), findsNothing);
expect(find.textContaining('Paris,'), findsNothing);
expect(find.text('site10.example'), findsNothing);
'''),
        isEmpty,
      );
    });

    test('fills the placeholders and the plurals of a message', () {
      const rules =
          '{count, plural, =1{1 rule} other{{count} rules}} of {name}';

      expect(
        _unsayableIn(
          '''
expect(find.text('1 rule of Paris'), findsNothing);
expect(find.text('7 rules of Paris'), findsNothing);
''',
          messages: [rules],
        ),
        isEmpty,
      );
      expect(
        _unsayableIn(
          "expect(find.text('7 rules in Paris'), findsNothing);",
          messages: [rules],
        ),
        hasLength(1),
      );
    });

    test('lets a message of little but placeholders prove nothing', () {
      expect(
        _unsayableIn(
          "expect(find.text('Old title'), findsNothing);",
          messages: ['{name} · {address}'],
        ),
        hasLength(1),
      );
      expect(
        _unsayableIn(
          "expect(find.text('Rules by name are idle'), findsNothing);",
          messages: ['{name} by {author}'],
        ),
        hasLength(1),
      );
    });

    test('leaves a present text, a number and a name alone', () {
      expect(
        _unsayableIn('''
expect(find.text('No such title'), findsOneWidget);
expect(find.text('51414'), findsNothing);
expect(find.text(l10n.title), findsNothing);
'''),
        isEmpty,
      );
    });
  });
}
