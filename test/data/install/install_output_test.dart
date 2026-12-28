import 'package:verqis_client/core/text/ansi.dart';
import 'package:verqis_client/data/install/docker_output.dart';
import 'package:verqis_client/data/install/install_output.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> _texts(InstallOutput output) => [
  for (final line in output.lines.value) line.text,
];

void main() {
  group('the server output', () {
    test('a line split across two chunks is one line', () {
      final output = InstallOutput()
        ..add('Step 1/9 : FR')
        ..add('OM alpine\nStep 2/9');

      expect(_texts(output), ['Step 1/9 : FROM alpine', 'Step 2/9']);
    });

    test('a carriage return rewrites its line', () {
      final output = InstallOutput()
        ..add('pulling 10%\rpulling 60%\rpulling 100%\n');

      expect(_texts(output), ['pulling 100%']);
    });

    test('every frame of a split line is the whole line read so far', () {
      const line =
          '\x1b[31mone\r\x1b[1mtwo\x1b[0m\r\x1b]0;a\rb\x07\x1b[2K'
          '\x1b[32mthree\r\rfour\r';
      final output = InstallOutput();

      for (var end = 1; end <= line.length; end++) {
        output.add(line[end - 1]);

        final (whole, _) = readAnsiLine(line.substring(0, end));
        expect(
          [for (final shown in output.lines.value) ...shown.runs],
          whole.runs,
          reason: 'after $end characters',
        );
      }
      output.add('\nnext');

      expect(_texts(output), ['four', 'next']);
      expect(
        [for (final line in output.lines.value) line.runs.single.style.color],
        [AnsiColor.green, AnsiColor.green],
      );
    });

    test('what a carriage return rewrote is not kept', () {
      const frame = 'Downloading packages 100%\r';
      final output = InstallOutput();

      for (var i = 0; i < 10000; i++) {
        output.add(frame);
      }

      expect(_texts(output), ['Downloading packages 100%']);
      expect(output.pendingLength, frame.length);
    });

    test('blank lines are left out', () {
      final output = InstallOutput()..add('one\n\n   \ntwo\n');

      expect(_texts(output), ['one', 'two']);
    });

    test('only the last lines are kept', () {
      final output = InstallOutput(capacity: 2)..add('one\ntwo\nthree\n');

      expect(_texts(output), ['two', 'three']);
    });

    test('a new step starts empty', () {
      final output = InstallOutput()
        ..add('built\nhalf')
        ..startStep()
        ..add('run\n');

      expect(_texts(output), ['run']);
    });

    test('a colour set on one line carries into the next', () {
      final output = InstallOutput()
        ..add('\x1b[0m\x1b[91mgo: downloading golang.org/x/net\n')
        ..add('go: downloading golang.org/x/crypto\n\x1b[0m\n');

      expect(_texts(output), [
        'go: downloading golang.org/x/net',
        'go: downloading golang.org/x/crypto',
      ]);
      expect(
        [for (final line in output.lines.value) line.runs.single.style.color],
        [AnsiColor.red, AnsiColor.red],
      );
    });

    test('a new step starts uncoloured', () {
      final output = InstallOutput()
        ..add('\x1b[31mfailed\n')
        ..startStep()
        ..add('run\n');

      expect(output.lines.value.single.runs.single.style, AnsiStyle.plain);
    });

    test('a line is marked once whole, and the open one as it grows', () {
      final output = InstallOutput(mark: markDockerLine)
        ..add('Step 1/9 : FROM alpine\nERR')
        ..add('OR: failed');

      expect(
        [for (final line in output.lines.value) line.runs.single.style.color],
        [AnsiColor.blue, AnsiColor.red],
      );
    });

    test('without a marker the lines stay as they came', () {
      final output = InstallOutput()..add('ERROR: failed\n');

      expect(output.lines.value.single.runs.single.style, AnsiStyle.plain);
    });
  });
}
