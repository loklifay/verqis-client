import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/l10n/cli_strings.g.dart';
import 'package:verqis_client/cli/tui/app.dart';
import 'package:verqis_client/cli/tui/screen.dart';
import 'package:verqis_client/cli/tui/terminal.dart';

import '../cli_fixture.dart';
import 'fake_console.dart';

final class _Probe extends TuiScreen {
  _Probe(this.title, {this.answer, this.next});

  @override
  final String title;

  final Future<TuiOutcome> Function(TuiPress press)? answer;

  final TuiScreen? next;

  int loads = 0;

  @override
  List<TuiRow> get rows => const <TuiRow>[
    TuiRow('One'),
    TuiRow('Two'),
    TuiRow('Three'),
  ];

  @override
  List<String> get hints => const <String>['[q] Close'];

  @override
  Future<void> load() async {
    loads += 1;
  }

  @override
  Future<TuiOutcome> press(TuiPress press) async =>
      await answer?.call(press) ?? TuiOutcome.stay;

  @override
  Future<TuiOutcome> forward() async => switch (next) {
    final TuiScreen screen => TuiOutcome.push(screen),
    null => TuiOutcome.stay,
  };
}

void main() {
  late CliFixture fixture;
  late FakeConsole console;
  late TuiApp app;

  setUp(() {
    fixture = CliFixture();
    console = FakeConsole();
    app = TuiApp(
      terminal: console,
      workspace: fixture.workspace,
      commands: fixture.commands(),
      strings: CliStrings.of('en'),
    );
  });

  tearDown(() async {
    console.dispose();
    await fixture.close();
  });

  String titleOnScreen() => console.screen.first.trim();

  group('the stack of screens', () {
    test('a screen is read before it is drawn', () async {
      final screen = _Probe('First');
      final running = app.run(screen);
      await console.settle();

      expect(screen.loads, 1);
      expect(titleOnScreen(), 'First');

      await console.key(TuiKey.quit);
      await running;
    });

    test('the arrows walk the rows and the right one opens a screen', () async {
      final second = _Probe('Second');
      final first = _Probe('First', next: second);
      final running = app.run(first);
      await console.settle();

      await console.key(TuiKey.down);
      expect(first.cursor, 1);

      await console.key(TuiKey.right);
      expect(titleOnScreen(), 'Second');
      expect(second.loads, 1);

      await console.key(TuiKey.quit);
      await running;
    });

    test('the way back reads the screen it returns to again', () async {
      final first = _Probe('First', next: _Probe('Second'));
      final running = app.run(first);
      await console.settle();

      await console.key(TuiKey.right);
      await console.key(TuiKey.left);

      expect(titleOnScreen(), 'First');
      expect(first.loads, 2);

      await console.key(TuiKey.quit);
      await running;
    });

    test('leaving the first screen ends the run', () async {
      final running = app.run(_Probe('First'));
      await console.settle();

      await console.key(TuiKey.escape);

      await expectLater(running, completes);
    });

    test('a screen that answers with a pop goes back like the arrow', () async {
      final second = _Probe('Second', answer: (press) async => TuiOutcome.pop);
      final running = app.run(_Probe('First', next: second));
      await console.settle();

      await console.key(TuiKey.right);
      await console.letter('x');

      expect(titleOnScreen(), 'First');

      await console.key(TuiKey.quit);
      await running;
    });

    test(
      'a screen that answers with quit ends the run from any depth',
      () async {
        final second = _Probe(
          'Second',
          answer: (press) async => TuiOutcome.quit,
        );
        final running = app.run(_Probe('First', next: second));
        await console.settle();

        await console.key(TuiKey.right);
        await console.letter('x');

        await expectLater(running, completes);
      },
    );
  });

  group('the line at the bottom', () {
    test('what was said stays until the next key', () async {
      final running = app.run(
        _Probe(
          'First',
          answer: (press) async {
            app.say('Saved');
            return TuiOutcome.stay;
          },
        ),
      );
      await console.settle();

      await console.letter('x');
      expect(console.text, contains('Saved'));

      await console.key(TuiKey.down);
      expect(console.text, isNot(contains('Saved')));

      await console.key(TuiKey.quit);
      await running;
    });

    test('a question takes the keys and answers what was typed', () async {
      final answers = <String?>[];
      final running = app.run(
        _Probe(
          'First',
          answer: (press) async {
            answers.add(await app.ask('Name'));
            return TuiOutcome.stay;
          },
        ),
      );
      await console.settle();

      await console.letter('x');
      await console.type('a bc');
      await console.key(TuiKey.backspace);
      expect(console.text, contains('Name: a b▏'));

      await console.key(TuiKey.enter);
      expect(answers, <String?>['a b']);
      expect(console.text, isNot(contains('Name:')));

      await console.key(TuiKey.quit);
      await running;
    });

    test('Escape answers a question with nothing', () async {
      final answers = <String?>[];
      final running = app.run(
        _Probe(
          'First',
          answer: (press) async {
            answers.add(await app.ask('Name', initial: 'kept'));
            return TuiOutcome.stay;
          },
        ),
      );
      await console.settle();

      await console.letter('x');
      expect(console.text, contains('Name: kept▏'));
      await console.key(TuiKey.escape);

      expect(answers, <String?>[null]);

      await console.key(TuiKey.quit);
      await running;
    });

    test(
      'a confirmation is a yes only when the answer starts with y',
      () async {
        final answers = <bool>[];
        final running = app.run(
          _Probe(
            'First',
            answer: (press) async {
              answers.add(await app.confirm('Delete'));
              return TuiOutcome.stay;
            },
          ),
        );
        await console.settle();

        await console.letter('x');
        expect(console.text, contains('Delete [y/n]: ▏'));
        await console.type('Yes');
        await console.key(TuiKey.enter);

        await console.letter('x');
        await console.type('no');
        await console.key(TuiKey.enter);

        expect(answers, <bool>[true, false]);

        await console.key(TuiKey.quit);
        await running;
      },
    );
  });
}
