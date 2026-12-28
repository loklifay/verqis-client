import 'package:verqis_client/core/text/transliteration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('cyrillic in latin letters', () {
    test('the letters that stand for one and the ones that stand for more', () {
      expect(transliterateCyrillic('ноутбук'), 'noutbuk');
      expect(transliterateCyrillic('хранилище'), 'khranilishche');
      expect(transliterateCyrillic('Ёжик'), 'ezhik');
    });

    test('the soft and hard signs leave nothing behind', () {
      expect(transliterateCyrillic('компьютер'), 'kompyuter');
      expect(transliterateCyrillic('объект'), 'obekt');
    });

    test('the letters other cyrillic alphabets add', () {
      expect(transliterateCyrillic('їжак'), 'yizhak');
      expect(transliterateCyrillic('ґанок'), 'ganok');
    });

    test('what is not cyrillic is left as it was', () {
      expect(transliterateCyrillic('nas-2'), 'nas-2');
      expect(transliterateCyrillic('ノート'), 'ノート');
    });
  });
}
