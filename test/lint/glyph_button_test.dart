import 'package:flutter_test/flutter_test.dart';

import 'sources.dart';

/// Both lay a disc of ink under a bare glyph.
/// `AppGlyphButton` lights the glyph and is the one place allowed to build on
/// `InkResponse`.
final RegExp _disc = RegExp(
  r'(?<![\w$])(?:IconButton(?:\.\w+)?|InkResponse) *\(',
);

const List<String> _names = <String>['IconButton', 'InkResponse'];

const String _home = 'lib/shared/widgets/app_glyph_button.dart';

List<String> _discs(DartSource source) {
  if (source.path.replaceAll(r'\', '/') == _home) return const [];
  return [
    for (final RegExpMatch match in source.maskedMatches(_disc, _names))
      '${source.at(match.start)} ${match.group(0)!.trim()}',
  ];
}

List<String> _discsIn(String text) => _discs(DartSource('f.dart', text));

void main() {
  test('a bare glyph is pressed through AppGlyphButton', () {
    final discs = <String>[
      for (final DartSource source in dartSources(const <String>['lib']))
        ..._discs(source),
    ];

    expect(discs, isEmpty, reason: discs.join('\n'));
  });

  group('the scan', () {
    test('names a material icon button and a bare ink response', () {
      expect(
        _discsIn('''
IconButton(icon: const Icon(AppIcons.copy), onPressed: _copy)
InkResponse(onTap: _copy, child: glyph)
IconButton.filled(icon: const Icon(AppIcons.add), onPressed: _add)
'''),
        <String>[
          'f.dart:1 IconButton(',
          'f.dart:2 InkResponse(',
          'f.dart:3 IconButton.filled(',
        ],
      );
    });

    test('leaves the system buttons and longer names alone', () {
      expect(
        _discsIn('''
AppIconButton(icon: AppIcons.copy, tooltip: copy, onPressed: _copy)
_IconButton(spec: spec)
InkWell(onTap: _open, child: row)
'''),
        isEmpty,
      );
    });

    test('reads a name inside a comment or a string as text', () {
      expect(
        _discsIn('''
// An IconButton( here would lay a disc.
const hint = 'InkResponse(';
'''),
        isEmpty,
      );
    });
  });
}
