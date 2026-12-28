import 'dart:math';

import 'package:meta/meta.dart';

import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../install/wireguard_keys.dart';
import 'awg_mimicry.dart';
import 'awg_settings.dart' show awgSwitchOn;
import 'config_keys.dart';
import 'json_read.dart';

/// Not stored anywhere: read off which parameters a set carries, as the
/// original's `awgVersionOf` does.
enum AwgVersion {
  v1('1.0'),
  v15('1.5'),
  v2('2'),
  v3('3.1');

  const AwgVersion(this.wireName);

  final String wireName;

  bool operator >=(AwgVersion other) => index >= other.index;

  static AwgVersion fromWireName(String name) {
    for (final version in AwgVersion.values) {
      if (version.wireName == name) return version;
    }
    return AwgVersion.v3;
  }
}

const List<String> _v2Keys = [
  ConfigKeys.cookieReplyPacketJunkSize,
  ConfigKeys.transportPacketJunkSize,
];

const List<String> _signatureKeys = [
  ConfigKeys.specialJunk1,
  ConfigKeys.specialJunk2,
  ConfigKeys.specialJunk3,
  ConfigKeys.specialJunk4,
  ConfigKeys.specialJunk5,
];

const List<String> _headerKeys = [
  ConfigKeys.initPacketMagicHeader,
  ConfigKeys.responsePacketMagicHeader,
  ConfigKeys.underloadPacketMagicHeader,
  ConfigKeys.transportPacketMagicHeader,
];

const List<String> _v1Keys = [
  ConfigKeys.junkPacketCount,
  ConfigKeys.junkPacketMinSize,
  ConfigKeys.junkPacketMaxSize,
  ConfigKeys.initPacketJunkSize,
  ConfigKeys.responsePacketJunkSize,
  ..._headerKeys,
];

/// Keys outside the generation are left out: the engine refuses a whole file
/// over one unknown key.
Set<String> awgKeysOf(AwgVersion version) => <String>{
  ..._v1Keys,
  if (version >= AwgVersion.v15) ..._signatureKeys,
  if (version >= AwgVersion.v2) ..._v2Keys,
  if (version >= AwgVersion.v3) ...[
    ConfigKeys.headerProtectionKey,
    ConfigKeys.contentPaddingAddition,
    ConfigKeys.rekeyAfterTime,
    ConfigKeys.rekeyTimeout,
    ConfigKeys.rejectAfterTime,
    ConfigKeys.keepaliveTimeout,
    ConfigKeys.maxHandshakeAttempts,
    ConfigKeys.randomTrailers,
    ConfigKeys.disableCookies,
  ],
};

/// The container, not the version, is the hard limit: `amnezia-awg`'s
/// `template.conf` cannot carry newer keys, and the interface would not start.
Set<String> containerObfuscationKeys(DockerContainer container) =>
    switch (container) {
      DockerContainer.awg2 ||
      DockerContainer.awgAlt => awgKeysOf(AwgVersion.v3),
      DockerContainer.awg => awgKeysOf(AwgVersion.v15),
      _ => const <String>{},
    };

/// Null when the set carries no obfuscation at all.
AwgVersion? awgVersionOf(Map<String, Object?> settings) {
  bool filled(String key) =>
      (readString(settings, key) ?? '').trim().isNotEmpty;
  bool enabled(String key) => awgSwitchOn(settings, key);

  if (ConfigKeys.awg3Keys.any(filled) ||
      enabled(ConfigKeys.randomTrailers) ||
      enabled(ConfigKeys.disableCookies)) {
    return AwgVersion.v3;
  }
  if (_v2Keys.any(filled) ||
      _headerKeys.any(
        (key) => (readString(settings, key) ?? '').contains('-'),
      )) {
    return AwgVersion.v2;
  }
  if (_signatureKeys.any(filled)) return AwgVersion.v15;
  return _v1Keys.any(filled) ? AwgVersion.v1 : null;
}

