import 'package:flutter_test/flutter_test.dart';

import '../../tool/check.dart';

void main() {
  test('a step waits only on steps listed before it', () {
    final seen = <String>{};
    for (final step in steps) {
      expect(<String>[...step.needs, ...step.after], everyElement(isIn(seen)));
      expect(seen.add(step.name), isTrue, reason: '${step.name} twice');
    }
  });

  group('the steps a job asks for', () {
    List<String> names(List<Step>? chosen) =>
        chosen!.map((step) => step.name).toList();

    test('are all of them without a word', () {
      expect(selectSteps(steps, const []), steps);
    });

    test('are the named ones, or all but them', () {
      expect(names(selectSteps(steps, const ['--only', 'tests,android'])), [
        'tests',
        'android',
      ]);
      final rest = names(selectSteps(steps, const ['--skip', 'tests']));
      expect(rest, isNot(contains('tests')));
      expect(rest, hasLength(steps.length - 1));
    });

    test('refuse a step that does not exist', () {
      expect(selectSteps(steps, const ['--only', 'tests,nothing']), isNull);
      expect(selectSteps(steps, const ['--everything']), isNull);
    });
  });

  group('a step the run requires', () {
    test('is named beside the choice of steps', () {
      for (final arguments in const [
        ['--only', 'tests', '--require', 'tests, android'],
        ['--require', 'tests, android', '--only', 'tests'],
      ]) {
        final request = parseArguments(steps, arguments)!;
        expect(request.chosen.single.name, 'tests');
        expect(request.required, ['tests', 'android']);
      }
      expect(parseArguments(steps, const [])!.required, isEmpty);
    });

    test('cannot be left unnamed', () {
      expect(parseArguments(steps, const ['--require']), isNull);
      expect(parseArguments(steps, const ['--require', '']), isNull);
      expect(parseArguments(steps, const ['--require', 'tests,']), isNull);
    });

    test('is reported when it was skipped, left out or never existed', () {
      const ran = Step('ran', 'dart', []);
      const skipped = Step('skipped', 'dart', []);
      const left = Step('left', 'dart', []);

      expect(
        unmetRequirements(
          const ['ran', 'skipped', 'left', 'misspelt'],
          all: const [ran, skipped, left],
          chosen: const [ran, skipped],
          skipped: const {'skipped': 'no Go'},
        ),
        [
          'skipped: skipped, no Go',
          'left: not chosen',
          'misspelt: no such step',
        ],
      );
    });
  });

  group('a run of steps', () {
    const passing = ['--disable-dart-dev', '--version'];

    test('goes on past a step that could not start', () async {
      const all = [
        Step('broken', 'dart', passing, directory: 'no/such/directory'),
        Step('needing', 'dart', passing, needs: ['broken']),
        Step('waiting', 'dart', passing, after: ['broken']),
        Step('apart', 'dart', passing),
      ];
      final written = <String>[];

      final result = await runSteps(
        all,
        chosen: all,
        write: written.add,
      ).timeout(const Duration(seconds: 30));

      expect(result.failed, ['broken']);
      expect(result.skipped, {'needing': 'broken failed'});
      expect(written, contains(contains('ProcessException')));
    });

    test('keeps why a step was skipped, and those that need it', () async {
      final all = [
        Step('tools', 'dart', passing, missing: () => 'no Go'),
        const Step('needing', 'dart', passing, needs: ['tools']),
      ];

      final result = await runSteps(all, chosen: all, write: (_) {});

      expect(result.failed, isEmpty);
      expect(result.skipped, {'tools': 'no Go', 'needing': 'tools skipped'});
    });
  });
}
