import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/tui/terminal.dart';

List<TuiKey> _keys(List<int> bytes) =>
    decodeKeys(bytes).map((press) => press.key).toList();

void main() {
  group('what the console sends', () {
    test('the arrows arrive as the sequences every terminal sends', () {
      expect(_keys(<int>[0x1b, 0x5b, 0x41]), <TuiKey>[TuiKey.up]);
      expect(_keys(<int>[0x1b, 0x5b, 0x42]), <TuiKey>[TuiKey.down]);
      expect(_keys(<int>[0x1b, 0x5b, 0x43]), <TuiKey>[TuiKey.right]);
      expect(_keys(<int>[0x1b, 0x5b, 0x44]), <TuiKey>[TuiKey.left]);
    });

    test('the keys with a meaning of their own are told apart', () {
      expect(_keys(<int>[0x0d]), <TuiKey>[TuiKey.enter]);
      expect(_keys(<int>[0x09]), <TuiKey>[TuiKey.tab]);
      expect(_keys(<int>[0x7f]), <TuiKey>[TuiKey.backspace]);
      expect(_keys(<int>[0x20]), <TuiKey>[TuiKey.space]);
    });

    /// With `ENABLE_PROCESSED_INPUT` off, Ctrl+C arrives as a byte.
    test('Ctrl+C is a key and not a signal', () {
      expect(_keys(<int>[0x03]), <TuiKey>[TuiKey.quit]);
    });

    test('escape on its own is escape', () {
      expect(_keys(<int>[0x1b]), <TuiKey>[TuiKey.escape]);
    });

    test('a letter comes back with what was typed', () {
      final press = decodeKeys(utf8.encode('a')).single;
      expect(press.key, TuiKey.character);
      expect(press.character, 'a');
    });

    test('a letter of more than one byte is not split', () {
      final press = decodeKeys(utf8.encode('я')).single;
      expect(press.key, TuiKey.character);
      expect(press.character, 'я');
    });

    test('several keys in one chunk are read in order', () {
      expect(_keys(<int>[0x1b, 0x5b, 0x42, 0x0d, 0x71]), <TuiKey>[
        TuiKey.down,
        TuiKey.enter,
        TuiKey.character,
      ]);
    });

    test('half a sequence is not read as a key', () {
      expect(_keys(<int>[0x1b, 0x5b]), isEmpty);
    });
  });

  group('a command is bound to a key and not to a letter', () {
    test('the key marked D is D whatever it typed', () {
      const latin = (key: TuiKey.character, code: VirtualKey.d, character: 'd');
      const cyrillic = (
        key: TuiKey.character,
        code: VirtualKey.d,
        character: 'в',
      );

      expect(latin.isKey('d'), isTrue);
      expect(cyrillic.isKey('d'), isTrue);
    });

    test('a letter that is not that key is not that command', () {
      const press = (key: TuiKey.character, code: VirtualKey.a, character: 'ф');

      expect(press.isKey('d'), isFalse);
      expect(press.isKey('a'), isTrue);
    });

    test('the codes of the letters are their ASCII capitals', () {
      expect(VirtualKey.of('d'), 0x44);
      expect(VirtualKey.of('D'), 0x44);
      expect(VirtualKey.of('q'), VirtualKey.q);
    });
  });
}
