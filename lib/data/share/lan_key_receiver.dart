import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../core/ip/local_networks.dart';
import '../../core/ip/subnet.dart';
import '../../core/logging/app_logger.dart';

const AppLogger _logger = AppLogger('lan-import');

const int _bodyLimit = 256 * 1024;

const List<String> _privateNetworks = <String>[
  '192.168.0.0/16',
  '10.0.0.0/8',
  '172.16.0.0/12',
];

/// Tunnel adapters carry private addresses too, unreachable from the LAN.
final RegExp _tunnelAdapter = RegExp(
  r'^(tun|wg|ppp|verqis|amnezia)',
  caseSensitive: false,
);

/// The page, already in the device's language and colours, and the answers
/// to a send. [html] carries [nonceMark] wherever each response's nonce goes.
final class LanPage {
  const LanPage({
    required this.html,
    required this.sent,
    required this.rejected,
    required this.unreachable,
  });

  static const String nonceMark = '{{nonce}}';

  final String html;
  final String sent;
  final String rejected;
  final String unreachable;
}

/// Likeliest first: an address in [underneath], the subnet of the network the
/// machine goes out by, since virtual and hotspot adapters carry private
/// addresses too, then home routers' `192.168.x.x`.
List<InternetAddress> lanAddressesOf(
  Iterable<({String adapter, InternetAddress address})> interfaces, {
  String? underneath,
}) {
  final candidates = [
    for (final (:adapter, :address) in interfaces)
      if (address.type == InternetAddressType.IPv4 &&
          !_tunnelAdapter.hasMatch(adapter) &&
          _privateNetworks.any(
            (network) => cidrContains(network, address.address),
          ))
        address,
  ];
  int rank(InternetAddress address) =>
      underneath != null && cidrContains(underneath, address.address)
      ? -1
      : _privateNetworks.indexWhere(
          (network) => cidrContains(network, address.address),
        );
  candidates.sort((first, second) => rank(first).compareTo(rank(second)));
  return candidates;
}

Future<List<InternetAddress>> lanAddresses({String? underneath}) async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  return lanAddressesOf([
    for (final interface in interfaces)
      for (final address in interface.addresses)
        (adapter: interface.name, address: address),
  ], underneath: underneath);
}

abstract interface class LanKeyInbox {
  /// Carries the address, the port and the token.
  Uri get link;

  Future<void> close();
}

typedef LanKeyInboxOpener = Future<LanKeyInbox> Function({
  required InternetAddress address,
  required LanPage page,
  required Future<bool> Function(String text) onKey,
});

/// Plain HTTP, since browsers deny WebCrypto on a bare address and a
/// self-signed certificate stops at a warning. Guarded by a one-time 128-bit
/// path token, local-only peers, and nothing accepted after the first key.
final class LanKeyReceiver implements LanKeyInbox {
  LanKeyReceiver._(this._server, this._token, this._page, this._onKey)
    // Taken while bound: a closed server has no address.
    : link = Uri(
        scheme: 'http',
        host: _server.address.address,
        port: _server.port,
        path: '/$_token',
      ) {
    _server.listen(
      (request) => unawaited(_handle(request)),
      onError: (Object error, StackTrace stackTrace) =>
          _logger.warning('Listener failed', error, stackTrace),
    );
  }

  static Future<LanKeyInbox> open({
    required InternetAddress address,
    required LanPage page,
    required Future<bool> Function(String text) onKey,
    Random? random,
  }) async {
    final server = await HttpServer.bind(address, 0);
    final source = random ?? Random.secure();
    final token = base64Url
        .encode([for (var index = 0; index < 16; index++) source.nextInt(256)])
        .replaceAll('=', '');
    return LanKeyReceiver._(server, token, page, onKey);
  }

  final HttpServer _server;
  final String _token;
  final LanPage _page;
  final Future<bool> Function(String text) _onKey;

  /// Set while a key is read, so two phones cannot both reach [_onKey].
  bool _busy = false;

  @override
  final Uri link;

  @override
  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..headers.set('Referrer-Policy', 'no-referrer')
      ..headers.set('X-Content-Type-Options', 'nosniff');
    try {
      final remote = request.connectionInfo?.remoteAddress;
      if (remote == null || !isLocalAddress(remote)) {
        await _answer(response, HttpStatus.forbidden);
      } else if (!_sameToken(request.uri.path)) {
        await _answer(response, HttpStatus.notFound);
      } else if (request.method == 'GET') {
        await _servePage(response);
      } else if (request.method == 'POST') {
        await _receive(request, response);
      } else {
        await _answer(response, HttpStatus.methodNotAllowed);
      }
    } on Exception catch (error, stackTrace) {
      _logger.warning('Request failed', error, stackTrace);
      await response.close();
    }
  }

  /// Constant-time: the token is the page's only secret.
  bool _sameToken(String path) {
    final expected = '/$_token';
    if (path.length != expected.length) return false;
    var difference = 0;
    for (var index = 0; index < path.length; index++) {
      difference |= path.codeUnitAt(index) ^ expected.codeUnitAt(index);
    }
    return difference == 0;
  }

  Future<void> _receive(HttpRequest request, HttpResponse response) async {
    if (_busy) {
      await _answer(response, HttpStatus.conflict, _page.unreachable);
      return;
    }
    _busy = true;
    var accepted = false;
    try {
      final body = BytesBuilder(copy: false);
      await for (final chunk in request) {
        body.add(chunk);
        if (body.length > _bodyLimit) {
          await _answer(
            response,
            HttpStatus.requestEntityTooLarge,
            _page.rejected,
          );
          return;
        }
      }
      final text = utf8.decode(body.takeBytes(), allowMalformed: true);
      accepted = await _onKey(text);
      if (!accepted) {
        await _answer(response, HttpStatus.unprocessableEntity, _page.rejected);
        return;
      }
      await _answer(response, HttpStatus.ok, _page.sent);
    } finally {
      // The owner forgets the receiver once a key is taken, so it closes here.
      if (accepted) {
        await close();
      } else {
        _busy = false;
      }
    }
  }

  Future<void> _answer(
    HttpResponse response,
    int status, [
    String message = '',
  ]) async {
    response
      ..statusCode = status
      ..headers.contentType = ContentType.text
      ..write(message);
    await response.close();
  }

  Future<void> _servePage(HttpResponse response) async {
    final nonce = base64Url.encode([
      for (var index = 0; index < 12; index++) Random.secure().nextInt(256),
    ]);
    response
      ..headers.contentType = ContentType.html
      ..headers.set(
        'Content-Security-Policy',
        "default-src 'none'; connect-src 'self'; "
            "style-src 'nonce-$nonce'; script-src 'nonce-$nonce'",
      )
      ..write(_page.html.replaceAll(LanPage.nonceMark, nonce));
    await response.close();
  }
}