/// The client half first, as the original reads it: an imported key carries
/// no server half, and the stored `protocol_version` goes stale on rotation.
AwgVersion? awgVersionOfConfig(ProtocolConfig config) =>
    awgVersionOf(config.client) ?? awgVersionOf(config.server);

/// Unmeasured shapes. [AwgPreset.standard] is byte for byte what the original
/// generates.
enum AwgPreset {
  standard('standard'),
  balanced('balanced'),
  speed('speed'),
  disguise('disguise');

  const AwgPreset(this.wireName);

  final String wireName;

  static AwgPreset fromWireName(String name) {
    for (final preset in AwgPreset.values) {
      if (preset.wireName == name) return preset;
    }
    return AwgPreset.standard;
  }
}

/// Kept whole because a set regenerated during rotation must be generated the
/// same way.
@immutable
final class AwgGenerationRequest {
  const AwgGenerationRequest({
    this.preset = AwgPreset.standard,
    this.version = AwgVersion.v3,
    this.mimicry = AwgMimicry.none,
    this.donor = defaultMimicryDonor,
  });

  final AwgPreset preset;
  final AwgVersion version;
  final AwgMimicry mimicry;
  final String donor;

  AwgGenerationRequest copyWith({
    AwgPreset? preset,
    AwgVersion? version,
    AwgMimicry? mimicry,
    String? donor,
  }) => AwgGenerationRequest(
    preset: preset ?? this.preset,
    version: version ?? this.version,
    mimicry: mimicry ?? this.mimicry,
    donor: donor ?? this.donor,
  );

  bool get carriesSignature =>
      version >= AwgVersion.v15 && mimicry != AwgMimicry.none;
}

/// Junk sizes are chosen so no two obfuscated packets share a length, which
/// would give the protocol away.
abstract final class _AwgPacket {
  static const int initiation = 148;
  static const int response = 92;
  static const int cookieReply = 64;

  static const int junkMin = 12;
  static const int initJunkMax = 150;
  static const int responseJunkMax = 150;
  static const int cookieReplyJunkMax = 64;
  static const int transportJunk = 12;

  /// Header and tag around the content, which WireGuard pads to [contentStep]
  /// unless a set pads or trails it by chance.
  static const int transportOverhead = 32;
  static const int contentStep = 16;
}

typedef _Shape = ({
  int junkCountLow,
  int junkCountHigh,
  int junkMinSize,
  int junkMaxSize,
  bool randomHeaders,
  String contentPaddingAddition,
  String rekeyAfterTime,
  String rekeyTimeout,
  String rejectAfterTime,
  String keepaliveTimeout,
  String maxHandshakeAttempts,
  bool randomTrailers,
});

const _Shape _standard = (
  junkCountLow: 4,
  junkCountHigh: 7,
  junkMinSize: 10,
  junkMaxSize: 50,
  randomHeaders: false,
  contentPaddingAddition: ProtocolDefaults.contentPaddingAddition,
  rekeyAfterTime: ProtocolDefaults.rekeyAfterTime,
  rekeyTimeout: ProtocolDefaults.rekeyTimeout,
  rejectAfterTime: ProtocolDefaults.rejectAfterTime,
  keepaliveTimeout: ProtocolDefaults.keepaliveTimeout,
  maxHandshakeAttempts: ProtocolDefaults.maxHandshakeAttempts,
  randomTrailers: true,
);

/// Long-lived keys buy back the throughput frequent rekeys cost.
const _Shape _balanced = (
  junkCountLow: 4,
  junkCountHigh: 7,
  junkMinSize: 16,
  junkMaxSize: 64,
  randomHeaders: true,
  contentPaddingAddition: '16-64',
  rekeyAfterTime: '1800-3400',
  rekeyTimeout: '15-30',
  rejectAfterTime: '3600-7200',
  keepaliveTimeout: '20-30',
  maxHandshakeAttempts: '10-15',
  randomTrailers: true,
);

