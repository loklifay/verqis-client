import 'package:verqis_client/data/traffic/dpi_presets.dart';
import 'package:verqis_client/data/traffic/dpi_probe_candidates.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final faking = [
    for (final preset in DpiPreset.values) preset.strategy,
    ...dpiProbeCandidates,
  ].where((strategy) => strategy.tls.fake || strategy.http.fake);

  group('a set that fakes the first piece', () {
    test('names a position to cut at', () {
      for (final strategy in faking) {
        expect(
          [strategy.tls, strategy.http].where((stream) => stream.fake),
          everyElement(
            isA<DpiStream>().having(
              (stream) => stream.split,
              'split',
              isNotEmpty,
            ),
          ),
          reason:
              'a decoy stands in for the first piece, and a set that cuts '
              'nowhere has no piece for it to stand in for',
        );
      }
    });

    // A rebuilt decoy replaces the whole front piece, so that piece must hold its name.
    test('cuts past the name and never through it', () {
      for (final strategy in faking) {
        for (final stream in [strategy.tls, strategy.http]) {
          if (!stream.fake) continue;
          for (final position in stream.split) {
            expect(
              _keepsTheWholeName(position) ||
                  _keepsTheWholeDecoyName(position, stream.fakeName),
              isTrue,
              reason: '$position cuts before the name is over',
            );
          }
        }
      }
    });

    test('sends the decoy far enough to be read', () {
      for (final strategy in faking) {
        for (final stream in [strategy.tls, strategy.http]) {
          if (!stream.fake) continue;
          expect(
            stream.fakeHops,
            anyOf(0, greaterThan(1)),
            reason:
                'a decoy that dies at the first router was read by nobody, '
                'and being read is the whole of what it is for; zero leaves '
                'the limit to the engine',
          );
        }
      }
    });
  });

  // A box whitelists decoy names per hosting, so one name twice repeats a whitelist.
  test('the decoy presets borrow names from different whitelists', () {
    final names = {
      for (final preset in DpiPreset.values)
        if (preset.strategy.tls.fake) preset.strategy.tls.fakeName,
    };

    expect(names, {whitelistedFakeName, domesticFakeName});
  });

  test('the ready climb goes without a stream fake nobody accepted, each set '
      'in its place', () {
    final written = dpiWrittenClimb(
      dpiClimbOf(const []),
      streamFakeAccepted: false,
    );
    expect(written, hasLength(DpiPreset.values.length));
    expect(
      written,
      everyElement(
        isA<DpiStrategy>().having(
          (strategy) => strategy.fakesStream,
          'fakesStream',
          isFalse,
        ),
      ),
    );
    expect(dpiWrittenClimb(dpiClimbOf(const []), streamFakeAccepted: true), [
      for (final preset in DpiPreset.values) preset.strategy,
    ]);
  });
}

/// Whether cutting here leaves the whole name inside the first piece.
bool _keepsTheWholeName(String position) {
  final number = int.tryParse(position);
  if (number != null) return number < 0;
  if (!position.startsWith('endhost')) return false;

  final offset = position.substring('endhost'.length);
  return offset.isEmpty || (int.tryParse(offset) ?? -1) >= 0;
}

/// Whether cutting here leaves the whole of [decoyName] in a rebuilt front
/// piece, which carries it from where the real name starts.
bool _keepsTheWholeDecoyName(String position, String decoyName) {
  if (decoyName.isEmpty || !position.startsWith('host+')) return false;
  final offset = int.tryParse(position.substring('host+'.length));
  return offset != null && offset >= decoyName.length;
}
