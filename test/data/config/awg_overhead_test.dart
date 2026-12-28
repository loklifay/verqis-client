import 'package:verqis_client/data/config/awg_overhead.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('what a set costs', () {
    test('padding rides the packet, junk rides the handshake', () {
      const settings = <String, Object?>{
        ConfigKeys.transportPacketJunkSize: '12',
        ConfigKeys.contentPaddingAddition: '10-100',
        ConfigKeys.junkPacketCount: '4',
        ConfigKeys.junkPacketMinSize: '10',
        ConfigKeys.junkPacketMaxSize: '50',
        ConfigKeys.initPacketJunkSize: '30',
        ConfigKeys.responsePacketJunkSize: '40',
      };

      final overhead = awgObfuscationOverhead(settings);

      expect(overhead.perPacket, 12 + 55);
      expect(overhead.perHandshake, 4 * 30 + 30 + 40);
    });

    test('a range counts as its average', () {
      expect(
        awgObfuscationOverhead(const {
          ConfigKeys.transportPacketJunkSize: '16-64',
        }).perPacket,
        40,
      );
    });

    test('an absent parameter costs nothing', () {
      expect(awgObfuscationOverhead(const {}), AwgOverhead.none);
    });

    test('an unreadable value costs nothing rather than throwing', () {
      expect(
        awgObfuscationOverhead(const {
          ConfigKeys.contentPaddingAddition: 'wide',
          ConfigKeys.transportPacketJunkSize: '10-20-30',
        }),
        AwgOverhead.none,
      );
    });

    test('the packet decides before the handshake', () {
      const expensivePacket = AwgOverhead(perPacket: 40, perHandshake: 0);
      const expensiveHandshake = AwgOverhead(perPacket: 12, perHandshake: 900);

      expect(expensiveHandshake.compareTo(expensivePacket), isNegative);
    });

    test('the handshake breaks a tie on the packet', () {
      const cheap = AwgOverhead(perPacket: 12, perHandshake: 100);
      const dear = AwgOverhead(perPacket: 12, perHandshake: 300);

      expect(cheap.compareTo(dear), isNegative);
    });
  });
}
