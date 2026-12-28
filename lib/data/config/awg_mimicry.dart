import 'dart:convert';
import 'dart:math';

import 'awg_tags.dart';
import 'config_keys.dart';
import 'json_read.dart';

/// What `I1` imitates, built from the protocol's specification rather than a
/// capture: a well-formed first packet, not a session. `I2`–`I5` are entropy.
enum AwgMimicry {
  /// What the original generates.
  none('none'),

  /// RFC 1035.
  dnsQuery('dns'),

  /// Binding Request with no attributes, RFC 5389.
  stunBinding('stun'),

  /// Padded to the required 1200 bytes, RFC 9000.
  quicInitial('quic'),

  /// RFC 6347.
  dtlsClientHello('dtls'),

  /// RFC 3261.
  sipOptions('sip'),

  /// A QUIC Initial followed by a 0-RTT packet, as a resumed HTTP/3 session
  /// sends. The second packet is all that differs from [quicInitial].
  http3('http3'),

  /// Carries the donor name in SNI, RFC 8446. TLS lives on TCP, so over UDP
  /// this is a shape rather than a plausible session.
  tlsClientHello('tls');

  const AwgMimicry(this.wireName);

  final String wireName;

  static AwgMimicry fromWireName(String name) {
    for (final profile in AwgMimicry.values) {
      if (profile.wireName == name) return profile;
    }
    return AwgMimicry.none;
  }
}

/// Used only by profiles that put a name on the wire.
const String defaultMimicryDonor = 'www.googletagmanager.com';

/// A donor is unremarkable only where everybody queries that name.
enum AwgDonorRegion { everywhere, russia, iran, china }

/// Deliberately short starting points. The best donor is a name this device
/// already queries.
const Map<AwgDonorRegion, List<String>> awgDonorSuggestions = {
  AwgDonorRegion.everywhere: [
    'connectivitycheck.gstatic.com',
    'www.msftconnecttest.com',
    'captive.apple.com',
    'fonts.gstatic.com',
    defaultMimicryDonor,
  ],
  AwgDonorRegion.russia: ['mc.yandex.ru', 'yastatic.net', 'vk.com'],
  AwgDonorRegion.iran: ['www.aparat.com', 'www.digikala.com'],
  AwgDonorRegion.china: ['www.qq.com', 'www.baidu.com'],
};

bool mimicryUsesDonor(AwgMimicry profile) => switch (profile) {
  AwgMimicry.dnsQuery ||
  AwgMimicry.sipOptions ||
  AwgMimicry.tlsClientHello => true,
  AwgMimicry.none ||
  AwgMimicry.stunBinding ||
  AwgMimicry.quicInitial ||
  AwgMimicry.dtlsClientHello ||
  AwgMimicry.http3 => false,
};

const int _quicInitialDatagram = 1200;

/// 0-RTT has no size floor. A different size keeps the pair from being two
/// identical datagrams.
const int _quicZeroRttDatagram = 780;

/// `I2`–`I5` are entropy for every profile: five packets of one shape are
/// themselves a shape.
Map<String, String> buildSignaturePackets(
  AwgMimicry profile, {
  String donor = defaultMimicryDonor,
  Random? random,
}) {
  if (profile == AwgMimicry.none) {
    return const <String, String>{};
  }

  final generator = random ?? Random.secure();
  final second = _secondSnapshot(profile);
  return <String, String>{
    ConfigKeys.specialJunk1: formatAwgTags(
      _snapshot(profile, donor, generator),
    ),
    ConfigKeys.specialJunk2: formatAwgTags(
      second ?? [const AwgTimestamp(), AwgRandomBytes(_entropySize(generator))],
    ),
    ConfigKeys.specialJunk3: formatAwgTags([
      AwgRandomBytes(_entropySize(generator)),
    ]),
    ConfigKeys.specialJunk4: formatAwgTags([
      AwgRandomDigits(_entropySize(generator)),
      const AwgTimestamp(),
    ]),
    ConfigKeys.specialJunk5: formatAwgTags([
      AwgRandomChars(_entropySize(generator)),
    ]),
  };
}

/// Stays under a frame: fragmented pre-handshake packets defeat the purpose.
int _entropySize(Random random) => 16 + random.nextInt(48);

List<AwgTag> _snapshot(AwgMimicry profile, String donor, Random random) =>
    switch (profile) {
      AwgMimicry.none => const <AwgTag>[],
      AwgMimicry.dnsQuery => _dnsQuery(donor),
      AwgMimicry.stunBinding => _stunBinding(),
      AwgMimicry.quicInitial => _quicInitial(),
      AwgMimicry.dtlsClientHello => _dtlsClientHello(),
      AwgMimicry.sipOptions => _sipOptions(donor, random),
      AwgMimicry.http3 => _quicInitial(),
      AwgMimicry.tlsClientHello => _tlsClientHello(donor),
    };

