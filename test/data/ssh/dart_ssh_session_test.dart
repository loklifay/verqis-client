import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart' show MD5Digest;

import 'closed_key_fixture.dart';

/// Offers only what dartssh2 4 stopped asking for: SHA-1 kex, `ssh-rsa` and CBC.
Future<ServerSocket> _legacyServer() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((socket) {
    socket
      ..add('SSH-2.0-legacy\r\n'.codeUnits)
      ..add(_packet(_kexInit()));
    socket.listen((_) {}, onError: (Object _) {});
  });
  return server;
}

Uint8List _kexInit() {
  const legacy = [
    'diffie-hellman-group14-sha1',
    'ssh-rsa',
    'aes256-cbc',
    'aes256-cbc',
    'hmac-sha1',
    'hmac-sha1',
    'none',
    'none',
    '',
    '',
  ];
  final payload = BytesBuilder()
    ..addByte(20)
    ..add(Uint8List(16));
  for (final names in legacy) {
    payload
      ..add(_uint32(names.length))
      ..add(Uint8List.fromList(names.codeUnits));
  }
  payload
    ..addByte(0)
    ..add(_uint32(0));
  return payload.toBytes();
}

/// RFC 4253 §6 framing, padded to a multiple of eight before a cipher is agreed.
Uint8List _packet(Uint8List payload) {
  var padding = 8 - ((5 + payload.length) % 8);
  if (padding < 4) padding += 8;
  return (BytesBuilder()
        ..add(_uint32(1 + payload.length + padding))
        ..addByte(padding)
        ..add(payload)
        ..add(Uint8List(padding)))
      .toBytes();
}

Uint8List _uint32(int value) =>
    (ByteData(4)..setUint32(0, value)).buffer.asUint8List();

/// A bastion already signed in, which says only what the test has it say.
final class _SilentSocket implements SSHSocket {
  final StreamController<Uint8List> _input = StreamController<Uint8List>();
  final StreamController<List<int>> _output = StreamController<List<int>>()
    ..stream.listen((_) {});

  @override
  Stream<Uint8List> get stream => _input.stream;

  @override
  StreamSink<List<int>> get sink => _output.sink;

  @override
  Future<void> get done => _input.done;

  @override
  Future<void> close() async => destroy();

  @override
  Future<void> flush() async {}

  @override
  void destroy() {
    unawaited(_input.close());
    unawaited(_output.close());
  }
}

/// RFC 4254 §5.1, of the first channel asked for.
final Uint8List _channelOpened =
    (BytesBuilder()
          ..addByte(91)
          ..add(_uint32(0))
          ..add(_uint32(42))
          ..add(_uint32(1024))
          ..add(_uint32(1024)))
        .toBytes();
final Uint8List _channelRefused =
    (BytesBuilder()
          ..addByte(92)
          ..add(_uint32(0))
          ..add(_uint32(1))
          ..add(_uint32(0))
          ..add(_uint32(0)))
        .toBytes();

/// What a client sends before anything is agreed: its banner and the ten
/// name-lists of its first KEXINIT.
typedef _Hello = ({String banner, List<String> lists});

/// Answers as OpenSSH would, keeps the client's banner and first KEXINIT, and
/// hangs up.
Future<(ServerSocket, Future<_Hello>)> _listeningServer() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final hello = Completer<_Hello>();
  server.listen((socket) {
    socket.add('SSH-2.0-OpenSSH_10.0\r\n'.codeUnits);
    final received = BytesBuilder();
    socket.listen((data) {
      received.add(data);
      final parsed = _parseHello(received.toBytes());
      if (parsed == null || hello.isCompleted) return;
      hello.complete(parsed);
      socket.destroy();
    }, onError: (Object _) {});
  });
  return (server, hello.future);
}

_Hello? _parseHello(Uint8List bytes) {
  final end = String.fromCharCodes(bytes).indexOf('\r\n');
  if (end < 0 || bytes.length < end + 6) return null;
  final view = ByteData.sublistView(bytes, end + 2);
  final length = view.getUint32(0);
  if (view.lengthInBytes < 4 + length) return null;
  var offset = 4 + 1 + 1 + 16;
  final lists = <String>[];
  for (var i = 0; i < 10; i++) {
    final size = view.getUint32(offset);
    lists.add(
      String.fromCharCodes(
        Uint8List.sublistView(view, offset + 4, offset + 4 + size),
      ),
    );
    offset += 4 + size;
  }
  return (banner: String.fromCharCodes(bytes, 0, end), lists: lists);
}

String _hassh(List<String> lists) =>
    [lists[0], lists[2], lists[4], lists[6]].join(';');

String _md5(String text) => MD5Digest()
    .process(Uint8List.fromList(text.codeUnits))
    .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
    .join();