const _Shape _speed = (
  junkCountLow: 1,
  junkCountHigh: 4,
  junkMinSize: 8,
  junkMaxSize: 32,
  randomHeaders: true,
  contentPaddingAddition: '',
  rekeyAfterTime: '1800-3400',
  rekeyTimeout: '15-30',
  rejectAfterTime: '3600-7200',
  keepaliveTimeout: '25-35',
  maxHandshakeAttempts: '10-15',
  randomTrailers: false,
);

const _Shape _disguise = (
  junkCountLow: 8,
  junkCountHigh: 13,
  junkMinSize: 40,
  junkMaxSize: 200,
  randomHeaders: true,
  contentPaddingAddition: '32-128',
  rekeyAfterTime: '900-1500',
  rekeyTimeout: '5-10',
  rejectAfterTime: '1800-3600',
  keepaliveTimeout: '13-21',
  maxHandshakeAttempts: '15-21',
  randomTrailers: true,
);

_Shape _shapeOf(AwgPreset preset) => switch (preset) {
  AwgPreset.standard => _standard,
  AwgPreset.balanced => _balanced,
  AwgPreset.speed => _speed,
  AwgPreset.disguise => _disguise,
};

/// These move together: the receiving window depends on several at once, and
/// `RekeyAfterTime` above `RejectAfterTime` replaces a key after it died.
Map<String, Object?> awgTimingsOf(AwgPreset preset) {
  final shape = _shapeOf(preset);
  return <String, Object?>{
    ConfigKeys.rekeyAfterTime: shape.rekeyAfterTime,
    ConfigKeys.rekeyTimeout: shape.rekeyTimeout,
    ConfigKeys.rejectAfterTime: shape.rejectAfterTime,
    ConfigKeys.keepaliveTimeout: shape.keepaliveTimeout,
    ConfigKeys.maxHandshakeAttempts: shape.maxHandshakeAttempts,
  };
}

/// [AwgPreset.standard] at [AwgVersion.v3] without mimicry matches the
/// original's `generateAwgParameters` of 5.0.1.5 value for value.
Future<Map<String, Object?>> generateAwgObfuscation(
  AwgGenerationRequest request, {
  Random? random,
}) async {
  final generator = random ?? Random.secure();
  final shape = _shapeOf(request.preset);
  final keys = awgKeysOf(request.version);
  final paddedByChance =
      (keys.contains(ConfigKeys.contentPaddingAddition) &&
          shape.contentPaddingAddition.isNotEmpty) ||
      (keys.contains(ConfigKeys.randomTrailers) && shape.randomTrailers);
  final junkSizes = _junkSizes(
    generator,
    transportJunk: paddedByChance
        ? null
        : keys.contains(ConfigKeys.transportPacketJunkSize)
        ? _AwgPacket.transportJunk
        : 0,
    cookieReplyCarried: keys.contains(ConfigKeys.cookieReplyPacketJunkSize),
  );
  final headers = shape.randomHeaders
      ? _randomHeaders(generator, asRanges: request.version >= AwgVersion.v2)
      : const [
          ProtocolDefaults.initPacketMagicHeader,
          ProtocolDefaults.responsePacketMagicHeader,
          ProtocolDefaults.underloadPacketMagicHeader,
          ProtocolDefaults.transportPacketMagicHeader,
        ];

  final settings = <String, Object?>{
    ConfigKeys.junkPacketCount:
        '${shape.junkCountLow + generator.nextInt(shape.junkCountHigh - shape.junkCountLow)}',
    ConfigKeys.junkPacketMinSize: '${shape.junkMinSize}',
    ConfigKeys.junkPacketMaxSize: '${shape.junkMaxSize}',
    ConfigKeys.initPacketJunkSize: '${junkSizes.initiation}',
    ConfigKeys.responsePacketJunkSize: '${junkSizes.response}',
    ConfigKeys.cookieReplyPacketJunkSize: '${junkSizes.cookieReply}',
    ConfigKeys.transportPacketJunkSize: '${junkSizes.transport}',
    for (final (index, key) in _headerKeys.indexed) key: headers[index],
    if (keys.contains(ConfigKeys.headerProtectionKey))
      ConfigKeys.headerProtectionKey: await generateHeaderProtectionKey(),
    ConfigKeys.contentPaddingAddition: shape.contentPaddingAddition,
    ConfigKeys.rekeyAfterTime: shape.rekeyAfterTime,
    ConfigKeys.rekeyTimeout: shape.rekeyTimeout,
    ConfigKeys.rejectAfterTime: shape.rejectAfterTime,
    ConfigKeys.keepaliveTimeout: shape.keepaliveTimeout,
    ConfigKeys.maxHandshakeAttempts: shape.maxHandshakeAttempts,
    ConfigKeys.randomTrailers: shape.randomTrailers ? 'on' : '',
    ConfigKeys.disableCookies: 'on',
    if (request.carriesSignature)
      ...buildSignaturePackets(
        request.mimicry,
        donor: request.donor,
        random: generator,
      ),
  };

  return <String, Object?>{
    for (final entry in settings.entries)
      if (keys.contains(entry.key) && entry.value != '') entry.key: entry.value,
  };
}

