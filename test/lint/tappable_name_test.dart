import 'package:flutter_test/flutter_test.dart';

import 'sources.dart';

/// Anything that answers a tap needs a name. The unit is the widget class: a
/// `Tooltip` or `Semantics` is usually put around a local afterwards.
final RegExp _tappable = RegExp(
  r'(?<![\w$])(?:GestureDetector|InkWell|InkResponse)(?:\.\w+)? *\(',
);

/// Where a class begins. A tappable belongs to the last one declared above it.
final RegExp _classHead = RegExp(
  r'^(?:(?:abstract|base|final|sealed|mixin|interface) +)*class +(\w+)',
  multiLine: true,
);

/// A name, in any of the ways this tree writes one.
final RegExp _name = RegExp(
  r'(?<![\w$])(?:Text|PrivateText|SelectableText|Semantics|Tooltip'
  r'|ExcludeSemantics|MergeSemantics)(?:\.\w+)? *\(|'
  r'(?<![\w$])(?:title|label|tooltip|message|semanticLabel|semanticsLabel)'
  r' *:',
);

/// A class that is handed a widget cannot name it: whoever passed it in did.
final RegExp _passesThrough = RegExp(r'final +(?:List<)?Widget\b');

/// A `State` builds what its widget was handed, so the widget's fields count.
final RegExp _stateOf = RegExp(r'extends +State<(\w+)>');

/// What names whatever it is put around.
final RegExp _wrapper = RegExp(
  r'(?<![\w$])(?:Semantics|Tooltip|ExcludeSemantics|MergeSemantics)'
  r'(?:\.\w+)? *\(',
);

typedef _Span = ({int start, int end});

/// Every such wrapper's span. A `Semantics` counts only where it has a label.
List<_Span> _wrappers(String text) {
  final spans = <_Span>[];
  for (final RegExpMatch match in _wrapper.allMatches(text)) {
    final String head = match.group(0)!;
    final Set<String> named = argumentNames(text, match.end);
    if (head.startsWith('Semantics') && !named.contains('label')) continue;
    if (head.startsWith('Tooltip') && !named.contains('message')) continue;
    spans.add((start: match.start, end: callEnd(text, match.end)));
  }
  return spans;
}

/// The class [offset] falls in, as the text between its head and the next.
String _classAt(String text, List<RegExpMatch> heads, int offset) {
  final String own = _classText(text, heads, offset);
  final String? widget = _stateOf.firstMatch(own)?.group(1);
  for (final RegExpMatch head in heads) {
    if (head.group(1) == widget) {
      return '$own${_classText(text, heads, head.start)}';
    }
  }
  return own;
}

String _classText(String text, List<RegExpMatch> heads, int offset) {
  RegExpMatch? enclosing;
  for (final RegExpMatch head in heads) {
    if (head.start > offset) {
      return text.substring(enclosing?.start ?? 0, head.start);
    }
    enclosing = head;
  }
  return text.substring(enclosing?.start ?? 0);
}

List<String> _nameless(DartSource source) {
  final String text = source.text;
  final List<RegExpMatch> heads = _classHead.allMatches(text).toList();
  List<_Span>? wrappers;
  final nameless = <String>[];
  for (final RegExpMatch match in _tappable.allMatches(text)) {
    final List<String> arguments = callArguments(text, match.end);
    // A declaration, not a call: its first argument opens a brace.
    if (arguments.first.trimLeft().startsWith('{')) continue;

    final Set<String> named = argumentNames(text, match.end);
    if (!named.contains('onTap')) continue;
    if (arguments.any(
      (argument) => argument.contains('excludeFromSemantics: true'),
    )) {
      continue;
    }

    if (named.contains('child')) {
      final String enclosing = _classAt(text, heads, match.start);
      if (_name.hasMatch(enclosing) || _passesThrough.hasMatch(enclosing)) {
        continue;
      }
    } else {
      // Nothing inside it can name it, so only a wrapper around it can.
      final int end = callEnd(text, match.end);
      wrappers ??= _wrappers(text);
      if (wrappers.any((span) => span.start < match.start && span.end > end)) {
        continue;
      }
    }
    nameless.add('${source.at(match.start)} ${match.group(0)!.trim()}');
  }
  return nameless;
}

