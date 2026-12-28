import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/desktop/service_pipe_owner.dart';
import 'package:verqis_client/data/desktop/service_socket.dart';
import 'package:win32/win32.dart';

/// Pipe names are the machine's: another run of this file at the same time
/// would otherwise share each pipe with this one.
String _pipe(String name) => '\\\\.\\pipe\\$name-$pid';

/// A pipe of this account's own making, as an impostor holding the name would.
HANDLE _ownPipe(String name, {int instances = 4}) => CreateNamedPipe(
  PCWSTR(name.toNativeUtf16()),
  const FILE_FLAGS_AND_ATTRIBUTES(0x00000003), // PIPE_ACCESS_DUPLEX
  const NAMED_PIPE_MODE(0),
  instances,
  4096,
  4096,
  0,
  nullptr,
);

Future<Win32Result<bool>> _peekUntilBroken(HANDLE server) async {
  var peek = PeekNamedPipe(server, null, 0, null, null, null);
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (peek.error != ERROR_BROKEN_PIPE && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    peek = PeekNamedPipe(server, null, 0, null, null, null);
  }
  return peek;
}

void main() {
  group('who may carry a session', () {
    test('a privileged owner carries one, strict or not', () {
      for (final lenient in <bool>[true, false]) {
        expect(
          sessionMayBeWritten(ServicePipeOwner.privileged, lenient: lenient),
          isTrue,
        );
      }
    });

    test('an absent pipe is left to the caller to fail on', () {
      expect(
        sessionMayBeWritten(ServicePipeOwner.absent, lenient: false),
        isTrue,
      );
    });

    test('an ordinary owner is refused where asserts are off', () {
      expect(
        sessionMayBeWritten(ServicePipeOwner.unprivileged, lenient: false),
        isFalse,
      );
      expect(
        sessionMayBeWritten(ServicePipeOwner.unprivileged, lenient: true),
        isTrue,
      );
    });

    test('a pipe that stayed busy opened nothing to refuse', () {
      expect(
        sessionMayBeWritten(ServicePipeOwner.busy, lenient: false),
        isTrue,
      );
    });

    test('an owner that could not be read is refused too', () {
      expect(
        sessionMayBeWritten(ServicePipeOwner.unknown, lenient: false),
        isFalse,
      );
    });
  });

  group('reading the owner off a real pipe', () {
    ServicePipeOwner ownerOf(String name) {
      final opened = openServicePipe(name);
      if (opened.handle != 0) {
        CloseHandle(HANDLE(Pointer<Void>.fromAddress(opened.handle)));
      }
      return opened.owner;
    }

    test('a pipe this account made is not a service', () {
      final name = _pipe('VerqisOwnerTest');
      final server = _ownPipe(name);
      expect(server.address, isNot(-1), reason: 'the test pipe did not open');
      addTearDown(() => CloseHandle(server));

      expect(ownerOf(name), ServicePipeOwner.unprivileged);
    }, skip: !Platform.isWindows);

    test('a name nobody holds is absent', () {
      expect(ownerOf(_pipe('VerqisNobodyHoldsThis')), ServicePipeOwner.absent);
    }, skip: !Platform.isWindows);

    test('a pipe every instance of which stays taken is busy', () {
      final name = _pipe('VerqisBusyTest');
      final server = _ownPipe(name, instances: 1);
      addTearDown(() => CloseHandle(server));
      final first = openServicePipe(name);
      addTearDown(
        () => CloseHandle(HANDLE(Pointer<Void>.fromAddress(first.handle))),
      );

      expect(ownerOf(name), ServicePipeOwner.busy);
    }, skip: !Platform.isWindows);

    test('a pipe that stays taken is given up on within the patience', () {
      final name = _pipe('VerqisPatienceTest');
      final server = _ownPipe(name, instances: 1);
      addTearDown(() => CloseHandle(server));
      final first = openServicePipe(name);
      addTearDown(
        () => CloseHandle(HANDLE(Pointer<Void>.fromAddress(first.handle))),
      );
      const patience = Duration(milliseconds: 1500);
      final waited = Stopwatch()..start();

      expect(
        openServicePipe(name, patience: patience).owner,
        ServicePipeOwner.busy,
      );
      expect(waited.elapsed, greaterThanOrEqualTo(patience * 0.9));
      // Short of the 3 s it waits unless told otherwise.
      expect(waited.elapsed, lessThan(const Duration(seconds: 3)));
    }, skip: !Platform.isWindows);

    test('a name that is not a pipe leaves the owner unknown', () {
      expect(ownerOf(r'\\.\pipe\'), ServicePipeOwner.unknown);
    }, skip: !Platform.isWindows);
  });

  group('the socket refuses an impostor', () {
    Matcher throwsImpostor() =>
        throwsA(const TunnelFailure(TunnelFailureReason.serviceImpostor));

    test('a session is withheld from a pipe an ordinary account holds', () {
      final name = _pipe('VerqisImpostorTest');
      final server = _ownPipe(name);
      addTearDown(() => CloseHandle(server));

      expect(
        LineServiceSocket.connectPipe(pipe: name, lenient: false),
        throwsImpostor(),
      );
    }, skip: !Platform.isWindows);

    test('an owner that could not be read is refused as well', () {
      expect(
        LineServiceSocket.connectPipe(pipe: r'\\.\pipe\', lenient: false),
        throwsImpostor(),
      );
    }, skip: !Platform.isWindows);

    test('an absent pipe still reports the service as unavailable', () {
      expect(
        LineServiceSocket.connectPipe(
          pipe: _pipe('VerqisNobodyHoldsThis'),
          lenient: false,
        ),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );
    }, skip: !Platform.isWindows);
  });

  group('lines over a real pipe', () {
    test('a line goes out, a line comes back, and a closed end ends', () async {
      final name = _pipe('VerqisLineTest');
      final server = _ownPipe(name);
      var serverOpen = true;
      addTearDown(() {
        if (serverOpen) CloseHandle(server);
      });
      final socket = await LineServiceSocket.connectPipe(
        pipe: name,
        lenient: true,
      );
      addTearDown(socket.close);

      await socket.write('hello');
      expect(_readFrom(server), 'hello\n');

      _writeTo(server, 'answer\n');
      expect(await socket.read(), 'answer');

      CloseHandle(server);
      serverOpen = false;
      expect(await socket.read(), isNull);
    }, skip: !Platform.isWindows);

    test('closing during a read lets the pipe go at once', () async {
      final name = _pipe('VerqisCloseTest');
      final server = _ownPipe(name);
      addTearDown(() => CloseHandle(server));
      final socket = await LineServiceSocket.connectPipe(
        pipe: name,
        lenient: true,
      );

      final pending = socket.read();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await socket.close();

      expect(await pending.timeout(const Duration(seconds: 2)), isNull);
      final peek = await _peekUntilBroken(server);
      expect(peek.value, isFalse);
      expect(peek.error, ERROR_BROKEN_PIPE);
    }, skip: !Platform.isWindows);

    test('closing as a read begins still ends it', () async {
      final name = _pipe('VerqisCloseRaceTest');
      final server = _ownPipe(name);
      addTearDown(() => CloseHandle(server));
      final socket = await LineServiceSocket.connectPipe(
        pipe: name,
        lenient: true,
      );

      final pending = socket.read();
      await socket.close();

      expect(await pending.timeout(const Duration(seconds: 2)), isNull);
    }, skip: !Platform.isWindows);

    // A read hands out at most 8 KiB, so the lines end around that boundary.
    test('a long answer arrives byte for byte across the reads', () async {
      final name = _pipe('VerqisChunkTest');
      final server = _ownPipe(name);
      addTearDown(() => CloseHandle(server));
      final socket = await LineServiceSocket.connectPipe(
        pipe: name,
        lenient: true,
      );
      addTearDown(socket.close);
      String line(int length, int seed) => String.fromCharCodes([
        for (var index = 0; index < length; index++)
          0x21 + (index * 7 + seed) % 90,
      ]);
      final lines = [line(8191, 1), line(8192, 2), line(20000, 3)];
      final text = '${lines.join('\n')}\n';

      final address = server.address;
      final writing = Isolate.run(
        () => _writeTo(HANDLE(Pointer<Void>.fromAddress(address)), text),
      );
      for (final expected in lines) {
        expect(await socket.read(), expected);
      }
      await writing;
    }, skip: !Platform.isWindows);

    test('closing during a stuck write does not hang', () async {
      final name = _pipe('VerqisStuckWriteTest');
      final server = _ownPipe(name);
      addTearDown(() => CloseHandle(server));
      final socket = await LineServiceSocket.connectPipe(
        pipe: name,
        lenient: true,
      );

      final writing = socket.write('x' * 65536);
      // Listened to before the close, so its failure is never an unhandled one.
      final failed = expectLater(writing, throwsA(isA<TunnelFailure>()));
      await Future<void>.delayed(const Duration(milliseconds: 100));

      await socket.close().timeout(const Duration(seconds: 2));
      await failed;
    }, skip: !Platform.isWindows);
  });

  group('a unix socket', () {
    late Directory directory;
    late String path;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('service_socket');
      path = '${directory.path}/service.sock';
      addTearDown(() => directory.delete(recursive: true));
    });

    Future<ServerSocket> serve() async {
      final server = await ServerSocket.bind(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
      addTearDown(server.close);
      return server;
    }

    test('one this account serves is not a service', () async {
      final server = await serve();
      final peer = server.first;
      final socket = await Socket.connect(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
      addTearDown(socket.destroy);
      addTearDown(() async => (await peer).destroy());

      expect(unixPeerOwner(socket), ServicePipeOwner.unprivileged);
    }, skip: !Platform.isLinux || _runAsRoot);

    test('a session is withheld from it', () async {
      final server = await serve();
      server.listen((peer) => addTearDown(peer.destroy));

      expect(
        LineServiceSocket.connectUnix(path: path, lenient: false),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceImpostor)),
      );
    }, skip: !Platform.isLinux || _runAsRoot);

    test('a path nobody serves reports the service as unavailable', () {
      expect(
        LineServiceSocket.connectUnix(path: path, lenient: false),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );
    }, skip: !Platform.isLinux);

    test('a line goes out, a line comes back, and a closed end ends', () async {
      final server = await serve();
      final peers = StreamIterator<Socket>(server);
      final socket = await LineServiceSocket.connectUnix(
        path: path,
        lenient: true,
      );
      addTearDown(socket.close);
      expect(await peers.moveNext(), isTrue);
      final peer = peers.current;
      final received = StreamIterator<List<int>>(peer);

      await socket.write('hello');
      expect(await received.moveNext(), isTrue);
      expect(String.fromCharCodes(received.current), 'hello\n');

      peer.write('first\nsec');
      await peer.flush();
      peer.write('ond\n');
      await peer.flush();
      expect(await socket.read(), 'first');
      expect(await socket.read(), 'second');

      await peer.close();
      expect(await socket.read(), isNull);
    }, skip: !Platform.isLinux);

    test('closing during a read ends it', () async {
      final server = await serve();
      server.listen((peer) => addTearDown(peer.destroy));
      final socket = await LineServiceSocket.connectUnix(
        path: path,
        lenient: true,
      );

      final pending = socket.read();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await socket.close();

      expect(await pending.timeout(const Duration(seconds: 2)), isNull);
    }, skip: !Platform.isLinux);
  });
}

/// The peer is root then, and the socket would rightly pass for the service.
final bool _runAsRoot =
    Platform.isLinux &&
    Process.runSync('id', ['-u']).stdout.toString().trim() == '0';

String _readFrom(HANDLE pipe) {
  final buffer = calloc<Uint8>(256);
  final count = calloc<Uint32>();
  try {
    ReadFile(pipe, buffer, 256, count, null);
    return String.fromCharCodes(buffer.asTypedList(count.value));
  } finally {
    calloc
      ..free(buffer)
      ..free(count);
  }
}

void _writeTo(HANDLE pipe, String text) {
  final bytes = text.toNativeUtf8();
  final count = calloc<Uint32>();
  try {
    WriteFile(pipe, bytes.cast(), text.length, count, null);
  } finally {
    calloc
      ..free(bytes)
      ..free(count);
  }
}
