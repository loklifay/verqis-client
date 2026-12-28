import 'package:flutter_test/flutter_test.dart';

import 'sources.dart';

/// `AnimatedSize` breaks its layout at the zero duration reduced motion gives
/// `context.motion`. A block folds through `AppReveal`.
final RegExp _sized = RegExp(r'(?<![\w$])AnimatedSize *\(');

List<String> _folds(DartSource source) => [
  for (final RegExpMatch match in source.maskedMatches(_sized, const <String>[
    'AnimatedSize',
  ]))
    '${source.at(match.start)} ${match.group(0)!.trim()}',
];

List<String> _foldsIn(String text) => _folds(DartSource('f.dart', text));

void main() {
  test('a block folds through AppReveal, not AnimatedSize', () {
    final folds = <String>[
      for (final DartSource source in dartSources(const <String>['lib']))
        ..._folds(source),
    ];

    expect(folds, isEmpty, reason: folds.join('\n'));
  });

  group('the scan', () {
    test('names an animated size', () {
      expect(
        _foldsIn('''
AnimatedSize(duration: motion.menu, child: body)
'''),
        <String>['f.dart:1 AnimatedSize('],
      );
    });

    test('leaves the reveal and longer names alone', () {
      expect(
        _foldsIn('''
AppReveal(child: body)
_AnimatedSize(child: body)
AnimatedSizeTransition(child: body)
'''),
        isEmpty,
      );
    });

    test('reads a name inside a comment or a string as text', () {
      expect(
        _foldsIn('''
// An AnimatedSize( here would break.
const hint = 'AnimatedSize(';
'''),
        isEmpty,
      );
    });
  });
}
