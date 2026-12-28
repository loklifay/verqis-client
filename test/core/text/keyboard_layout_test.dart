import 'package:verqis_client/core/text/keyboard_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('a text typed on the wrong layout', () {
    test('English typed on the Russian layout reads back', () {
      expect(otherLayoutReadings('ьег'), contains('mtu'));
      expect(otherLayoutReadings('ыуеештпы'), contains('settings'));
    });

    test('Russian typed on the English layout reads back', () {
      expect(otherLayoutReadings('hfpvth gfrtnf'), contains('размер пакета'));
    });

    test('the keys Ukrainian has of its own read back', () {
      expect(otherLayoutReadings('ifs'), containsAll(['шаі', 'шаы']));
      expect(otherLayoutReadings('ї'), contains(']'));
    });

    test('the text itself is not a reading of it', () {
      expect(otherLayoutReadings('mtu'), isNot(contains('mtu')));
      expect(otherLayoutReadings('1500'), isEmpty);
    });
  });
}
