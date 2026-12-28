import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/text/ansi.dart';

const AnsiStyle _red = AnsiStyle(color: AnsiColor.red);

List<AnsiRun> _runs(String raw, {AnsiStyle start = AnsiStyle.plain}) =>
    readAnsiLine(raw, start: start).$1.runs;

void main() {
  test('text without escapes is one plain run', () {
    expect(_runs('Step 1/9 : FROM alpine'), [
      (text: 'Step 1/9 : FROM alpine', style: AnsiStyle.plain),
    ]);
  });

  test('a colour applies until reset', () {
    expect(_runs('\x1b[32mok\x1b[0m then \x1b[1;33mwarn\x1b[m'), [
      (text: 'ok', style: const AnsiStyle(color: AnsiColor.green)),
      (text: ' then ', style: AnsiStyle.plain),
      (
        text: 'warn',
        style: const AnsiStyle(color: AnsiColor.yellow, bold: true),
      ),
    ]);
  });

  test('a bright colour reads as its normal one', () {
    expect(_runs('\x1b[91merror'), [(text: 'error', style: _red)]);
  });

  test('the style left at the end is what the next line starts with', () {
    final (_, end) = readAnsiLine('\x1b[0m\x1b[91mgo: downloading');

    expect(end, _red);
    expect(_runs('go: downloading', start: end), [
      (text: 'go: downloading', style: _red),
    ]);
    expect(readAnsiLine('\x1b[0m', start: end).$2, AnsiStyle.plain);
  });

  test('a whole output carries its colours from line to line', () {
    expect(
      [
        for (final line in readAnsiLines('\x1b[31mone\ntwo\x1b[0m\nthree'))
          line.runs,
      ],
      [
        [(text: 'one', style: _red)],
        [(text: 'two', style: _red)],
        [(text: 'three', style: AnsiStyle.plain)],
      ],
    );
  });

  test('a limit reads the same first lines and no others', () {
    const text = '\x1b[31mone\ntwo\x1b[0m\n\nthree\n';
    final all = [for (final line in readAnsiLines(text)) line.runs];

    expect(all, hasLength(5));
    for (final limit in [1, 2, 5, 9]) {
      expect([
        for (final line in readAnsiLines(text, limit: limit)) line.runs,
      ], all.take(limit));
    }
  });

  test('escapes that do not set a style are dropped', () {
    expect(
      readAnsiLine('\x1b[2K\x1b[?25lpull\x1b]0;title\x07ing\x1b(B done')
          .$1
          .text,
      'pulling done',
    );
  });

  test('a 256-colour code below 16 keeps its colour, the rest are skipped', () {
    expect(_runs('\x1b[38;5;9ma\x1b[0;38;5;200;4mb\x1b[38;2;1;2;3mc'), [
      (text: 'a', style: _red),
      (text: 'bc', style: const AnsiStyle(underline: true)),
    ]);
  });

  test('a carriage return rewrites the line and keeps the style', () {
    expect(_runs('\x1b[31m10%\r60%\r100%\r'), [(text: '100%', style: _red)]);
  });

  test('a sequence cut off at the end shows nothing of itself', () {
    expect(readAnsiLine('half\x1b[3').$1.text, 'half');
  });
}
