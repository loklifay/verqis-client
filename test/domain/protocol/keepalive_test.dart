import 'package:verqis_client/domain/protocol/keepalive.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isKeepalive', () {
    test('empty is no keepalive at all', () {
      expect(isKeepalive(''), isTrue);
    });

    test('seconds and a range that runs forward are taken', () {
      expect(isKeepalive('0'), isTrue);
      expect(isKeepalive('25'), isTrue);
      expect(isKeepalive('25-35'), isTrue);
      expect(isKeepalive('25-25'), isTrue);
      expect(isKeepalive('$maximumKeepalive'), isTrue);
    });

    test('what the engine cannot parse is refused', () {
      expect(isKeepalive('abc'), isFalse);
      expect(isKeepalive('off'), isFalse);
      expect(isKeepalive('-5'), isFalse);
      expect(isKeepalive('35-25'), isFalse);
      expect(isKeepalive('25 - 35'), isFalse);
      expect(isKeepalive('25-35-45'), isFalse);
      expect(isKeepalive('25-'), isFalse);
      expect(isKeepalive('${maximumKeepalive + 1}'), isFalse);
    });
  });
}
