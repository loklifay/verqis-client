import 'package:flutter_test/flutter_test.dart';

import 'sources.dart';

final RegExp _button = RegExp(r'(?<![\w$])(?:App)?IconButton(?:\.\w+)? *\(');

List<String> _nameless(DartSource source) {
  final nameless = <String>[];
  for (final RegExpMatch match in _button.allMatches(source.text)) {
    final List<String> arguments = callArguments(source.text, match.end);
    if (arguments.first.trimLeft().startsWith('{')) continue;
    if (argumentNames(source.text, match.end).contains('tooltip')) continue;
    nameless.add('${source.at(match.start)} ${match.group(0)!.trim()}');
  }
  return nameless;
}

List<String> _namelessIn(String text) => _nameless(DartSource('f.dart', text));

void main() {
  test('every icon button carries a tooltip', () {
    final nameless = <String>[
      for (final DartSource source in dartSources(const <String>['lib']))
        ..._nameless(source),
    ];

    expect(nameless, isEmpty, reason: nameless.join('\n'));
  });

  group('the scan', () {
    test('names a button with nothing but a glyph', () {
      expect(
        _namelessIn('''
IconButton(
  icon: const Icon(AppIcons.copy),
  onPressed: _copy,
)
'''),
        <String>['f.dart:1 IconButton('],
      );
    });

    test('takes a tooltip of this call and not of a nested one', () {
      expect(
        _namelessIn('''
IconButton(
  icon: AppGlyph(mark: _mark, tooltip: l10n.commonCopy),
  onPressed: _copy,
)
'''),
        <String>['f.dart:1 IconButton('],
      );

      expect(
        _namelessIn('''
IconButton(
  icon: AppGlyph(mark: _mark),
  tooltip: l10n.commonCopy,
  onPressed: _copy,
)
'''),
        isEmpty,
      );
    });

    test('reads a bracket inside a string as text', () {
      expect(
        _namelessIn('''
IconButton(
  icon: const Icon(AppIcons.copy),
  tooltip: 'Copy (everything)',
  onPressed: _copy,
)
'''),
        isEmpty,
      );
    });

    test('does not end an argument on a comma inside a comment', () {
      expect(
        _namelessIn('''
IconButton(
  icon: const Icon(AppIcons.copy),
  // Named here, not on the glyph, which is a widget of its own.
  tooltip: l10n.commonCopy,
  onPressed: _copy,
)
'''),
        isEmpty,
      );
    });

    test('sees the named constructors too', () {
      expect(
        _namelessIn('''
IconButton.filled(icon: const Icon(AppIcons.add), onPressed: _add)
'''),
        <String>['f.dart:1 IconButton.filled('],
      );
    });

    test('leaves a declaration of one alone', () {
      expect(
        _namelessIn('''
class AppIconButton extends StatelessWidget {
  const AppIconButton({required this.icon, required this.tooltip, super.key});
}
'''),
        isEmpty,
      );
    });

    test('is not fooled by a longer name', () {
      expect(
        _namelessIn('''
WindowIconButton(icon: const Icon(AppIcons.close), onPressed: _close)
'''),
        isEmpty,
      );
    });
  });
}
