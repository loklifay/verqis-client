import 'dart:convert';

import '../../core/digest.dart';
import '../../domain/traffic/dpi_service.dart';
import '../../domain/traffic/dpi_strategy.dart';
import 'dpi_strategy_codec.dart';

/// Each preset is a different guess about what the DPI box does. Trying a long
/// list one by one is the probe's job.
enum DpiPreset {
  name,
  records,
  disorder,

  /// The only preset that does not rely on the box reassembling the stream
  /// wrongly. QUIC is refused rather than faked, here and in [everything]: the
  /// box reads the name out of the Initial, and a decoy before it moves nothing.
  fake,

  everything;

  DpiStrategy get strategy => switch (this) {
    DpiPreset.name => const DpiStrategy(
      tls: DpiStream(split: ['midsld']),
      http: DpiStream(split: ['method+2']),
    ),
    DpiPreset.records => const DpiStrategy(
      tls: DpiStream(split: ['1'], records: ['midsld']),
      http: DpiStream(split: ['method+2']),
    ),
    DpiPreset.disorder => const DpiStrategy(
      tls: DpiStream(split: ['1', 'midsld'], disorder: true),
      http: DpiStream(split: ['method+2'], disorder: true),
    ),
    DpiPreset.fake => const DpiStrategy(
      tls: DpiStream(split: ['-1'], fake: true, fakeName: domesticFakeName),
      http: DpiStream(split: ['-1'], fake: true, fakeName: domesticFakeName),
      datagram: DpiFake(repeats: 5),
      blockQuic: true,
    ),
    // The decoy replaces the front piece only, so it runs to `-1`.
    DpiPreset.everything => const DpiStrategy(
      tls: DpiStream(
        split: ['-1'],
        fake: true,
        fakeName: whitelistedFakeName,
        fakeRandomize: true,
      ),
      http: DpiStream(split: ['-1'], fake: true, fakeName: whitelistedFakeName),
      datagram: DpiFake(repeats: 5),
      blockQuic: true,
    ),
  };

  /// Null for a strategy edited by hand.
  static DpiPreset? of(DpiStrategy strategy) {
    for (final preset in DpiPreset.values) {
      if (preset.strategy == strategy) return preset;
    }
    return null;
  }
}

/// The sets a name climbs: the last probe's ranking where there is one, as it
/// was measured on this network, and the ready sets in the screen's order
/// otherwise.
List<DpiStrategy> dpiClimbOf(List<DpiStrategy> ranked) => ranked.isNotEmpty
    ? ranked
    : [for (final preset in DpiPreset.values) preset.strategy];

/// [climb] as a session writes it: a set that fakes a stream goes without the
/// fake until that price was accepted. It keeps its place, as a learned rung
/// is a place on the climb.
List<DpiStrategy> dpiWrittenClimb(
  List<DpiStrategy> climb, {
  required bool streamFakeAccepted,
}) => [
  for (final strategy in climb)
    streamFakeAccepted ? strategy : strategy.withoutStreamFake,
];

Map<DpiService, DpiStrategy> dpiServiceStrategies(
  Iterable<DpiService> services, {
  required bool streamFakeAccepted,
}) => {
  for (final service in services)
    service: streamFakeAccepted
        ? service.strategy
        : service.strategy.withoutStreamFake,
};

/// The marks a learned name keeps of the strategies of [climb], rung by rung.
List<String> dpiClimbMarks(List<DpiStrategy> climb) => [
  for (final strategy in climb)
    sha256Hex(utf8.encode(jsonEncode(encodeDpiStrategy(strategy))))
        .substring(0, 12),
];
