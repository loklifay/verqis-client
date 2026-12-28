import 'package:verqis_client/core/text/punycode.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('to the ASCII form', () {
    test('the examples of RFC 3492 and the zones that matter here', () {
      expect(toAsciiDomain('пример.рф'), 'xn--e1afmkfd.xn--p1ai');
      expect(toAsciiDomain('рф'), 'xn--p1ai');
      expect(toAsciiDomain('президент.рф'), 'xn--d1abbgf6aiiy.xn--p1ai');
      expect(toAsciiDomain('münchen.de'), 'xn--mnchen-3ya.de');
      expect(toAsciiDomain('例え.テスト'), 'xn--r8jz45g.xn--zckzah');
    });

    test('an ASCII name only loses its case', () {
      expect(toAsciiDomain('Example.RU'), 'example.ru');
      expect(toAsciiDomain('  ya.ru  '), 'ya.ru');
    });

    test('a name already in the A-label form passes through', () {
      expect(toAsciiDomain('xn--p1ai'), 'xn--p1ai');
      expect(toAsciiDomain('XN--P1AI'), 'xn--p1ai');
    });

    test('what is not a domain name at all is refused', () {
      expect(toAsciiDomain(''), isNull);
      expect(toAsciiDomain('  '), isNull);
      expect(toAsciiDomain('example..ru'), isNull);
      expect(toAsciiDomain('.ru'), isNull);
      expect(toAsciiDomain('xn--nonsense-.ru'), isNull);
    });

    test('a label longer than 63 characters is refused', () {
      expect(toAsciiDomain('${'a' * 64}.ru'), isNull);
      expect(toAsciiDomain('${'a' * 63}.ru'), isNotNull);
    });

    test('a label of characters no name carries is refused', () {
      expect(toAsciiDomain('0.0.0.0 miner.example'), isNull);
      expect(toAsciiDomain('example .ru'), isNull);
      expect(toAsciiDomain('приме р.рф'), isNull);
      expect(toAsciiDomain('example.ru/list'), isNull);
      expect(toAsciiDomain('example.ru:443'), isNull);
    });

    test('a hyphen may not stand at either end of a label', () {
      expect(toAsciiDomain('-example.ru'), isNull);
      expect(toAsciiDomain('example-.ru'), isNull);
      expect(toAsciiDomain('ex-ample.ru'), 'ex-ample.ru');
    });

    test('an underscore is carried: half the published names have one', () {
      expect(toAsciiDomain('_dmarc.example.ru'), '_dmarc.example.ru');
    });
  });

  group('back to the readable form', () {
    test('an A-label reads as the name it stands for', () {
      expect(toUnicodeDomain('xn--e1afmkfd.xn--p1ai'), 'пример.рф');
      expect(toUnicodeDomain('xn--mnchen-3ya.de'), 'münchen.de');
    });

    test('an ordinary name is left alone', () {
      expect(toUnicodeDomain('example.ru'), 'example.ru');
      expect(toUnicodeDomain('xn--nonsense-'), 'xn--nonsense-');
    });

    test('both forms of the same name normalize to one', () {
      expect(
        toAsciiDomain(toUnicodeDomain('xn--e1afmkfd.xn--p1ai')),
        'xn--e1afmkfd.xn--p1ai',
      );
    });
  });
}
