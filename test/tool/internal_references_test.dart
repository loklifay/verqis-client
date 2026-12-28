import 'package:flutter_test/flutter_test.dart';

import '../../tool/internal_references.dart';

void main() {
  test('an ADR named anywhere on a line is found', () {
    expect(
      internalReferences(
        '/// Sealed for a file. ADR-086\n'
        '// as decided (ADR‑017), the paths stay\n'
        'final x = 1;',
      ),
      <String>[
        '1: /// Sealed for a file. ADR-086',
        '2: // as decided (ADR‑017), the paths stay',
      ],
    );
  });

  test(
    'a page of the documentation is found, a markdown file elsewhere is not',
    () {
      expect(
        internalReferences(
          '// see docs/build.md §3\n'
          '// beside ../docs/runs.md\n'
          '// the README.md and assets/docs.md\n'
          '// a path like third_party/docs/x.md',
        ),
        <String>['1: // see docs/build.md §3', '2: // beside ../docs/runs.md'],
      );
    },
  );

  test('a reference on the last line keeps its number', () {
    expect(internalReferences('one\n\n// ADR-086'), <String>['3: // ADR-086']);
    expect(internalReferences('one\n\n// docs/runs.md'), <String>[
      '3: // docs/runs.md',
    ]);
  });

  test('an ADR-shaped word without a number is not a reference', () {
    expect(
      internalReferences('// ADRs live elsewhere; ADR-1 is no number'),
      isEmpty,
    );
  });
}
