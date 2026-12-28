import 'package:meta/meta.dart';

import '../../core/collections.dart';

/// How a flow of [RuleDirection.bypassDpi] is written onto the wire, in
/// zapret2's vocabulary so a position found for an operator can be typed as is.
/// Limited to a plain socket: Android without root has no raw packets.
@immutable
final class DpiStrategy {
  const DpiStrategy({
    this.tls = const DpiStream(),
    this.http = const DpiStream(),
    this.datagram,
    this.maxSegment = 0,
    this.blockQuic = false,
  });

  static const DpiStrategy none = DpiStrategy();

  final DpiStream tls;
  final DpiStream http;

  /// Sent before the first datagram of any association, not only QUIC: a voice
  /// call opens with STUN and is read by the same boxes.
  final DpiFake? datagram;

  /// A socket option set before connecting, so the system cuts the whole
  /// stream into segments of this size. Zero leaves it to the path.
  final int maxSegment;

  /// Drops QUIC so the application falls back to TCP, where a handshake can be
  /// cut and faked: the Android classifier drops the flow, winws2 the Initial.
  final bool blockQuic;

  bool get isEmpty =>
      tls.isEmpty &&
      http.isEmpty &&
      datagram == null &&
      maxSegment == 0 &&
      !blockQuic;

  /// The datagram fake does not count: the risk is the kernel copying the
  /// donated TCP page.
  bool get fakesStream => tls.fake || http.fake;

  DpiStrategy get withoutStreamFake => copyWith(
    tls: tls.copyWith(fake: false),
    http: http.copyWith(fake: false),
  );

  DpiStrategy copyWith({
    DpiStream? tls,
    DpiStream? http,
    DpiFake? datagram,
    bool clearDatagram = false,
    int? maxSegment,
    bool? blockQuic,
  }) => DpiStrategy(
    tls: tls ?? this.tls,
    http: http ?? this.http,
    datagram: clearDatagram ? null : (datagram ?? this.datagram),
    maxSegment: maxSegment ?? this.maxSegment,
    blockQuic: blockQuic ?? this.blockQuic,
  );

  @override
  bool operator ==(Object other) =>
      other is DpiStrategy &&
      other.tls == tls &&
      other.http == http &&
      other.datagram == datagram &&
      other.maxSegment == maxSegment &&
      other.blockQuic == blockQuic;

  @override
  int get hashCode => Object.hash(tls, http, datagram, maxSegment, blockQuic);
}

/// The name a decoy handshake carries by default. The censor whitelists it and
/// stops inspecting, so the freeze applied to a flow whose evasion it noticed
/// is suppressed, where a scrambled name leaves the freeze on.
const String whitelistedFakeName = 'www.google.com';

/// The domestic name a decoy carries where the whitelist of a hosting holds
/// Russian services and not Google. On Cloudflare addresses a decoy under
/// [whitelistedFakeName] left the body frozen and this one did not.
const String domesticFakeName = 'vk.com';

/// What happens to the first payload of a connection.
@immutable
final class DpiStream {
  const DpiStream({
    this.split = const [],
    this.records = const [],
    this.disorder = false,
    this.outOfBand = false,
    this.outOfBandByte = 0,
    this.hops = 0,
    this.fake = false,
    this.fakeHops = 0,
    this.fakeName = '',
    this.fakeRandomize = false,
    this.fakeRepeats = 0,
    this.delayMillis = 0,
    this.tlsMinor = 0,
    this.outOfBandData = false,
  });

  /// In the notation of [dpiPositionProblem].
  final List<String> split;

  /// Cuts the handshake into two TLS records, which a censor reading one record
  /// at a time is blind to. Ignored for anything that is not TLS.
  final List<String> records;

  /// Every segment but the last goes with [hops], so it arrives only on the
  /// kernel's retransmission, after the ones that followed it.
  final bool disorder;

  final bool outOfBand;
  final int outOfBandByte;

  /// How far the sacrificial segments travel, zero is one hop.
  final int hops;

  /// The first piece goes out as a decoy the censor reads and the server never
  /// does. Needs a [split] that keeps the whole name in that piece: `midsld`
  /// does not.
  final bool fake;

  /// Not [hops], as a decoy must pass the censor and die before the server.
  /// Zero is one hop short of the measured path where zapret2 writes it, and
  /// eight without an answer or on Android.
  final int fakeHops;

  /// Empty scrambles the name. A name of any length suits a box that passes
  /// what it recognises.
  final String fakeName;

  /// Refreshes the decoy's random and session id, so a box that remembers a
  /// handshake by its bytes does not recognise the retransmission.
  final bool fakeRandomize;

  /// How many more times the censor sees the decoy, each one a
  /// retransmission timeout before the real bytes go. Android only.
  final int fakeRepeats;

  final int delayMillis;

  /// Written over the minor version of the first TLS record header, zero leaving
  /// it alone. A box classifying a flow by the exact `16 03 01` stops
  /// recognising it, the server ignores the record version.
  final int tlsMinor;

  /// The sacrificial segments go out as out-of-band data: the last byte
  /// poisoned and urgent, the real byte re-sent after. With [disorder] this is
  /// disoob, alone it is byedpi's oob.
  final bool outOfBandData;