List<String> _namelessIn(String text) => _nameless(DartSource('f.dart', text));

void main() {
  test('every tappable widget carries a name', () {
    final nameless = <String>[
      for (final DartSource source in dartSources(const <String>['lib']))
        ..._nameless(source),
    ];

    expect(nameless, isEmpty, reason: nameless.join('\n'));
  });

  group('the scan', () {
    test('names a class whose only tappable is a glyph', () {
      expect(
        _namelessIn('''
class _Close extends StatelessWidget {
  @override
  Widget build(BuildContext context) => InkResponse(
    onTap: _dismiss,
    child: const Icon(AppIcons.close),
  );
}
'''),
        <String>['f.dart:3 InkResponse('],
      );
    });

    test('takes a line of text in the same class as the name', () {
      expect(
        _namelessIn('''
class _Row extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final label = Text(title);
    return InkWell(onTap: _open, child: label);
  }
}
'''),
        isEmpty,
      );
    });

    test('takes a label put around it in the same class', () {
      expect(
        _namelessIn('''
class _Mark extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final mark = GestureDetector(onTap: _pick, child: const Icon(a));
    return Semantics(label: l10n.commonCopy, child: mark);
  }
}
'''),
        isEmpty,
      );
    });

    test('does not take a name from the class next door', () {
      expect(
        _namelessIn('''
class _Named extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Text(title);
}

class _Blank extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      GestureDetector(onTap: _pick, child: const Icon(a));
}
'''),
        <String>['f.dart:9 GestureDetector('],
      );
    });

    test('a state takes what its widget was handed', () {
      expect(
        _namelessIn('''
class Target extends StatefulWidget {
  final Widget Function(BuildContext context) builder;
}

class _TargetState extends State<Target> {
  @override
  Widget build(BuildContext context) =>
      GestureDetector(onTap: _pick, child: widget.builder(context));
}
'''),
        isEmpty,
      );
    });

    test('a tap with nothing inside it is named by nobody', () {
      expect(
        _namelessIn('''
class _Scrim extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Text(title),
      GestureDetector(behavior: HitTestBehavior.opaque, onTap: _dismiss),
    ],
  );
}
'''),
        <String>['f.dart:6 GestureDetector('],
      );
    });

    test('unless a label is put around that one', () {
      expect(
        _namelessIn('''
class _Scrim extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Semantics(
    label: l10n.commonClose,
    child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: _dismiss),
  );
}
'''),
        isEmpty,
      );
    });

    test('a silenced control is answered for by the row around it', () {
      expect(
        _namelessIn('''
class _Mark extends StatelessWidget {
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: _toggle,
    excludeFromSemantics: true,
    child: const Icon(a),
  );
}
'''),
        isEmpty,
      );
    });

    test('a class handed a widget does not answer for its name', () {
      expect(
        _namelessIn('''
class _Wrapper extends StatelessWidget {
  const _Wrapper({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(onTap: onTap, child: child);
}
'''),
        isEmpty,
      );
    });

    test('leaves a tappable with nothing to tap alone', () {
      expect(
        _namelessIn('''
class _Menu extends StatelessWidget {
  @override
  Widget build(BuildContext context) =>
      GestureDetector(onLongPress: _menu, child: const Icon(a));
}
'''),
        isEmpty,
      );
    });

    test('reads a bracket inside a string as text', () {
      expect(
        _namelessIn('''
class _Copy extends StatelessWidget {
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: _copy,
    child: Tooltip(message: 'Copy (everything)', child: Icon(a)),
  );
}
'''),
        isEmpty,
      );
    });

    test('leaves a declaration of one alone', () {
      expect(
        _namelessIn('''
class AppTap extends StatelessWidget {
  const AppTap({required this.onTap, super.key});
}
'''),
        isEmpty,
      );
    });
  });
}