/// Drops what [container] cannot carry.
Map<String, Object?> obfuscationFor(
  DockerContainer container,
  Map<String, Object?> settings,
) {
  final keys = containerObfuscationKeys(container);
  return <String, Object?>{
    for (final entry in settings.entries)
      if (!ConfigKeys.awgProtocolKeys.contains(entry.key) ||
          keys.contains(entry.key))
        entry.key: entry.value,
  };
}

/// Disjoint bands, each starting above WireGuard's four message types, so no
/// header is ambiguous.
List<String> _randomHeaders(Random random, {required bool asRanges}) {
  const int band = 0x40000000;
  const int margin = 256;

  return [
    for (var index = 0; index < 4; index++)
      () {
        final start = index * band + margin + random.nextInt(band - 2 * margin);
        return asRanges ? '$start-${start + random.nextInt(48)}' : '$start';
      }(),
  ];
}

typedef _JunkSizes = ({
  int initiation,
  int response,
  int cookieReply,
  int transport,
});

/// S1 to S4 chosen so padded handshake packets stay distinct by length. Given
/// [transportJunk], no handshake takes a transport length either: the engine
/// reads length before header and drops a transport packet it took for one.
_JunkSizes _junkSizes(
  Random random, {
  required int? transportJunk,
  required bool cookieReplyCarried,
}) {
  int pick(int max) =>
      _AwgPacket.junkMin + random.nextInt(max - _AwgPacket.junkMin);
  bool takesTransportLength(int junk, int packet) =>
      transportJunk != null &&
      (junk + packet - transportJunk - _AwgPacket.transportOverhead) %
              _AwgPacket.contentStep ==
          0;

  var initiation = pick(_AwgPacket.initJunkMax);
  while (takesTransportLength(initiation, _AwgPacket.initiation)) {
    initiation = pick(_AwgPacket.initJunkMax);
  }
  const transport = _AwgPacket.transportJunk;

  var response = pick(_AwgPacket.responseJunkMax);
  while (response == initiation ||
      response == transport ||
      initiation + _AwgPacket.initiation == response + _AwgPacket.response ||
      takesTransportLength(response, _AwgPacket.response)) {
    response = pick(_AwgPacket.responseJunkMax);
  }

  var cookieReply = pick(_AwgPacket.cookieReplyJunkMax);
  while (cookieReply == initiation ||
      cookieReply == response ||
      cookieReply == transport ||
      cookieReplyCarried &&
          takesTransportLength(cookieReply, _AwgPacket.cookieReply) ||
      initiation + _AwgPacket.initiation ==
          cookieReply + _AwgPacket.cookieReply ||
      response + _AwgPacket.response == cookieReply + _AwgPacket.cookieReply) {
    cookieReply = pick(_AwgPacket.cookieReplyJunkMax);
  }

  return (
    initiation: initiation,
    response: response,
    cookieReply: cookieReply,
    transport: transport,
  );
}