/// Captured from `ssh` 1:10.0p1-7+deb13u4 of Debian 13 and from OpenSSH 10.3p1,
/// which agree.
const String _openSshHassh =
    'mlkem768x25519-sha256,sntrup761x25519-sha512,'
    'sntrup761x25519-sha512@openssh.com,curve25519-sha256,'
    'curve25519-sha256@libssh.org,ecdh-sha2-nistp256,ecdh-sha2-nistp384,'
    'ecdh-sha2-nistp521,diffie-hellman-group-exchange-sha256,'
    'diffie-hellman-group16-sha512,diffie-hellman-group18-sha512,'
    'diffie-hellman-group14-sha256,ext-info-c,kex-strict-c-v00@openssh.com;'
    'chacha20-poly1305@openssh.com,aes128-gcm@openssh.com,'
    'aes256-gcm@openssh.com,aes128-ctr,aes192-ctr,aes256-ctr;'
    'umac-64-etm@openssh.com,umac-128-etm@openssh.com,'
    'hmac-sha2-256-etm@openssh.com,hmac-sha2-512-etm@openssh.com,'
    'hmac-sha1-etm@openssh.com,umac-64@openssh.com,umac-128@openssh.com,'
    'hmac-sha2-256,hmac-sha2-512,hmac-sha1;'
    'none,zlib@openssh.com';

/// What dartssh2 4.1.0 sends with its own defaults.
const String _dartSshHassh =
    'curve25519-sha256,curve25519-sha256@libssh.org,ecdh-sha2-nistp521,'
    'ecdh-sha2-nistp384,ecdh-sha2-nistp256,'
    'diffie-hellman-group-exchange-sha256,diffie-hellman-group14-sha256,'
    'kex-strict-c-v00@openssh.com,ext-info-c;'
    'aes256-gcm@openssh.com,aes128-gcm@openssh.com,'
    'chacha20-poly1305@openssh.com,aes256-ctr,aes128-ctr;'
    'hmac-sha2-256-etm@openssh.com,hmac-sha2-512-etm@openssh.com,'
    'hmac-sha2-256,hmac-sha2-512,hmac-sha1;'
    'none';

