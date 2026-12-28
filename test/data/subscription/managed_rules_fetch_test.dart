import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/subscription/managed_rules_fetch.dart';

/// A server's rule set over a bare socket, which, unlike `HttpServer`, sees
/// the client let go: [status] with [body], or a body that never ends.
final class FakeRulesServer {
  late final ServerSocket _server;

  int status = HttpStatus.ok;
  String body = '';
  bool unending = false;

  bool _asked = false;
  final List<Socket> _sockets = [];
  final List<Future<void>> _released = [];
  final Completer<void> _answered = Completer<void>();

  Uri get rules => Uri.parse('http://127.0.0.1:${_server.port}/rules');

  /// A request came whole, and its status and the first of its body went out.
  Future<void> get answered => _answered.future.timeout(
    _patience,
    onTimeout: () =>
        fail('the server ${_asked ? 'never answered' : 'was never asked'}'),
  );

  /// The client has let go of every connection it opened.
  Future<void> get released => Future.wait(
    _released,
  ).timeout(_patience, onTimeout: () => fail('the client kept a connection'));

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_serve);
  }

  void _serve(Socket socket) {
    final released = Completer<void>();
    var request = '';
    _sockets.add(socket..done.ignore());
    _released.add(released.future);
    socket.listen(
      (bytes) {
        request += latin1.decode(bytes);
        if (request.startsWith('GET /rules ') && request.endsWith('\r\n\r\n')) {
          _asked = true;
          unawaited(_answer(socket));
        }
      },
      onDone: released.complete,
      onError: (Object _) => released.complete(),
      cancelOnError: true,
    );
  }

  Future<void> _answer(Socket socket) async {
    final length = unending ? 1 << 30 : utf8.encode(body).length;
    socket.write(
      [
        'HTTP/1.1 $status Status',
        'Content-Length: $length',
        'Connection: close',
        '',
        if (unending) ' ' else body,
      ].join('\r\n'),
    );
    await socket.flush();
    if (!_answered.isCompleted) _answered.complete();
  }

  Future<void> stop() async {
    await _server.close();
    for (final socket in _sockets) {
      socket.destroy();
    }
  }
}

const Duration _patience = Duration(seconds: 5);

void main() {
  late FakeRulesServer server;

  setUp(() async {
    server = FakeRulesServer();
    await server.start();
  });

  tearDown(() => server.stop());

  test('answers the body the server gives', () async {
    server.body = '{"version":1,"rules":[]}';

    expect(await fetchManagedRules(server.rules), '{"version":1,"rules":[]}');
  });

  test('an error answer lets go of its body unread', () async {
    server
      ..status = HttpStatus.internalServerError
      ..unending = true;

    expect(await fetchManagedRules(server.rules).timeout(_patience), isNull);
    await server.answered;
    await server.released;
  });

  test('a body still arriving at the deadline is dropped', () async {
    server.unending = true;
    const within = Duration(minutes: 7);
    final deadline = Completer<void Function()>();

    final fetched = runZoned(
      () => fetchManagedRules(server.rules, within: within),
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          final timer = parent.createTimer(zone, duration, callback);
          if (duration == within) {
            deadline.complete(() {
              timer.cancel();
              callback();
            });
          }
          return timer;
        },
      ),
    );
    await server.answered;
    final expire = await deadline.future.timeout(_patience);
    expire();

    expect(await fetched.timeout(_patience), isNull);
    await server.released;
  });

  test('a 404 says the server holds nothing there', () async {
    server.status = HttpStatus.notFound;

    expect(await fetchFromResponder(server.rules), isA<ResponderAbsent>());
  });

  test('any other refusal says nothing about what it holds', () async {
    server.status = HttpStatus.internalServerError;

    expect(await fetchFromResponder(server.rules), isA<ResponderSilent>());
  });
}
