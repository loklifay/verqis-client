import '../../domain/protocol/protocol_config.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../traffic/dpi_presets.dart';
import '../traffic/dpi_strategy_codec.dart';
import 'json_read.dart';
import 'quic_initial_decoy.dart';
import 'xray_balancer.dart';
import 'xray_routing.dart';

const String _outbounds = 'outbounds';
const String _streamSettings = 'streamSettings';
const String _finalmask = 'finalmask';
const String _tcp = 'tcp';
const String _type = 'type';
const String _settings = 'settings';
const String _fragment = 'fragment';

/// Short enough that no name survives whole in any piece, for cuts the core
/// cannot aim.
const String _blindPieces = '1-8';

/// A segment costs a packet, a record only five bytes, so only records are cut
/// blindly all the way to the end.
const int _blindSegments = 128;

/// RFC 9000 §14.1. The fake's size where the real one's cannot be copied.
const int _initialSize = 1200;

/// The outbound field the Android wrapper reads a set from and the core ignores.
const String xrayDpiField = 'verqisDpi';

/// What the cut handshake to the own server is written with: records cut at
/// the masked name and the first byte alone in its segment.
final DpiStrategy serverHandshakeCut = DpiStrategy(
  tls: DpiPreset.records.strategy.tls,
);

/// Null when nothing of [strategy] is done. On Android the app's own engine
/// writes the whole set, on desktop the core's masks cut by length only.
Map<String, Object?>? xrayDpiOutbound(
  DpiStrategy strategy, {
  required bool onDesktop,
}) {
  if (!onDesktop) {
    if (strategy.isEmpty) return null;
    return <String, Object?>{
      'protocol': 'freedom',
      'tag': XrayTags.directDpi,
      xrayDpiField: encodeDpiStrategy(strategy),
      // The core sets it before the connection exists, which the engine cannot.
      if (strategy.maxSegment > 0)
        _streamSettings: <String, Object?>{
          'sockopt': <String, Object?>{'tcpMaxSeg': strategy.maxSegment},
        },
    };
  }
  final stream = strategy.tls.split.isNotEmpty ? strategy.tls : strategy.http;
  final masks = <Map<String, Object?>>[
    ?_mask(strategy.tls.records, records: true),
    ?_mask(stream.split, delayMillis: stream.delayMillis),
  ];
  final noises = switch (strategy.datagram) {
    final DpiFake fake => _noises(fake),
    null => const <Map<String, Object?>>[],
  };
  final streamSettings = <String, Object?>{
    if (masks.isNotEmpty || noises.isNotEmpty)
      _finalmask: <String, Object?>{
        if (masks.isNotEmpty) _tcp: masks,
        if (noises.isNotEmpty)
          'udp': <Object?>[
            <String, Object?>{
              _type: 'noise',
              _settings: <String, Object?>{'noise': noises},
            },
          ],
      },
    if (strategy.maxSegment > 0)
      'sockopt': <String, Object?>{'tcpMaxSeg': strategy.maxSegment},
  };
  if (streamSettings.isEmpty && !strategy.blockQuic) return null;
  return <String, Object?>{
    'protocol': 'freedom',
    'tag': XrayTags.directDpi,
    if (streamSettings.isNotEmpty) _streamSettings: streamSettings,
  };
}

/// Null when nothing cuts. Record positions are counted past the five-byte
/// record header.
Map<String, Object?>? _mask(
  List<String> positions, {
  bool records = false,
  int delayMillis = 0,
}) {
  final (:cuts, :blind) = _reach(positions, skip: records ? 5 : 0);
  if (cuts.isEmpty && !blind) return null;

  final lengths = <Object>[
    for (final (index, cut) in cuts.indexed)
      index == 0 ? cut : cut - cuts[index - 1],
    if (blind) _blindPieces,
  ];
  final delays = <Object>[
    if (records)
      0
    else ...[
      for (final _ in cuts) delayMillis,
      if (blind && cuts.isEmpty) delayMillis,
      if (blind) 0,
    ],
  ];
  return <String, Object?>{
    _type: _fragment,
    _settings: <String, Object?>{
      'packets': records ? 'tlshello' : '1-1',
      'lengths': [for (final length in lengths) _range(length)],
      'delays': [for (final delay in delays) _range(delay)],
      'maxSplit': switch ((blind, records)) {
        (true, true) => 0,
        (true, false) => cuts.length + _blindSegments,
        (false, _) => cuts.length + 1,
      },
    },
  };
}

({List<int> cuts, bool blind}) _reach(
  List<String> positions, {
  required int skip,
}) {
  final cuts = <int>{};
  var blind = false;
  for (final position in positions) {
    switch (_fromStart(position)) {
      case final int count when count > skip:
        cuts.add(count - skip);
      case int():
        break;
      case null:
        blind = true;
    }
  }
  return (cuts: cuts.toList()..sort(), blind: blind);
}

