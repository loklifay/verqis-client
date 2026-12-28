import 'package:verqis_client/data/traffic/telegram_community.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the shared list of zones', () {
    /// The same answers upstream's `_dd` gives.
    test('an encoded line is shifted back and becomes .co.uk', () {
      expect(readTelegramCommunity('virkgj.com\nvmmzovy.com\nmkuosckvso.com'), [
        'pclead.co.uk',
        'offshor.co.uk',
        'cakeisalie.co.uk',
      ]);
    });

    test('comments, blanks, repeats and junk are passed over', () {
      expect(
        readTelegramCommunity(
          '# shared zones\n\nvirkgj.com\r\nvirkgj.com\nnot a domain\n'
          'front.example.org\nvmmzovy.com\n',
        ),
        ['pclead.co.uk', 'front.example.org', 'offshor.co.uk'],
      );
    });

    test('an answer with fewer than three zones is not a list', () {
      expect(readTelegramCommunity('virkgj.com\nvmmzovy.com'), isNull);
      expect(readTelegramCommunity('<html>404</html>'), isNull);
    });

    test('the build carries a list of its own', () {
      expect(bundledTelegramCommunity, hasLength(20));
      expect(bundledTelegramCommunity.first, 'pclead.co.uk');
      expect(
        bundledTelegramCommunity.every((domain) => domain.endsWith('.co.uk')),
        isTrue,
      );
    });
  });
}
