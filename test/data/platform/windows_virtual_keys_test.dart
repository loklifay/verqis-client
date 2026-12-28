import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/platform/windows_virtual_keys.dart';

void main() {
  group('windowsVirtualKey', () {
    test('letters and digits are their own codes', () {
      expect(windowsVirtualKey(LogicalKeyboardKey.keyA), 0x41);
      expect(windowsVirtualKey(LogicalKeyboardKey.keyZ), 0x5A);
      expect(windowsVirtualKey(LogicalKeyboardKey.digit0), 0x30);
      expect(windowsVirtualKey(LogicalKeyboardKey.digit9), 0x39);
    });

    test(
      'function, navigation and keypad keys have the codes Windows gives',
      () {
        expect(windowsVirtualKey(LogicalKeyboardKey.f1), 0x70);
        expect(windowsVirtualKey(LogicalKeyboardKey.f12), 0x7B);
        expect(windowsVirtualKey(LogicalKeyboardKey.arrowDown), 0x28);
        expect(windowsVirtualKey(LogicalKeyboardKey.numpad5), 0x65);
      },
    );

    test('punctuation follows the US layout, not the character', () {
      expect(windowsVirtualKey(LogicalKeyboardKey.semicolon), 0xBA);
      expect(windowsVirtualKey(LogicalKeyboardKey.equal), 0xBB);
    });

    test('a key that cannot be registered system-wide has none', () {
      expect(windowsVirtualKey(LogicalKeyboardKey.fn), isNull);
      expect(windowsVirtualKey(LogicalKeyboardKey.shiftLeft), isNull);
    });
  });
}