  bool get isEmpty =>
      split.isEmpty &&
      records.isEmpty &&
      !disorder &&
      !outOfBand &&
      !outOfBandData &&
      !fake &&
      tlsMinor == 0;

  DpiStream copyWith({
    List<String>? split,
    List<String>? records,
    bool? disorder,
    bool? outOfBand,
    int? outOfBandByte,
    int? hops,
    bool? fake,
    int? fakeHops,
    String? fakeName,
    bool? fakeRandomize,
    int? fakeRepeats,
    int? delayMillis,
    int? tlsMinor,
    bool? outOfBandData,
  }) => DpiStream(
    split: split ?? this.split,
    records: records ?? this.records,
    disorder: disorder ?? this.disorder,
    outOfBand: outOfBand ?? this.outOfBand,
    outOfBandByte: outOfBandByte ?? this.outOfBandByte,
    hops: hops ?? this.hops,
    fake: fake ?? this.fake,
    fakeHops: fakeHops ?? this.fakeHops,
    fakeName: fakeName ?? this.fakeName,
    fakeRandomize: fakeRandomize ?? this.fakeRandomize,
    fakeRepeats: fakeRepeats ?? this.fakeRepeats,
    delayMillis: delayMillis ?? this.delayMillis,
    tlsMinor: tlsMinor ?? this.tlsMinor,
    outOfBandData: outOfBandData ?? this.outOfBandData,
  );

  @override
  bool operator ==(Object other) =>
      other is DpiStream &&
      listsEqual(other.split, split) &&
      listsEqual(other.records, records) &&
      other.disorder == disorder &&
      other.outOfBand == outOfBand &&
      other.outOfBandByte == outOfBandByte &&
      other.hops == hops &&
      other.fake == fake &&
      other.fakeHops == fakeHops &&
      other.fakeName == fakeName &&
      other.fakeRandomize == fakeRandomize &&
      other.fakeRepeats == fakeRepeats &&
      other.delayMillis == delayMillis &&
      other.tlsMinor == tlsMinor &&
      other.outOfBandData == outOfBandData;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(split),
    Object.hashAll(records),
    disorder,
    outOfBand,
    outOfBandByte,
    hops,
    fake,
    fakeHops,
    fakeName,
    fakeRandomize,
    fakeRepeats,
    delayMillis,
    tlsMinor,
    outOfBandData,
  );
}

/// A datagram sent in front of a real one, dying before the server.
@immutable
final class DpiFake {
  const DpiFake({
    this.payload = randomPayload,
    this.length = 0,
    this.repeats = 1,
    this.hops = 0,
    this.on = anyDatagram,
  });

  /// The shapes [on] names, as the router spells them.
  static const String anyDatagram = '';
  static const String quicDatagram = 'quic';
  static const String stunDatagram = 'stun';

  static const String randomPayload = 'random';
  static const String zeroPayload = 'zero';

  /// The real datagram again, certain to parse as whatever the real one is.
  static const String copyPayload = 'copy';

  /// A recorded QUIC initial of an innocent name, shipped with the router.
  static const String quicPayload = 'quic';

  /// One of the constants above, or the bytes themselves in hexadecimal.
  final String payload;

  /// Zero means as long as the real datagram, which matters because an
  /// initial is padded to a fixed size.
  final int length;

  final int repeats;

  /// Zero is as for [DpiStream.fakeHops]. Ahead of any answer from its address
  /// that is eight, since one hop would die at the first router.
  final int hops;

  /// The datagram it goes in front of: the first of the association, or the
  /// first of a shape, so a STUN binding ahead of a QUIC Initial does not spend
  /// it. Only the router honours it, winws2 picks the shape by its own filters.
  final String on;

  DpiFake copyWith({
    String? payload,
    int? length,
    int? repeats,
    int? hops,
    String? on,
  }) => DpiFake(
    payload: payload ?? this.payload,
    length: length ?? this.length,
    repeats: repeats ?? this.repeats,
    hops: hops ?? this.hops,
    on: on ?? this.on,
  );

  @override
  bool operator ==(Object other) =>
      other is DpiFake &&
      other.payload == payload &&
      other.length == length &&
      other.repeats == repeats &&
      other.hops == hops &&
      other.on == on;

  @override
  int get hashCode => Object.hash(payload, length, repeats, hops, on);
}

/// As the router spells them.
const Set<String> _dpiLandmarks = {
  'host',
  'endhost',
  'sld',
  'midsld',
  'method',
};

/// Why a position cannot be used, or null when it can. Checked here because
/// the router only executes the grammar.
String? dpiPositionProblem(String text) {
  final value = text.trim().toLowerCase();
  if (value.isEmpty) return 'empty';
  if (int.tryParse(value) != null) return null;

  final cut = value.substring(1).lastIndexOf(RegExp(r'[+-]'));
  var landmark = value;
  if (cut >= 0) {
    landmark = value.substring(0, cut + 1);
    if (int.tryParse(value.substring(cut + 1)) == null) return 'offset';
  }
  return _dpiLandmarks.contains(landmark) ? null : 'landmark';
}
