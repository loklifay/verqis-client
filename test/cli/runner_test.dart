import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/l10n/cli_strings.g.dart';
import 'package:verqis_client/cli/result.dart';
import 'package:verqis_client/cli/runner.dart';
import 'package:verqis_client/cli/tui/terminal.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';

import '../data/until.dart';
import 'cli_fixture.dart';
import 'tui/fake_console.dart';

void main() {
  group('a length of time', () {
    test('a bare number is minutes, which is what a pause is asked in', () {
      expect(parseCliDuration('30'), const Duration(minutes: 30));
    });

    test('every unit is understood', () {
      expect(parseCliDuration('90s'), const Duration(seconds: 90));
      expect(parseCliDuration('30m'), const Duration(minutes: 30));
      expect(parseCliDuration('2h'), const Duration(hours: 2));
      expect(parseCliDuration('1d'), const Duration(days: 1));
    });

    test('parts add up', () {
      expect(parseCliDuration('1h30m'), const Duration(minutes: 90));
    });

    test('what is not a length of time is refused', () {
      expect(parseCliDuration(null), isNull);
      expect(parseCliDuration(''), isNull);
      expect(parseCliDuration('soon'), isNull);
      expect(parseCliDuration('0'), isNull);
      expect(parseCliDuration('0m'), isNull);
      expect(parseCliDuration('30m please'), isNull);
      expect(parseCliDuration('x30m'), isNull);
    });
  });

  group('a command line', () {
    final english = CliStrings.of('en');

    late CliFixture fixture;
    late StringBuffer out;
    late StringBuffer errors;

    setUp(() {
      fixture = CliFixture();
      out = StringBuffer();
      errors = StringBuffer();
    });

    tearDown(() => fixture.close());

    Future<int> run(
      List<String> arguments, {
      FakeConsole? console,
      String language = 'en',
    }) => runCliWith(
      arguments,
      workspace: fixture.workspace,
      out: out,
      errors: errors,
      openConsole: () => console,
      systemLanguage: language,
    );

    test('watch --json is one object per line and ends with Ctrl+C', () async {
      final interrupted = until(
        'the first state',
        () => out.toString().contains('\n'),
      );

      final code = await runCliWith(
        const <String>['watch', '--json'],
        workspace: fixture.workspace,
        out: out,
        errors: errors,
        openConsole: () => null,
        systemLanguage: 'en',
        interrupted: interrupted,
      );

      expect(code, CliExit.ok);
      final lines = const LineSplitter().convert(out.toString());
      expect(lines, isNotEmpty);
      for (final line in lines) {
        expect(
          (jsonDecode(line) as Map<String, Object?>)['state'],
          'disconnected',
        );
      }
    });

    test('no command at all is the help', () async {
      expect(await run(const <String>[]), CliExit.ok);
      expect(out.toString(), startsWith(english.cliUsage));
    });

    test('--help wins over the command it comes with', () async {
      expect(await run(const <String>['status', '--help']), CliExit.ok);

      expect(out.toString(), startsWith(english.cliUsage));
      expect(fixture.service.sockets, isEmpty);
    });

    test('an unknown command is a usage error on the error stream', () async {
      expect(await run(const <String>['launch']), CliExit.usage);

      expect(out.toString(), isEmpty);
      expect(
        errors.toString(),
        contains(english.cliUnknownCommand(name: 'launch')),
      );
    });

    test('a short name reaches the same command as the long one', () async {
      expect(await run(const <String>['down']), CliExit.ok);

      expect(out.toString(), contains(english.cliNothingToDisconnect));
    });

    test('--json prints what the command found instead of its lines', () async {
      expect(await run(const <String>['servers', '--json']), CliExit.ok);

      final printed = jsonDecode(out.toString()) as Map<String, Object?>;
      expect(printed['servers'], hasLength(2));
    });

    test('the config prints as a document either way', () async {
      expect(await run(const <String>['config']), CliExit.ok);
      final plain = jsonDecode(out.toString()) as Map<String, Object?>;

      out.clear();
      expect(await run(const <String>['config', '--json']), CliExit.ok);
      final wrapped = jsonDecode(out.toString()) as Map<String, Object?>;

      expect(wrapped['config'], plain);
    });

    test(
      'a pause of no length is refused before the service hears of it',
      () async {
        expect(await run(const <String>['pause', 'soon']), CliExit.usage);

        expect(
          errors.toString(),
          contains(english.cliBadDuration(value: 'soon')),
        );
        expect(
          fixture.service.requests.map((request) => request['method']),
          isNot(contains(ServiceProtocol.methodPause)),
        );
      },
    );

    test('--lines takes that much of the end of the log', () async {
      fixture.service.log = <String>['one', 'two', 'three'];

      expect(await run(const <String>['logs', '-n', '2']), CliExit.ok);

      expect(out.toString(), 'two\nthree\n');
    });

    test(
      'the language of the machine speaks when the window chose none',
      () async {
        expect(
          await run(const <String>['launch'], language: 'ru'),
          CliExit.usage,
        );

        expect(
          errors.toString(),
          contains(CliStrings.of('ru').cliUnknownCommand(name: 'launch')),
        );
      },
    );

    test('the window is looked for beside the binary', () async {
      expect(await run(const <String>['gui']), CliExit.notFound);

      expect(errors.toString(), contains(english.cliGuiMissing));
    });

    test('the terminal interface needs a console to draw on', () async {
      expect(await run(const <String>['tui']), CliExit.usage);
    });

    test(
      'the terminal interface gives the console back when it is left',
      () async {
        final console = FakeConsole();
        addTearDown(console.dispose);
        final running = run(const <String>['tui'], console: console);
        await console.settle();

        expect(console.text, contains(english.screenHome));

        await console.key(TuiKey.quit);
        expect(await running, CliExit.ok);
        expect(console.closed, isTrue);
      },
    );
  });
}
