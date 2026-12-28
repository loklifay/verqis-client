import 'dart:math';

import 'package:verqis_client/data/config/awg_mimicry.dart';
import 'package:verqis_client/data/config/awg_settings.dart';
import 'package:verqis_client/data/config/awg_tags.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:flutter_test/flutter_test.dart';

List<AwgTag> _first(AwgMimicry profile, {String? donor}) => parseAwgTags(
  buildSignaturePackets(
    profile,
    donor: donor ?? defaultMimicryDonor,
    random: Random(7),
  )[ConfigKeys.specialJunk1]!,
)!;

List<int> _staticBytesAt(List<AwgTag> tags, int index) => switch (tags[index]) {
  final AwgStaticBytes tag => tag.bytes,
  _ => fail('tag $index of the chain carries no static bytes'),
};

void main() {
  test('no profile means no signature packets at all', () {
    expect(buildSignaturePackets(AwgMimicry.none), isEmpty);
  });

  test('every profile produces five packets the validator accepts', () {
    for (final profile in AwgMimicry.values) {
      if (profile == AwgMimicry.none) continue;
      final packets = buildSignaturePackets(profile, random: Random(1));

      expect(packets, hasLength(5), reason: profile.wireName);
      expect(
        validateAwgSettings(packets),
        isEmpty,
        reason: 'the same validation the wizard runs, ${profile.wireName}',
      );
    }
  });

  test('a query carries the donor name the way the wire spells it', () {
    final tags = _first(AwgMimicry.dnsQuery, donor: 'a.example');
    expect(tags.first, isA<AwgRandomBytes>());
    final bytes = _staticBytesAt(tags, 1);

    // One question, no answers, then the labels each behind their length.
    expect(bytes.take(10), const [1, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
    expect(bytes.skip(10).take(11), const [
      1, 0x61, // a
      7, 0x65, 0x78, 0x61, 0x6d, 0x70, 0x6c, 0x65, // example
      0, // the end of the name
    ]);
    expect(bytes.skip(21), const [0, 1, 0, 1], reason: 'an A record, on IN');
  });

  test('a label is measured in the bytes it is written in', () {
    final bytes = _staticBytesAt(
      _first(AwgMimicry.dnsQuery, donor: 'пример.example'),
      1,
    );

    expect(bytes[10], 12, reason: 'six Cyrillic letters, two bytes each');
    expect(bytes[11 + 12], 7, reason: 'the next label starts where it says');
  });

  test('a binding request is the twenty bytes it is supposed to be', () {
    final tags = _first(AwgMimicry.stunBinding);

    expect(_staticBytesAt(tags, 0), const [0, 1, 0, 0, 0x21, 0x12, 0xa4, 0x42]);
    expect(awgTagsSize(tags), 20);
  });

  test('an initial packet fills the datagram its version demands', () {
    final tags = _first(AwgMimicry.quicInitial);

    expect(_staticBytesAt(tags, 0).take(5), const [0xc3, 0, 0, 0, 1]);
    expect(awgTagsSize(tags), 1200);
  });

  test('a client hello agrees with its own three lengths', () {
    final tags = _first(AwgMimicry.dtlsClientHello);
    final head = _staticBytesAt(tags, 0);

    expect(head.take(3), const [0x16, 0xfe, 0xfd]);
    final recordLength = head[11] << 8 | head[12];
    expect(awgTagsSize(tags), 13 + recordLength);
    expect(head[16], recordLength - 12, reason: 'the handshake body');
    expect(head[24], head[16], reason: 'the fragment is the whole of it');
  });

  test('a text protocol keeps the donor in every header it names it in', () {
    final packet = buildSignaturePackets(
      AwgMimicry.sipOptions,
      donor: 'pbx.example',
      random: Random(3),
    )[ConfigKeys.specialJunk1]!;
    final text = String.fromCharCodes(
      parseAwgTags(packet)!
          .whereType<AwgStaticBytes>()
          .expand((tag) => tag.bytes),
    );

    expect(text, startsWith('OPTIONS sip:pbx.example SIP/2.0\r\n'));
    expect(text, contains('branch=z9hG4bK'));
    expect(text, contains('From: <sip:pbx.example>;tag='));
    expect(text, endsWith('Content-Length: 0\r\n\r\n'));
  });

  test('the four entropy packets are not the shape of the first', () {
    final packets = buildSignaturePackets(
      AwgMimicry.quicInitial,
      random: Random(11),
    );

    for (final key in const [
      ConfigKeys.specialJunk2,
      ConfigKeys.specialJunk3,
      ConfigKeys.specialJunk4,
      ConfigKeys.specialJunk5,
    ]) {
      final size = awgTagsSize(parseAwgTags(packets[key]!)!);
      expect(size, lessThan(100), reason: key);
      expect(size, greaterThan(15), reason: key);
    }
  });

  test('a resumed session sends its early data behind the initial', () {
    final packets = buildSignaturePackets(AwgMimicry.http3, random: Random(5));
    final initial = parseAwgTags(packets[ConfigKeys.specialJunk1]!)!;
    final early = parseAwgTags(packets[ConfigKeys.specialJunk2]!)!;

    expect(_staticBytesAt(initial, 0).first, 0xc3, reason: 'an Initial');
    expect(_staticBytesAt(early, 0).first, 0xd3, reason: 'a 0-RTT packet');
    // Only an Initial carries a token length.
    expect(awgTagsSize(initial), 1200);
    expect(awgTagsSize(early), 780);
  });

  test('a tls hello agrees with all four of its nested lengths', () {
    const donor = 'cdn.example.org';
    final tags = _first(AwgMimicry.tlsClientHello, donor: donor);
    final head = _staticBytesAt(tags, 0);
    final tail = _staticBytesAt(tags, 4);

    expect(head.take(3), const [0x16, 0x03, 0x01]);
    final record = head[3] << 8 | head[4];
    expect(awgTagsSize(tags), 5 + record);
    final body = head[7] << 8 | head[8];
    expect(body, record - 4, reason: 'the handshake inside the record');
    final extensions = tail[6] << 8 | tail[7];
    expect(extensions, tail.length - 8);
    expect(
      String.fromCharCodes(tail.skip(tail.length - donor.length)),
      donor,
      reason: 'the name is the last thing in the extension block',
    );
  });

  group('reading a profile back off I1', () {
    test('each profile is recognised from the set it generates', () {
      for (final profile in AwgMimicry.values) {
        final settings = buildSignaturePackets(profile, random: Random(11));
        final read = mimicryOf(settings);
        final expected = switch (profile) {
          AwgMimicry.none => null,
          AwgMimicry.http3 => AwgMimicry.quicInitial,
          _ => profile,
        };
        expect(read, expected, reason: profile.wireName);
      }
    });

    test('a set with no signature reads back as nothing', () {
      expect(mimicryOf(const <String, Object?>{}), isNull);
      expect(mimicryOf(const {'I1': ''}), isNull);
    });

    test('only the protocols answerable on UDP have a responder kind', () {
      expect(probeResponderKind(AwgMimicry.dnsQuery), 'dns');
      expect(probeResponderKind(AwgMimicry.stunBinding), 'stun');
      expect(probeResponderKind(AwgMimicry.quicInitial), 'quic');
      expect(probeResponderKind(AwgMimicry.http3), 'quic');
      expect(probeResponderKind(AwgMimicry.dtlsClientHello), 'dtls');
      expect(probeResponderKind(AwgMimicry.sipOptions), 'sip');
      expect(probeResponderKind(AwgMimicry.tlsClientHello), isNull);
      expect(probeResponderKind(AwgMimicry.none), isNull);
    });
  });

  test('a profile that names nobody ignores the donor', () {
    expect(mimicryUsesDonor(AwgMimicry.dnsQuery), isTrue);
    expect(mimicryUsesDonor(AwgMimicry.tlsClientHello), isTrue);
    expect(mimicryUsesDonor(AwgMimicry.quicInitial), isFalse);
    expect(mimicryUsesDonor(AwgMimicry.http3), isFalse);
  });
}
