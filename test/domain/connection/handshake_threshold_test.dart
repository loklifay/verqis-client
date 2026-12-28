import 'package:verqis_client/domain/connection/handshake_threshold.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HandshakeThreshold', () {
    test('with nothing measured it is the floor', () {
      expect(const HandshakeThreshold().value, HandshakeThreshold.floor);
    });

    test('a fast handshake still leaves the floor standing', () {
      const threshold = HandshakeThreshold(<Duration>[Duration(seconds: 1)]);

      expect(threshold.value, HandshakeThreshold.floor);
    });

    test('a slow one raises it by the margin', () {
      const threshold = HandshakeThreshold(<Duration>[Duration(seconds: 15)]);

      expect(threshold.value, const Duration(seconds: 45));
    });

    test('the slowest of what is remembered decides', () {
      const threshold = HandshakeThreshold(<Duration>[
        Duration(seconds: 2),
        Duration(seconds: 12),
        Duration(seconds: 3),
      ]);

      expect(threshold.value, const Duration(seconds: 36));
    });

    test('it never passes the point the tunnel itself gives up', () {
      const threshold = HandshakeThreshold(<Duration>[Duration(seconds: 80)]);

      expect(threshold.value, HandshakeThreshold.ceiling);
    });

    test('the newest measurement is kept and the oldest falls off', () {
      var threshold = const HandshakeThreshold();
      for (
        var second = 1;
        second <= HandshakeThreshold.keptRises + 2;
        second++
      ) {
        threshold = threshold.withRise(Duration(seconds: second));
      }

      expect(threshold.rises.length, HandshakeThreshold.keptRises);
      expect(threshold.rises.first, const Duration(seconds: 10));
      expect(threshold.rises.last, const Duration(seconds: 3));
    });

    test('a measurement of zero is not one', () {
      expect(const HandshakeThreshold().withRise(Duration.zero).rises, isEmpty);
    });

    test('what is stored comes back', () {
      const threshold = HandshakeThreshold(<Duration>[
        Duration(seconds: 4),
        Duration(milliseconds: 1500),
      ]);

      expect(HandshakeThreshold.decode(threshold.encode()).rises, [
        const Duration(seconds: 4),
        const Duration(milliseconds: 1500),
      ]);
    });

    test('a stored entry nobody can read is dropped rather than guessed', () {
      expect(
        HandshakeThreshold.decode(<String>['1000', 'soon', '-5', '0']).rises,
        [const Duration(seconds: 1)],
      );
      expect(HandshakeThreshold.decode(null).value, HandshakeThreshold.floor);
    });
  });
}
