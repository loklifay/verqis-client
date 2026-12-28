import 'package:verqis_client/data/traffic/dpi_presets.dart';
import 'package:verqis_client/data/traffic/dpi_strategy_codec.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the strategy document', () {
    test('carries only what somebody asked for', () {
      final document = encodeDpiStrategy(
        const DpiStrategy(tls: DpiStream(split: ['midsld'])),
      );

      expect(document.keys, [DpiKeys.tls]);
      expect(
        (document[DpiKeys.tls]! as Map<String, Object?>).keys,
        [DpiKeys.split],
        reason:
            'a document full of defaults is one nobody can read a change '
            'out of',
      );
    });

    test('survives the round trip whole', () {
      const strategy = DpiStrategy(
        tls: DpiStream(
          split: ['1', 'midsld'],
          records: ['midsld'],
          disorder: true,
          outOfBand: true,
          outOfBandByte: 7,
          hops: 3,
          fake: true,
          fakeHops: 8,
          fakeName: 'www.example.net',
          fakeRandomize: true,
          fakeRepeats: 2,
          delayMillis: 20,
        ),
        http: DpiStream(split: ['method+2']),
        datagram: DpiFake(
          payload: 'zero',
          length: 700,
          repeats: 2,
          hops: 4,
          on: DpiFake.quicDatagram,
        ),
        maxSegment: 700,
        blockQuic: true,
      );

      expect(decodeDpiStrategy(encodeDpiStrategy(strategy)), strategy);
      expect(encodeDpiStrategy(strategy)[DpiKeys.datagram], {
        'fake': containsPair('on', 'quic'),
      });
    });

    test('every ready set survives it too', () {
      for (final preset in DpiPreset.values) {
        expect(
          decodeDpiStrategy(encodeDpiStrategy(preset.strategy)),
          preset.strategy,
          reason: preset.name,
        );
      }
    });

    test('a document without a fake leaves datagrams alone', () {
      expect(
        decodeDpiStrategy(const {DpiKeys.datagram: <String, Object?>{}})
            .datagram,
        isNull,
      );
      expect(decodeDpiStrategy(const {}).isEmpty, isTrue);
    });

    test('a ready set is recognised as itself and a hand edit is not', () {
      expect(DpiPreset.of(DpiPreset.disorder.strategy), DpiPreset.disorder);
      expect(
        DpiPreset.of(
          const DpiStrategy(tls: DpiStream(split: ['7'], disorder: true)),
        ),
        isNull,
      );
    });
  });
}