/// Only HTTP/3 has a protocol second packet. An Initial followed by noise is a
/// session that never started.
List<AwgTag>? _secondSnapshot(AwgMimicry profile) =>
    profile == AwgMimicry.http3 ? _quicZeroRtt() : null;

/// The identifier is random because resolvers pick a new one per query.
List<AwgTag> _dnsQuery(String donor) => [
  const AwgRandomBytes(2),
  AwgStaticBytes([
    0x01, 0x00, // a standard query, recursion desired
    0x00, 0x01, // one question
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // no answers, no authority, no extra
    ..._dnsName(donor),
    0x00, 0x01, // A
    0x00, 0x01, // IN
  ]),
];

/// Labels are capped at 63 bytes, beyond which the length byte is not a length.
List<int> _dnsName(String donor) => [
  for (final label in donor.split('.'))
    if (label.isNotEmpty) ...[
      min(utf8.encode(label).length, 63),
      ...utf8.encode(label).take(63),
    ],
  0x00,
];

/// Twenty bytes, twelve of them the transaction identifier.
List<AwgTag> _stunBinding() => [
  const AwgStaticBytes([
    0x00, 0x01, // Binding Request
    0x00, 0x00, // no attributes
    0x21, 0x12, 0xa4, 0x42, // the magic cookie
  ]),
  const AwgRandomBytes(12),
];

/// Encrypted in a real one, so random bytes. The length field must agree with
/// the computed payload.
List<AwgTag> _quicInitial() => _quicLongHeader(
  // Long header, fixed bit, type Initial, four-byte packet number.
  firstByte: 0xc3,
  withToken: true,
  datagram: _quicInitialDatagram,
);

/// Differs from an Initial in the packet type and the absent token length.
List<AwgTag> _quicZeroRtt() => _quicLongHeader(
  firstByte: 0xd3,
  withToken: false,
  datagram: _quicZeroRttDatagram,
);

List<AwgTag> _quicLongHeader({
  required int firstByte,
  required bool withToken,
  required int datagram,
}) {
  const int connectionIdSize = 8;
  const int packetNumberSize = 4;
  const int lengthField = 2;

  final int beforeLength =
      1 + 4 + 1 + connectionIdSize + 1 + connectionIdSize + (withToken ? 1 : 0);
  final int payload = datagram - beforeLength - lengthField - packetNumberSize;
  final int remaining = payload + packetNumberSize;

  return [
    AwgStaticBytes([
      firstByte,
      0x00, 0x00, 0x00, 0x01, // version 1
      connectionIdSize,
    ]),
    const AwgRandomBytes(connectionIdSize),
    const AwgStaticBytes([connectionIdSize]),
    const AwgRandomBytes(connectionIdSize),
    AwgStaticBytes([
      if (withToken) 0x00, // an empty token
      // The remaining length, as a two-byte variable-length integer.
      0x40 | (remaining >> 8), remaining & 0xff,
    ]),
    AwgRandomBytes(packetNumberSize + payload),
  ];
}

/// `0x0301` and `0x0303` in the version fields are what RFC 8446 prescribes for
/// a 1.3 hello. The real version is in the extension.
List<AwgTag> _tlsClientHello(String donor) {
  final name = utf8.encode(donor);
  final serverName = <int>[
    0x00, 0x00, // server name
    ..._twoBytes(name.length + 5),
    ..._twoBytes(name.length + 3),
    0x00, // a host name
    ..._twoBytes(name.length),
    ...name,
  ];
  const List<int> supportedVersions = [
    0x00, 0x2b, //
    0x00, 0x03, //
    0x02, 0x03, 0x04, // TLS 1.3, and nothing else
  ];

  final int extensions = supportedVersions.length + serverName.length;
  final int body = 2 + 32 + 1 + 32 + 2 + 2 + 1 + 1 + 2 + extensions;
  final int record = 4 + body;

  return [
    AwgStaticBytes([
      0x16, // handshake
      0x03, 0x01, // the version a 1.3 record writes on the outside
      ..._twoBytes(record),
      0x01, // client hello
      0x00, ..._twoBytes(body),
      0x03, 0x03, // the version a 1.3 hello writes on the inside
    ]),
    const AwgRandomBytes(32),
    const AwgStaticBytes([0x20]),
    const AwgRandomBytes(32),
    AwgStaticBytes([
      0x00, 0x02, 0x13, 0x01, // one suite: TLS_AES_128_GCM_SHA256
      0x01, 0x00, // no compression
      ..._twoBytes(extensions),
      ...supportedVersions,
      ...serverName,
    ]),
  ];
}

List<int> _twoBytes(int value) => [value >> 8, value & 0xff];