/// Null for a position only a search for the name could place. `method` is the
/// start of an HTTP request, so its offsets are plain counts.
int? _fromStart(String position) {
  final value = position.trim().toLowerCase();
  if (int.tryParse(value) case final int count) return count < 0 ? null : count;
  if (!value.startsWith('method')) return null;
  final offset = value.substring('method'.length);
  return offset.isEmpty ? 0 : int.tryParse(offset);
}

Object _range(Object value) => value is int ? '$value-$value' : value;

/// The core refuses the whole document over undecodable hex, so nothing else
/// passes as hex.
final RegExp _hexBytes = RegExp(r'^(?:0x)?((?:[0-9a-fA-F]{2})+)$');

/// The router's `namedBlob` names, case-insensitive as it reads them.
const Set<String> _quicDecoyNames = {'quic', 'quicgoogle'};

List<Map<String, Object?>> _noises(DpiFake fake) {
  final length = fake.length > 0 ? fake.length : _initialSize;
  final noise = switch (fake.payload) {
    DpiFake.randomPayload => <String, Object?>{'rand': '$length-$length'},
    DpiFake.zeroPayload => <String, Object?>{
      _type: 'hex',
      'packet': '00' * length,
    },
    DpiFake.copyPayload => null,
    final String name when _quicDecoyNames.contains(name.toLowerCase()) =>
      <String, Object?>{_type: 'base64', 'packet': quicInitialDecoy},
    final String hex => switch (_hexBytes.firstMatch(hex)?.group(1)) {
      final String bytes => <String, Object?>{_type: 'hex', 'packet': bytes},
      null => null,
    },
  };
  if (noise == null) return const [];
  return [
    for (var index = 0; index < fake.repeats.clamp(1, 64); index++) noise,
  ];
}

/// The ClientHello over records of a few bytes in one write. Fixed rather than
/// taken from the bypass strategy, which is per site and may be empty.
const Map<String, Object?> _handshakeCut = <String, Object?>{
  _type: _fragment,
  _settings: <String, Object?>{'packets': 'tlshello', 'length': _blindPieces},
};

/// A core-dialled raw stream under REALITY or TLS carrying no mask or set of its own.
bool acceptsHandshakeCut(Map<String, Object?> document) =>
    _dialling(document).any(_accepts);

bool _accepts(Map<String, Object?> outbound) {
  final stream = readObject(outbound, _streamSettings);
  final network = readString(stream, 'network') ?? 'raw';
  final security = readString(stream, 'security');
  return (network == 'raw' || network == 'tcp') &&
      (security == 'reality' || security == 'tls') &&
      !stream.containsKey(_finalmask) &&
      !outbound.containsKey(xrayDpiField);
}

bool containerAcceptsHandshakeCut(ContainerConfig container) {
  final config = container.protocolConfig;
  if (config is! XrayProtocolConfig) return false;
  final native = config.clientConfig?.nativeConfig;
  if (native == null) return false;
  final document = decodeJsonObject(native);
  return document != null && acceptsHandshakeCut(document);
}

/// Returned unchanged when it does not accept the cut. On Android the app's
/// engine cuts at the masked name, on desktop the core's mask cuts blindly.
Map<String, Object?> withHandshakeCut(
  Map<String, Object?> document, {
  required bool onDesktop,
}) {
  final cut = _dialling(document).where(_accepts).toList();
  final outbounds = document[_outbounds];
  if (cut.isEmpty || outbounds is! List<Object?>) return document;
  return <String, Object?>{
    ...document,
    _outbounds: <Object?>[
      for (final each in outbounds)
        if (each is Map<String, Object?> &&
            cut.any((outbound) => identical(outbound, each)))
          onDesktop
              ? <String, Object?>{
                  ...each,
                  _streamSettings: <String, Object?>{
                    ...readObject(each, _streamSettings),
                    _finalmask: <String, Object?>{
                      _tcp: <Object?>[_handshakeCut],
                    },
                  },
                }
              : <String, Object?>{
                  ...each,
                  xrayDpiField: encodeDpiStrategy(serverHandshakeCut),
                }
        else
          each,
    ],
  };
}

/// The chain entry, whose handshake the exit rides inside, else every server a
/// balancer picks among, else the first.
List<Map<String, Object?>> _dialling(Map<String, Object?> document) {
  final outbounds = readObjectList(document, _outbounds);
  final entry = outbounds
      .where((outbound) => readString(outbound, 'tag') == XrayTags.entry)
      .firstOrNull;
  if (entry != null) return [entry];
  if (xrayBalancerTagOf(document) != null) return outbounds;
  return [?outbounds.firstOrNull];
}
