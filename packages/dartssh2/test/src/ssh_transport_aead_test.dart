// PointyCastle's Poly1305 behind ChaCha20-Poly1305 does not run compiled to
// JS; the web-runnable AEAD coverage lives in ssh_transport_aead_web_test.dart.
@TestOn('vm')
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:dartssh2/src/message/msg_kex.dart';
import 'package:dartssh2/src/ssh_packet.dart';
import 'package:dartssh2/src/utils/openssh_chacha20_poly1305.dart';
import 'package:test/test.dart';

void main() {
  group('SSHTransport AEAD', () {
    test('exchanges fragmented OpenSSH ChaCha20-Poly1305 packets', () async {
      final key = Uint8List.fromList(List<int>.generate(64, (i) => i));
      final payload = Uint8List.fromList(
        List<int>.generate(37, (i) => (i * 17) & 0xff),
      );

      final senderSocket = _CaptureSSHSocket();
      final sender = SSHTransport(
        senderSocket,
        algorithms: const SSHAlgorithms(
          cipher: [SSHCipherType.chacha20poly1305],
        ),
      );
      sender.internals.clientCipherType = SSHCipherType.chacha20poly1305;
      sender.internals.localCipherType = SSHCipherType.chacha20poly1305;
      sender.internals.localChaChaCipher = OpenSSHChaCha20Poly1305(key);
      sender.internals.kexInProgress = false;
      sender.internals.localPacketSN.value = 7;

      sender.sendPacket(payload);
      final encryptedPacket = senderSocket.packets.last;

      final receiverSocket = _CaptureSSHSocket();
      final receivedPacket = Completer<Uint8List>();
      final receiver = SSHTransport(
        receiverSocket,
        algorithms: const SSHAlgorithms(
          cipher: [SSHCipherType.chacha20poly1305],
        ),
        onMessage: (packet) {
          if (!receivedPacket.isCompleted) {
            receivedPacket.complete(packet);
          }
          return true;
        },
      );
      receiver.internals.remoteVersion = 'SSH-2.0-test';
      receiver.internals.serverCipherType = SSHCipherType.chacha20poly1305;
      receiver.internals.remoteCipherType = SSHCipherType.chacha20poly1305;
      receiver.internals.remoteChaChaCipher = OpenSSHChaCha20Poly1305(key);
      // The receiver must be past key exchange, otherwise the packet is
      // treated as an unexpected message during kex and never delivered.
      receiver.internals.kexInProgress = false;
      receiver.internals.remotePacketSN.value = 7;

      receiverSocket.addIncomingBytes(
        Uint8List.sublistView(encryptedPacket, 0, 4),
      );
      await Future<void>.delayed(Duration.zero);
      expect(receivedPacket.isCompleted, isFalse);

      receiverSocket.addIncomingBytes(
        Uint8List.sublistView(encryptedPacket, 4),
      );
      expect(
        await receivedPacket.future.timeout(const Duration(seconds: 2)),
        payload,
      );

      sender.close();
      receiver.close();
    });

    test('keeps active ChaCha keys until NEWKEYS takes effect', () {
      final key = Uint8List.fromList(List<int>.generate(64, (i) => i));
      final cipher = OpenSSHChaCha20Poly1305(key);
      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(socket);

      // A rekey has selected AES-GCM, but outbound packets up to and including
      // NEWKEYS must still use the currently active ChaCha keys.
      transport.internals.clientCipherType = SSHCipherType.aes128gcm;
      transport.internals.localCipherType = SSHCipherType.chacha20poly1305;
      transport.internals.localChaChaCipher = cipher;
      transport.internals.kexInProgress = true;
      transport.internals.localPacketSN.value = 9;

      final payload = Uint8List.fromList([SSH_Message_NewKeys.messageId]);
      transport.sendPacket(payload);

      final encrypted = socket.packets.last;
      final packet = cipher.decryptPacket(encrypted, 9);
      final packetLength = SSHPacket.readPacketLength(packet);
      final paddingLength = SSHPacket.readPaddingLength(packet);
      expect(
        Uint8List.sublistView(packet, 5, 4 + packetLength - paddingLength),
        payload,
      );

      // The inbound direction likewise keeps using its active cipher while a
      // different negotiated cipher waits for the peer's NEWKEYS packet.
      final receiverSocket = _CaptureSSHSocket();
      final receiver = SSHTransport(receiverSocket);
      receiver.internals.serverCipherType = SSHCipherType.aes128gcm;
      receiver.internals.remoteCipherType = SSHCipherType.chacha20poly1305;
      receiver.internals.remoteChaChaCipher = cipher;
      receiver.internals.remotePacketSN.value = 9;
      final dynamic buffer = receiver.internals.buffer;
      buffer.add(encrypted);

      final received = receiver.internals.consumeChaChaPacket();
      expect(received, payload);

      transport.close();
      receiver.close();
    });

    test('rejects misaligned OpenSSH ChaCha20-Poly1305 packets', () {
      final key = Uint8List(64);
      final cipher = OpenSSHChaCha20Poly1305(key);
      final packet = Uint8List(4 + 15);
      ByteData.sublistView(packet, 0, 4).setUint32(0, 15);
      packet[4] = 4;

      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(socket);
      transport.internals.serverCipherType = SSHCipherType.chacha20poly1305;
      transport.internals.remoteCipherType = SSHCipherType.chacha20poly1305;
      transport.internals.remoteChaChaCipher = cipher;
      final dynamic buffer = transport.internals.buffer;
      buffer.add(cipher.encryptPacket(packet, 0));

      expect(
        () => transport.internals.consumeChaChaPacket(),
        throwsA(
          isA<SSHPacketError>().having(
            (error) => error.toString(),
            'message',
            contains('Invalid packet alignment'),
          ),
        ),
      );

      transport.close();
    });

    test('rekey replaces ChaCha contexts and switching clears them', () {
      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(socket);

      transport.internals.kexType = SSHKexType.x25519;
      transport.internals.sharedSecret = Uint8List.fromList([0, 0, 0, 1, 21]);
      transport.internals.exchangeHash =
          Uint8List.fromList(List<int>.filled(32, 22));
      transport.internals.sessionId =
          Uint8List.fromList(List<int>.filled(32, 23));
      transport.internals.clientCipherType = SSHCipherType.chacha20poly1305;

      transport.internals.applyLocalKeys();
      final first = transport.internals.localChaChaCipher;
      expect(first, isNotNull);
      expect(
        transport.internals.localCipherType,
        SSHCipherType.chacha20poly1305,
      );
      expect(transport.internals.localMacType, isNull);
      expect(transport.internals.localCipherKey, isNull);
      expect(transport.internals.localIV, isNull);

      transport.internals.sharedSecret = Uint8List.fromList([0, 0, 0, 1, 24]);
      transport.internals.applyLocalKeys();
      final second = transport.internals.localChaChaCipher;
      expect(second, isNotNull);
      expect(identical(second, first), isFalse);

      transport.internals.clientCipherType = SSHCipherType.aes128ctr;
      transport.internals.clientMacType = SSHMacType.hmacSha256;
      transport.internals.applyLocalKeys();
      expect(
        transport.internals.localChaChaCipher,
        isNull,
      );
      expect(
        transport.internals.localCipherType,
        SSHCipherType.aes128ctr,
      );
      expect(
        transport.internals.localMacType,
        SSHMacType.hmacSha256,
      );
      expect(transport.internals.encryptCipher, isNotNull);

      transport.close();
    });

    test('remote rekey replaces the ChaCha context', () {
      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(socket);

      transport.internals.kexType = SSHKexType.x25519;
      transport.internals.sharedSecret = Uint8List.fromList([0, 0, 0, 1, 31]);
      transport.internals.exchangeHash =
          Uint8List.fromList(List<int>.filled(32, 32));
      transport.internals.sessionId =
          Uint8List.fromList(List<int>.filled(32, 33));
      transport.internals.serverCipherType = SSHCipherType.chacha20poly1305;

      transport.internals.applyRemoteKeys();
      final first = transport.internals.remoteChaChaCipher;
      expect(first, isNotNull);

      transport.internals.sharedSecret = Uint8List.fromList([0, 0, 0, 1, 34]);
      transport.internals.applyRemoteKeys();
      final second = transport.internals.remoteChaChaCipher;
      expect(second, isNotNull);
      expect(identical(second, first), isFalse);
      expect(
        transport.internals.remoteCipherType,
        SSHCipherType.chacha20poly1305,
      );
      expect(transport.internals.remoteMacType, isNull);
      expect(transport.internals.remoteCipherKey, isNull);
      expect(transport.internals.remoteIV, isNull);

      transport.internals.serverCipherType = SSHCipherType.aes128ctr;
      transport.internals.serverMacType = SSHMacType.hmacSha256;
      transport.internals.applyRemoteKeys();
      expect(
        transport.internals.remoteChaChaCipher,
        isNull,
      );
      expect(
        transport.internals.remoteCipherType,
        SSHCipherType.aes128ctr,
      );
      expect(
        transport.internals.remoteMacType,
        SSHMacType.hmacSha256,
      );
      expect(transport.internals.decryptCipher, isNotNull);

      transport.close();
    });

    test('exchanges packets with AES-GCM', () async {
      for (final cipherType in [
        SSHCipherType.aes128gcm,
        SSHCipherType.aes256gcm
      ]) {
        final key = Uint8List(cipherType.keySize);
        final iv = Uint8List(cipherType.ivSize);
        for (var i = 0; i < key.length; i++) {
          key[i] = i;
        }
        for (var i = 0; i < iv.length; i++) {
          iv[i] = i + 16;
        }

        for (final payloadLength in [1, 5, 6, 10, 11, 15, 16, 20, 31, 32]) {
          final senderSocket = _CaptureSSHSocket();
          final sender = SSHTransport(
            senderSocket,
            algorithms: SSHAlgorithms(
              cipher: [cipherType],
            ),
          );

          sender.internals.clientCipherType = cipherType;
          sender.internals.localCipherType = cipherType;
          sender.internals.localCipherKey = key;
          sender.internals.localIV = iv;
          sender.internals.kexInProgress = false;
          sender.internals.localPacketSN.value = 0;

          final payload = Uint8List.fromList(
            List.generate(payloadLength, (index) => index % 256),
          );
          sender.sendPacket(payload);

          final encryptedPacket = senderSocket.packets.last;

          final receiverSocket = _CaptureSSHSocket();
          final receivedPacket = Completer<Uint8List>();
          final receiver = SSHTransport(
            receiverSocket,
            algorithms: SSHAlgorithms(
              cipher: [cipherType],
            ),
            onMessage: (packet) {
              if (!receivedPacket.isCompleted) {
                receivedPacket.complete(packet);
              }
              return true;
            },
          );

          receiver.internals.remoteVersion = 'SSH-2.0-test';
          receiver.internals.serverCipherType = cipherType;
          receiver.internals.remoteCipherType = cipherType;
          receiver.internals.remoteCipherKey = key;
          receiver.internals.remoteIV = iv;
          receiver.internals.kexInProgress = false;
          receiver.internals.remotePacketSN.value = 0;

          receiverSocket.addIncomingBytes(encryptedPacket);

          final received =
              await receivedPacket.future.timeout(const Duration(seconds: 2));
          expect(received, payload);

          sender.close();
          receiver.close();
        }
      }
    });

    test('reports AEAD authentication failure when packet is tampered',
        () async {
      for (final cipherType in [
        SSHCipherType.aes128gcm,
        SSHCipherType.aes256gcm
      ]) {
        final key = Uint8List(cipherType.keySize);
        final iv = Uint8List(cipherType.ivSize);
        for (var i = 0; i < key.length; i++) {
          key[i] = i;
        }
        for (var i = 0; i < iv.length; i++) {
          iv[i] = i + 16;
        }

        final senderSocket = _CaptureSSHSocket();
        final sender = SSHTransport(
          senderSocket,
          algorithms: SSHAlgorithms(
            cipher: [cipherType],
          ),
        );

        sender.internals.clientCipherType = cipherType;
        sender.internals.localCipherType = cipherType;
        sender.internals.localCipherKey = key;
        sender.internals.localIV = iv;
        sender.internals.kexInProgress = false;
        sender.internals.localPacketSN.value = 0;

        sender.sendPacket(Uint8List.fromList([251, 9, 8, 7]));
        final tampered = Uint8List.fromList(senderSocket.packets.last);
        tampered[tampered.length - 1] ^= 0x01;

        final receiverSocket = _CaptureSSHSocket();
        final receiver = SSHTransport(
          receiverSocket,
          algorithms: SSHAlgorithms(
            cipher: [cipherType],
          ),
        );

        receiver.internals.remoteVersion = 'SSH-2.0-test';
        receiver.internals.serverCipherType = cipherType;
        receiver.internals.remoteCipherType = cipherType;
        receiver.internals.remoteCipherKey = key;
        receiver.internals.remoteIV = iv;
        receiver.internals.remotePacketSN.value = 0;

        receiverSocket.addIncomingBytes(tampered);

        await expectLater(
          receiver.done,
          throwsA(
            predicate(
              (error) =>
                  error is SSHPacketError &&
                  error.toString().contains('AEAD authentication failed'),
            ),
          ),
        );

        sender.close();
        receiver.close();
      }
    });

    test('validates AEAD nonce IV length', () {
      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(socket);

      expect(
        () => transport.internals.nonceForSequence(Uint8List(8), 0),
        throwsA(isA<ArgumentError>()),
      );

      transport.close();
    });

    test('consumeAeadPacket returns null for incomplete inputs', () {
      for (final cipherType in [
        SSHCipherType.aes128gcm,
        SSHCipherType.aes256gcm
      ]) {
        final socket = _CaptureSSHSocket();
        final transport = SSHTransport(socket);

        transport.internals.remoteVersion = 'SSH-2.0-test';
        transport.internals.serverCipherType = cipherType;
        transport.internals.remoteCipherKey = Uint8List(cipherType.keySize);
        transport.internals.remoteIV = Uint8List(cipherType.ivSize);
        transport.internals.remotePacketSN.value = 0;

        final resultNoHeader =
            transport.internals.consumeAeadPacket(cipherType);
        expect(resultNoHeader, isNull);

        final dynamic buffer = transport.internals.buffer;
        buffer.add(Uint8List.fromList([0, 0, 0, 20, 1, 2, 3]));

        final resultPartial = transport.internals.consumeAeadPacket(cipherType);
        expect(resultPartial, isNull);

        transport.close();
      }
    });

    test('applyLocalKeys keeps AEAD mode without cipher/mac instances', () {
      for (final cipherType in [
        SSHCipherType.aes128gcm,
        SSHCipherType.aes256gcm
      ]) {
        final socket = _CaptureSSHSocket();
        final transport = SSHTransport(socket);

        transport.internals.kexType = SSHKexType.x25519;
        transport.internals.sharedSecret = Uint8List.fromList([0, 0, 0, 1, 1]);
        transport.internals.exchangeHash =
            Uint8List.fromList(List<int>.filled(32, 1));
        transport.internals.sessionId =
            Uint8List.fromList(List<int>.filled(32, 2));
        transport.internals.clientCipherType = cipherType;

        transport.internals.applyLocalKeys();

        final localKey = transport.internals.localCipherKey;
        final localIv = transport.internals.localIV;
        expect(localKey, isNotNull);
        expect(localKey!.length, cipherType.keySize);
        expect(localIv, isNotNull);
        expect(localIv!.length, cipherType.ivSize);
        expect(transport.internals.encryptCipher, isNull);
        expect(transport.internals.localMac, isNull);

        transport.close();
      }
    });

    test('applyRemoteKeys keeps AEAD mode without cipher/mac instances', () {
      for (final cipherType in [
        SSHCipherType.aes128gcm,
        SSHCipherType.aes256gcm
      ]) {
        final socket = _CaptureSSHSocket();
        final transport = SSHTransport(socket);

        transport.internals.kexType = SSHKexType.x25519;
        transport.internals.sharedSecret = Uint8List.fromList([0, 0, 0, 1, 1]);
        transport.internals.exchangeHash =
            Uint8List.fromList(List<int>.filled(32, 3));
        transport.internals.sessionId =
            Uint8List.fromList(List<int>.filled(32, 4));
        transport.internals.serverCipherType = cipherType;

        transport.internals.applyRemoteKeys();

        final remoteKey = transport.internals.remoteCipherKey;
        final remoteIv = transport.internals.remoteIV;
        expect(remoteKey, isNotNull);
        expect(remoteKey!.length, cipherType.keySize);
        expect(remoteIv, isNotNull);
        expect(remoteIv!.length, cipherType.ivSize);
        expect(transport.internals.decryptCipher, isNull);
        expect(transport.internals.remoteMac, isNull);

        transport.close();
      }
    });

    test('applyLocalKeys creates cipher and mac for non-AEAD algorithms', () {
      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(socket);

      transport.internals.kexType = SSHKexType.x25519;
      transport.internals.sharedSecret = Uint8List.fromList([0, 0, 0, 1, 5]);
      transport.internals.exchangeHash =
          Uint8List.fromList(List<int>.filled(32, 6));
      transport.internals.sessionId =
          Uint8List.fromList(List<int>.filled(32, 7));
      transport.internals.clientCipherType = SSHCipherType.aes128ctr;
      transport.internals.clientMacType = SSHMacType.hmacSha256;

      transport.internals.applyLocalKeys();

      expect(transport.internals.encryptCipher, isNotNull);
      expect(transport.internals.localMac, isNotNull);

      transport.close();
    });

    test('applyRemoteKeys creates cipher and mac for non-AEAD algorithms', () {
      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(socket);

      transport.internals.kexType = SSHKexType.x25519;
      transport.internals.sharedSecret = Uint8List.fromList([0, 0, 0, 1, 8]);
      transport.internals.exchangeHash =
          Uint8List.fromList(List<int>.filled(32, 9));
      transport.internals.sessionId =
          Uint8List.fromList(List<int>.filled(32, 10));
      transport.internals.serverCipherType = SSHCipherType.aes128ctr;
      transport.internals.serverMacType = SSHMacType.hmacSha256;

      transport.internals.applyRemoteKeys();

      expect(transport.internals.decryptCipher, isNotNull);
      expect(transport.internals.remoteMac, isNotNull);

      transport.close();
    });

    test('kexinit allows missing MAC when AEAD cipher is selected', () async {
      for (final cipherType in [
        SSHCipherType.chacha20poly1305,
        SSHCipherType.aes128gcm,
        SSHCipherType.aes256gcm
      ]) {
        final socket = _CaptureSSHSocket();
        final transport = SSHTransport(
          socket,
          algorithms: SSHAlgorithms(
            cipher: [cipherType],
            mac: const [SSHMacType.hmacSha256],
          ),
        );

        transport.internals.kexInProgress = true;
        transport.internals.sentKexInit = true;

        final payload = SSH_Message_KexInit(
          kexAlgorithms: [SSHKexType.x25519.name],
          serverHostKeyAlgorithms: [SSHHostkeyType.ed25519.name],
          encryptionClientToServer: [cipherType.name],
          encryptionServerToClient: [cipherType.name],
          macClientToServer: const ['missing-mac'],
          macServerToClient: const ['missing-mac'],
          compressionClientToServer: const ['none'],
          compressionServerToClient: const ['none'],
          firstKexPacketFollows: false,
        ).encode();

        final result = transport.internals.handleMessageKexInit(payload);
        await expectLater(result, completes);

        transport.close();
      }
    });

    test('sendPacket buffers non-kex packets during key exchange', () {
      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(socket);

      transport.internals.kexInProgress = true;

      // 94 is outside control/kex message ranges and should be buffered.
      transport.sendPacket(Uint8List.fromList([94, 1, 2]));

      final pending = transport.internals.rekeyPendingPackets;
      expect(pending, hasLength(1));
      expect(pending.first, Uint8List.fromList([94, 1, 2]));

      transport.close();
    });

    test('applyLocalKeys throws when cipher type is missing', () {
      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(socket);

      expect(
        () => transport.internals.applyLocalKeys(),
        throwsA(isA<StateError>()),
      );

      transport.close();
    });

    test('applyRemoteKeys throws when cipher type is missing', () {
      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(socket);

      expect(
        () => transport.internals.applyRemoteKeys(),
        throwsA(isA<StateError>()),
      );

      transport.close();
    });

    test('applyLocalKeys throws when non-AEAD MAC type is missing', () {
      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(socket);

      transport.internals.kexType = SSHKexType.x25519;
      transport.internals.sharedSecret = Uint8List.fromList([0, 0, 0, 1, 11]);
      transport.internals.exchangeHash =
          Uint8List.fromList(List<int>.filled(32, 12));
      transport.internals.sessionId =
          Uint8List.fromList(List<int>.filled(32, 13));
      transport.internals.clientCipherType = SSHCipherType.aes128ctr;

      expect(
        () => transport.internals.applyLocalKeys(),
        throwsA(isA<StateError>()),
      );

      transport.close();
    });

    test('applyRemoteKeys throws when non-AEAD MAC type is missing', () {
      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(socket);

      transport.internals.kexType = SSHKexType.x25519;
      transport.internals.sharedSecret = Uint8List.fromList([0, 0, 0, 1, 14]);
      transport.internals.exchangeHash =
          Uint8List.fromList(List<int>.filled(32, 15));
      transport.internals.sessionId =
          Uint8List.fromList(List<int>.filled(32, 16));
      transport.internals.serverCipherType = SSHCipherType.aes128ctr;

      expect(
        () => transport.internals.applyRemoteKeys(),
        throwsA(isA<StateError>()),
      );

      transport.close();
    });

    test('kexinit requires client MAC when non-AEAD cipher is selected',
        () async {
      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(
        socket,
        algorithms: const SSHAlgorithms(
          cipher: [SSHCipherType.aes128ctr],
          mac: [SSHMacType.hmacSha256],
        ),
      );

      transport.internals.kexInProgress = true;
      transport.internals.sentKexInit = true;

      final payload = SSH_Message_KexInit(
        kexAlgorithms: [SSHKexType.x25519.name],
        serverHostKeyAlgorithms: [SSHHostkeyType.ed25519.name],
        encryptionClientToServer: [SSHCipherType.aes128ctr.name],
        encryptionServerToClient: [SSHCipherType.aes128ctr.name],
        macClientToServer: const ['missing-mac'],
        macServerToClient: [SSHMacType.hmacSha256.name],
        compressionClientToServer: const ['none'],
        compressionServerToClient: const ['none'],
        firstKexPacketFollows: false,
      ).encode();

      await expectLater(
        () => transport.internals.handleMessageKexInit(payload),
        throwsA(isA<StateError>()),
      );

      transport.close();
    });

    test('kexinit requires server MAC when non-AEAD cipher is selected',
        () async {
      final socket = _CaptureSSHSocket();
      final transport = SSHTransport(
        socket,
        algorithms: const SSHAlgorithms(
          cipher: [SSHCipherType.aes128ctr],
          mac: [SSHMacType.hmacSha256],
        ),
      );

      transport.internals.kexInProgress = true;
      transport.internals.sentKexInit = true;

      final payload = SSH_Message_KexInit(
        kexAlgorithms: [SSHKexType.x25519.name],
        serverHostKeyAlgorithms: [SSHHostkeyType.ed25519.name],
        encryptionClientToServer: [SSHCipherType.aes128ctr.name],
        encryptionServerToClient: [SSHCipherType.aes128ctr.name],
        macClientToServer: [SSHMacType.hmacSha256.name],
        macServerToClient: const ['missing-mac'],
        compressionClientToServer: const ['none'],
        compressionServerToClient: const ['none'],
        firstKexPacketFollows: false,
      ).encode();

      await expectLater(
        () => transport.internals.handleMessageKexInit(payload),
        throwsA(isA<StateError>()),
      );

      transport.close();
    });
  });
}

class _CaptureSSHSocket implements SSHSocket {
  final _inputController = StreamController<Uint8List>();
  final _doneCompleter = Completer<void>();
  final packets = <Uint8List>[];

  @override
  Stream<Uint8List> get stream => _inputController.stream;

  @override
  StreamSink<List<int>> get sink => _CaptureSink(packets);

  @override
  Future<void> get done => _doneCompleter.future;

  void addIncomingBytes(Uint8List data) {
    _inputController.add(Uint8List.fromList(data));
  }

  @override
  Future<void> close() async {
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
    await _inputController.close();
  }

  @override
  void destroy() {
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
    unawaited(_inputController.close());
  }

  @override
  Future<void> flush() async {}
}

class _CaptureSink implements StreamSink<List<int>> {
  _CaptureSink(this._packets);

  final List<Uint8List> _packets;

  @override
  void add(List<int> data) {
    _packets.add(Uint8List.fromList(data));
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      add(chunk);
    }
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> close() async {}

  @override
  Future<void> get done async {}
}