/// One cipher suite, no session, no cookie, no extensions.
List<AwgTag> _dtlsClientHello() {
  const int body = 2 + 32 + 1 + 1 + 2 + 2 + 1 + 1 + 2;
  const int handshake = 12 + body;

  return [
    const AwgStaticBytes([
      0x16, // handshake
      0xfe, 0xfd, // DTLS 1.2
      0x00, 0x00, // epoch
      0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // sequence number
      handshake >> 8, handshake & 0xff,
      0x01, // client hello
      0x00, 0x00, body,
      0x00, 0x00, // message sequence
      0x00, 0x00, 0x00, // fragment offset
      0x00, 0x00, body,
      0xfe, 0xfd, // the client version, again
    ]),
    const AwgRandomBytes(32),
    const AwgStaticBytes([
      0x00, // no session to resume
      0x00, // no cookie yet
      0x00, 0x02, 0xc0, 0x2b, // one suite: ECDHE-ECDSA-AES128-GCM-SHA256
      0x01, 0x00, // no compression
      0x00, 0x00, // no extensions
    ]),
  ];
}

/// What a client sends to ask a proxy whether it is alive.
List<AwgTag> _sipOptions(String donor, Random random) {
  final tag = _token(8, random);
  final callId = _token(16, random);
  final lines =
      'OPTIONS sip:$donor SIP/2.0\r\n'
      'Via: SIP/2.0/UDP $donor:5060;branch=z9hG4bK';

  return [
    AwgStaticBytes(utf8.encode(lines)),
    const AwgRandomChars(12),
    AwgStaticBytes(
      utf8.encode(
        '\r\nMax-Forwards: 70\r\n'
        'To: <sip:$donor>\r\n'
        'From: <sip:$donor>;tag=$tag\r\n'
        'Call-ID: $callId@$donor\r\n'
        'CSeq: 1 OPTIONS\r\n'
        'Content-Length: 0\r\n\r\n',
      ),
    ),
  ];
}

const String _tokenAlphabet =
    'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';

String _token(int length, Random random) => String.fromCharCodes([
  for (var index = 0; index < length; index++)
    _tokenAlphabet.codeUnitAt(random.nextInt(_tokenAlphabet.length)),
]);

/// The protocol a probe responder answers as for [profile], or null for a
/// profile nothing can answer on UDP: [AwgMimicry.tlsClientHello] is a shape,
/// not a session, and [AwgMimicry.none] mimics nothing at all.
String? probeResponderKind(AwgMimicry profile) => switch (profile) {
  AwgMimicry.dnsQuery => 'dns',
  AwgMimicry.stunBinding => 'stun',
  AwgMimicry.quicInitial || AwgMimicry.http3 => 'quic',
  AwgMimicry.dtlsClientHello => 'dtls',
  AwgMimicry.sipOptions => 'sip',
  AwgMimicry.tlsClientHello || AwgMimicry.none => null,
};

/// The profile an obfuscation set mimics, read back from the leading static
/// bytes of its `I1`, or null when it carries no signature. [AwgMimicry.http3]
/// shares its first packet with [AwgMimicry.quicInitial] and reads back as it.
AwgMimicry? mimicryOf(Map<String, Object?> settings) {
  final tags = parseAwgTags(
    readString(settings, ConfigKeys.specialJunk1) ?? '',
  );
  if (tags == null) return null;
  for (final tag in tags) {
    if (tag is! AwgStaticBytes) continue;
    return _profileOfPrefix(tag.bytes);
  }
  return null;
}

bool _startsWith(List<int> bytes, List<int> prefix) {
  if (bytes.length < prefix.length) return false;
  for (var index = 0; index < prefix.length; index++) {
    if (bytes[index] != prefix[index]) return false;
  }
  return true;
}

AwgMimicry? _profileOfPrefix(List<int> bytes) {
  if (_startsWith(bytes, const [0x01, 0x00, 0x00, 0x01])) {
    return AwgMimicry.dnsQuery;
  }
  if (_startsWith(bytes, const [
    0x00,
    0x01,
    0x00,
    0x00,
    0x21,
    0x12,
    0xa4,
    0x42,
  ])) {
    return AwgMimicry.stunBinding;
  }
  if (_startsWith(bytes, const [0xc3, 0x00, 0x00, 0x00, 0x01])) {
    return AwgMimicry.quicInitial;
  }
  if (_startsWith(bytes, const [0x16, 0xfe, 0xfd])) {
    return AwgMimicry.dtlsClientHello;
  }
  if (_startsWith(bytes, const [0x16, 0x03, 0x01])) {
    return AwgMimicry.tlsClientHello;
  }
  if (_startsWith(bytes, utf8.encode('OPTIONS sip:'))) {
    return AwgMimicry.sipOptions;
  }
  return null;
}
