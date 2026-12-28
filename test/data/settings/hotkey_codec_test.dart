import 'package:verqis_client/data/settings/hotkey_codec.dart';
import 'package:verqis_client/domain/settings/app_hotkey.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('one combination', () {
    test('goes down as its modifiers and the identifier of its key', () {
      const hotkey = Hotkey(
        LogicalKeyboardKey.keyQ,
        control: true,
        shift: true,
      );

      expect(encodeHotkey(hotkey), 'ctrl+shift+k71');
      expect(decodeHotkey(encodeHotkey(hotkey)), hotkey);
    });

    test('reads back as the key the framework already knows', () {
      final read = decodeHotkey('ctrl+k2c');

      expect(read?.key, LogicalKeyboardKey.comma);
      expect(read?.control, isTrue);
      expect(read?.shift, isFalse);
    });

    test('is nothing when the text carries no key', () {
      expect(decodeHotkey('ctrl+alt'), isNull);
      expect(decodeHotkey('ctrl+kzz'), isNull);
      expect(decodeHotkey(''), isNull);
    });
  });

  group('the whole set', () {
    test('comes back as it went in', () {
      final written = <HotkeyAction, Hotkey?>{
        ...defaultHotkeys,
        HotkeyAction.quit: const Hotkey(LogicalKeyboardKey.f4, alt: true),
      };

      expect(decodeHotkeys(encodeHotkeys(written)), written);
    });

    test('keeps «no combination» apart from «never mentioned»', () {
      final stored = encodeHotkeys(<HotkeyAction, Hotkey?>{
        HotkeyAction.quit: null,
      });

      final read = decodeHotkeys(stored);

      expect(read[HotkeyAction.quit], isNull);
      expect(read[HotkeyAction.privacy], defaultHotkeys[HotkeyAction.privacy]);
    });

    test('an action this build no longer has is passed over', () {
      final read = decodeHotkeys('{"launchTheMissiles": "ctrl+k71"}');

      expect(read, defaultHotkeys);
    });

    test('a document that cannot be read leaves the defaults standing', () {
      expect(decodeHotkeys('not a document'), defaultHotkeys);
      expect(decodeHotkeys('[]'), defaultHotkeys);
      expect(decodeHotkeys(null), defaultHotkeys);
    });
  });
}
