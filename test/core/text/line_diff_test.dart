import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/text/line_diff.dart';

const DiffLine _skipped = (kind: DiffLineKind.skipped, text: '');

DiffLine _same(String text) => (kind: DiffLineKind.same, text: text);
DiffLine _removed(String text) => (kind: DiffLineKind.removed, text: text);
DiffLine _added(String text) => (kind: DiffLineKind.added, text: text);

List<String> _numbered(int count) => [for (var i = 0; i < count; i++) '$i'];

void main() {
  test('nothing changed is nothing to show', () {
    expect(lineDiff(_numbered(20), _numbered(20)), isEmpty);
  });

  test('one changed line keeps three unchanged ones on either side', () {
    final after = _numbered(20)..[10] = 'ten';

    expect(lineDiff(_numbered(20), after), [
      _skipped,
      _same('7'),
      _same('8'),
      _same('9'),
      _removed('10'),
      _added('ten'),
      _same('11'),
      _same('12'),
      _same('13'),
      _skipped,
    ]);
  });

  test('changes close together share their context', () {
    final after = _numbered(20)
      ..[5] = 'five'
      ..[9] = 'nine';

    final lines = lineDiff(_numbered(20), after)!;

    expect(
      lines.where((line) => line.kind == DiffLineKind.skipped),
      hasLength(2),
    );
    expect(lines.map((line) => line.text), containsAllInOrder(['6', '7', '8']));
  });

  test('a block pasted in is added whole', () {
    final after = [
      ..._numbered(5),
      'a',
      'b',
      ..._numbered(5).map((i) => 'x$i'),
    ];
    final before = [..._numbered(5), ..._numbered(5).map((i) => 'x$i')];

    expect(lineDiff(before, after, context: 0), [
      _skipped,
      _added('a'),
      _added('b'),
      _skipped,
    ]);
  });

  test('a single long region passes a limit the search would not', () {
    final after = [..._numbered(2), ..._numbered(5000).map((i) => 'new$i')];

    expect(lineDiff(_numbered(2), after, maxEdits: 10), hasLength(5002));
  });

  test('scattered changes past the limit are not searched', () {
    final before = _numbered(200);
    final after = [
      for (final line in before) int.parse(line).isEven ? line : 'x',
    ];

    expect(lineDiff(before, after, maxEdits: 50), isNull);
  });

  test('every answer puts both texts back together', () {
    final random = Random(17);
    for (var round = 0; round < 200; round++) {
      const alphabet = ['a', 'b', 'c', 'd'];
      List<String> text() => [
        for (var i = random.nextInt(30); i > 0; i--)
          alphabet[random.nextInt(alphabet.length)],
      ];
      final before = text();
      final after = text();

      final lines = lineDiff(before, after, context: 1 << 20)!;

      expect([
        for (final line in lines)
          if (line.kind != DiffLineKind.added) line.text,
      ], before);
      expect([
        for (final line in lines)
          if (line.kind != DiffLineKind.removed) line.text,
      ], after);
    }
  });

  test('the answer is the shortest edit', () {
    final lines = lineDiff(
      ['a', 'b', 'c', 'a', 'b', 'b', 'a'],
      ['c', 'b', 'a', 'b', 'a', 'c'],
      context: 100,
    )!;

    expect(lines.where((line) => line.kind != DiffLineKind.same), hasLength(5));
  });
}
