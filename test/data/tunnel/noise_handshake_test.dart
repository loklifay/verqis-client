import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/install/wireguard_keys.dart';
import 'package:verqis_client/data/tunnel/noise_handshake.dart';

void main() {
  test('an initiation is the 148 bytes the protocol fixes', () async {
    final server = await generateWireGuardKeyPair();
    final client = await generateWireGuardKeyPair();

    final initiation = await buildNoiseInitiation(
      clientPrivateKey: client.privateKey,
      serverPublicKey: server.publicKey,
      senderIndex: 0x11223344,
    );

    expect(initiation, isNotNull);
    expect(initiation!.message, hasLength(initiationLength));
    expect(readLittleEndian32(initiation.message, 0), messageTypeInitiation);
    expect(readLittleEndian32(initiation.message, 4), 0x11223344);
    expect(
      initiation.message.sublist(132),
      everyElement(0),
      reason: 'MAC2 stays zero: a probe carries no cookie',
    );
    expect(
      initiation.message.sublist(116, 132),
      isNot(everyElement(0)),
      reason: 'MAC1 is always there',
    );
  });

  test('the magic header goes in before MAC1 is computed', () async {
    // A peer answers a badly stamped header with silence.
    final server = await generateWireGuardKeyPair();
    final client = await generateWireGuardKeyPair();

    final plain = await buildNoiseInitiation(
      clientPrivateKey: client.privateKey,
      serverPublicKey: server.publicKey,
      senderIndex: 1,
    );
    final obfuscated = await buildNoiseInitiation(
      clientPrivateKey: client.privateKey,
      serverPublicKey: server.publicKey,
      senderIndex: 1,
      messageType: 1148771549,
    );

    expect(readLittleEndian32(obfuscated!.message, 0), 1148771549);
    expect(
      obfuscated.message.sublist(116, 132),
      isNot(plain!.message.sublist(116, 132)),
    );
  });

  test('a key that is not 32 bytes is an answer, not a crash', () async {
    final good = await generateWireGuardKeyPair();

    expect(
      await buildNoiseInitiation(
        clientPrivateKey: 'not base64 at all',
        serverPublicKey: good.publicKey,
        senderIndex: 1,
      ),
      isNull,
    );
    expect(
      await buildNoiseInitiation(
        clientPrivateKey: good.privateKey,
        serverPublicKey: base64.encode(Uint8List(16)),
        senderIndex: 1,
      ),
      isNull,
    );
  });

  test('a public key of low order has no usable shared secret', () async {
    final client = await generateWireGuardKeyPair();

    expect(
      await buildNoiseInitiation(
        clientPrivateKey: client.privateKey,
        serverPublicKey: base64.encode(Uint8List(32)),
        senderIndex: 1,
      ),
      isNull,
    );
  });

  test('a response of the right shape is not a response', () async {
    // Anything on the path can copy the four bytes of index.
    final server = await generateWireGuardKeyPair();
    final client = await generateWireGuardKeyPair();
    final initiation = await buildNoiseInitiation(
      clientPrivateKey: client.privateKey,
      serverPublicKey: server.publicKey,
      senderIndex: 7,
    );

    final shaped = Uint8List(responseLength);
    shaped[0] = messageTypeResponse;
    shaped[8] = 7;

    expect(await initiation!.verifyResponse(shaped), isFalse);
    expect(
      await initiation.verifyResponse(Uint8List(responseLength - 1)),
      isFalse,
    );
  });

  test('the timestamp is TAI64N off its own epoch', () async {
    final stamp = tai64n(DateTime.utc(2026, 9, 11, 12));
    final seconds = ByteData.sublistView(stamp).getUint64(0);

    expect(stamp, hasLength(12));
    expect(
      seconds - 0x400000000000000A,
      DateTime.utc(2026, 9, 11, 12).millisecondsSinceEpoch ~/ 1000,
    );
  });

  test('the nanoseconds are whitened, as every peer writes them', () async {
    // `amneziawg-go` clears the low 24 bits before sending.
    final stamp = tai64n(DateTime.fromMillisecondsSinceEpoch(1757592123456));

    expect(ByteData.sublistView(stamp).getUint32(8) & 0xffffff, 0);
  });
}