void main() {
  group('connecting', () {
    late ServerSocket server;

    setUp(() async => server = await _legacyServer());

    tearDown(() async => server.close());

    /// The library reports this as the same abort a dropped socket produces.
    test('a server with nothing but legacy algorithms says so', () async {
      await expectLater(
        DartSshSession.connect(
          hostName: server.address.address,
          credentials: ServerCredentials(
            userName: 'user',
            secretData: 'password',
            port: server.port,
          ),
          timeout: const Duration(seconds: 5),
        ),
        throwsA(const SshFailure(SshFailureReason.algorithmsUnsupported)),
      );
    });
  });

  group('what the client presents', () {
    late ServerSocket server;
    late Future<_Hello> hello;

    setUp(() async => (server, hello) = await _listeningServer());

    tearDown(() async => server.close());

    Future<void> connect(
      ServerCredentials credentials, {
      bool? asOpenSsh,
      HostKeyCheck? checkHostKey,
    }) => expectLater(
      DartSshSession.connect(
        hostName: server.address.address,
        credentials: credentials,
        checkHostKey: checkHostKey,
        timeout: const Duration(seconds: 5),
        asOpenSsh: asOpenSsh ?? false,
      ),
      throwsA(isA<SshFailure>()),
    );

    ServerCredentials direct() => ServerCredentials(
      userName: 'user',
      secretData: 'password',
      port: server.port,
    );

    test(
      'as OpenSSH, its banner and KEXINIT are those of OpenSSH 10',
      () async {
        await connect(direct(), asOpenSsh: true);
        final (:banner, :lists) = await hello;

        expect(banner, 'SSH-2.0-OpenSSH_10.0p2 Debian-7+deb13u4');
        expect(_hassh(lists), _openSshHassh);
        expect(_md5(_hassh(lists)), 'eeca2460550b9ded084ecf2f70a75356');
        expect(lists[3], lists[2]);
        expect(lists[5], lists[4]);
        expect(lists[7], lists[6]);
        expect(
          lists[1],
          'ssh-ed25519,ecdsa-sha2-nistp256,ecdsa-sha2-nistp384,'
          'ecdsa-sha2-nistp521,rsa-sha2-512,rsa-sha2-256',
        );
      },
    );

    test(
      'a key type kept for the host is offered first, as OpenSSH does',
      () async {
        await connect(
          direct(),
          asOpenSsh: true,
          checkHostKey: const _KnownTypes({'ssh-rsa'}),
        );
        final (:banner, :lists) = await hello;

        expect(
          lists[1],
          'rsa-sha2-512,rsa-sha2-256,ssh-ed25519,ecdsa-sha2-nistp256,'
          'ecdsa-sha2-nistp384,ecdsa-sha2-nistp521',
        );
      },
    );

    test('by default, it is dartssh2 as it always was', () async {
      await connect(direct());
      final (:banner, :lists) = await hello;

      expect(banner, 'SSH-2.0-DartSSH_2.0');
      expect(_hassh(lists), _dartSshHassh);
    });

    test('the jump host sees OpenSSH too', () async {
      await connect(
        ServerCredentials(
          userName: 'user',
          secretData: 'password',
          jumpHost: SshJumpHost(
            hostName: server.address.address,
            credentials: direct(),
          ),
        ),
        asOpenSsh: true,
      );
      final (:banner, :lists) = await hello;

      expect(banner, 'SSH-2.0-OpenSSH_10.0p2 Debian-7+deb13u4');
      expect(_hassh(lists), _openSshHassh);
    });
  });

  group('a bastion that goes silent', () {
    const patience = Duration(milliseconds: 50);
    late SSHClient bastion;

    setUp(() {
      bastion = SSHClient(_SilentSocket(), username: 'user')
        ..internals.authenticated.complete();
    });

    Future<SSHSocket> through() =>
        DartSshSession.socketThrough(bastion, '198.51.100.7', 22, patience);

    test('before the channel is open runs out of time', () async {
      await expectLater(
        through(),
        throwsA(const SshFailure(SshFailureReason.timeout)),
      );

      bastion.handlePacket(_channelOpened);
      await bastion.close();
      await pumpEventQueue();
      expect(bastion.internals.channels, isEmpty);
    });

    test('after a refusal leaves the server unreachable', () async {
      final refused = expectLater(
        through(),
        throwsA(const SshFailure(SshFailureReason.unreachable)),
      );
      await pumpEventQueue();
      bastion.handlePacket(_channelRefused);

      await refused;
      await bastion.close();
      await pumpEventQueue();
    });

    test('under an open channel does not hold its close', () async {
      final opening = through();
      await pumpEventQueue();
      bastion.handlePacket(_channelOpened);
      final server = SSHClient(await opening, username: 'user');
      unawaited(server.authenticated.then((_) {}, onError: (Object _) {}));

      await DartSshSession.closeWithin(server.close, patience);
      await bastion.close();

      expect(server.isClosed, isTrue);
      expect(bastion.internals.channels, isEmpty);
    });
  });

  group('a refused host key', () {
    // dartssh2 closes the transport over it and reports the closing.
    test('is named as such though it comes inside the abort', () {
      expect(
        sshFailureOf(
          SSHAuthAbortError(
            'Connection closed before authentication',
            SSHHostkeyError('Hostkey verification failed'),
          ),
          StackTrace.empty,
          established: false,
        ),
        const SshFailure(SshFailureReason.hostKeyRejected),
      );
    });

    test('a bare abort is still an unreachable server', () {
      expect(
        sshFailureOf(
          SSHAuthAbortError('Connection closed before authentication'),
          StackTrace.empty,
          established: false,
        ),
        const SshFailure(SshFailureReason.unreachable),
      );
    });
  });

  // A dropped session says nothing about whether the command ran.
  group('a session that ends under a command', () {
    for (final error in <Object>[
      SSHDisconnectError(11, 'by application'),
      SSHPacketError('bad packet length'),
      SftpAbortError('Connection closed'),
    ]) {
      test('${error.runtimeType} is a lost connection', () {
        expect(
          sshFailureOf(error, StackTrace.empty, established: true),
          const SshFailure(SshFailureReason.connectionLost),
        );
      });
    }

    test('a refused channel is still the command failing', () {
      expect(
        sshFailureOf(
          SSHChannelOpenError(1, 'administratively prohibited'),
          StackTrace.empty,
          established: true,
        ),
        const SshFailure(SshFailureReason.commandFailed),
      );
    });
  });

  group('keys', () {
    test('a key still closed by its passphrase is named as closed', () async {
      await expectLater(
        DartSshSession.connect(
          hostName: '192.0.2.1',
          credentials: const ServerCredentials(
            userName: 'root',
            secretData: closedKey,
          ),
          timeout: const Duration(seconds: 1),
        ),
        throwsA(const SshFailure(SshFailureReason.privateKeyClosed)),
      );
    });
  });
}

final class _KnownTypes implements HostKeyCheck {
  const _KnownTypes(this.types);

  final Set<String> types;

  @override
  Future<Set<String>> knownTypes(String hostName) async => types;

  @override
  Future<bool> admit(
    String hostName,
    String algorithm,
    String fingerprint,
  ) async => true;
}
