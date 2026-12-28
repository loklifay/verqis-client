import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../core/errors.dart';
import '../../core/ip/local_networks.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import 'backup_codec.dart';
import 'webdav_account.dart';

import '../../core/digest.dart';

const AppLogger _logger = AppLogger('webdav');

const String _webDavBackupFolder = 'Verqis/';
const String _webDavBackupFile = 'verqis.backup';

const int _maxPropertiesBytes = 64 * 1024;

const String _lastModifiedQuery =
    '<?xml version="1.0" encoding="utf-8"?>'
    '<d:propfind xmlns:d="DAV:"><d:prop><d:getlastmodified/></d:prop>'
    '</d:propfind>';

abstract interface class WebDavClient {
  /// Whether the account opens the folder and a backup can be written into it.
  Future<Result<void>> check(WebDavAccount account);

  Future<Result<void>> upload(WebDavAccount account, Uint8List backup);

  Future<Result<Uint8List>> download(WebDavAccount account);

  /// Null when there is no backup yet.
  Future<Result<DateTime?>> lastUpload(WebDavAccount account);
}

/// Redirects are not followed: `HttpClient` would follow only `GET`, and a
/// moved storage is a wrong account address for the person to fix.
final class HttpWebDavClient implements WebDavClient {
  HttpWebDavClient({
    this.connectTimeout = const Duration(seconds: 15),
    this.silenceTimeout = const Duration(seconds: 60),
    this.localNetworkGranted = _granted,
    this.lookup = InternetAddress.lookup,
  });

  final Duration connectTimeout;

  /// How long nothing may move in either direction. Not a bound on the whole
  /// exchange, which on a slow uplink takes minutes for a copy of the largest
  /// size and leaves half of it in the storage when cut off.
  final Duration silenceTimeout;

  /// Asked only after a storage in the LAN did not answer: a private address
  /// may as well be reached through the tunnel, which needs no permission.
  final Future<bool> Function() localNetworkGranted;

  static Future<bool> _granted() async => true;

  /// A seam, so a test can answer a name with an address it chose.
  final Future<List<InternetAddress>> Function(String host) lookup;

  @override
  Future<Result<void>> check(WebDavAccount account) =>
      _session(account, (request) async {
        final options = await request('OPTIONS', account.folder);
        await options.drain<void>();
        _expect(options, missing: WebDavFailureReason.folderMissing);
        if (options.headers.value('dav') == null) {
          throw const WebDavFailure(WebDavFailureReason.notWebDav);
        }
        await _makeFolder(request, account);
      });

  /// A copy past the bound a restore reads is refused before the one stored
  /// is replaced.
  @override
  Future<Result<void>> upload(WebDavAccount account, Uint8List backup) async {
    if (backup.length > backupMaxBytes) {
      return const Result.failure(WebDavFailure(WebDavFailureReason.tooLarge));
    }
    return _session(account, (request) async {
      await _makeFolder(request, account);
      final put = await request(
        'PUT',
        _file(account),
        body: backup,
        contentType: ContentType.binary,
      );
      await put.drain<void>();
      _expect(put, missing: WebDavFailureReason.folderMissing);
    });
  }

  @override
  Future<Result<Uint8List>> download(WebDavAccount account) =>
      _session(account, (request) async {
        final response = await request('GET', _file(account));
        if (response.statusCode != HttpStatus.ok) {
          await response.drain<void>();
          _expect(response, missing: WebDavFailureReason.noBackup);
          throw const WebDavFailure(WebDavFailureReason.refused);
        }
        if (response.contentLength > backupMaxBytes) {
          throw const WebDavFailure(WebDavFailureReason.tooLarge);
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in request.received(response)) {
          bytes.add(chunk);
          if (bytes.length > backupMaxBytes) {
            throw const WebDavFailure(WebDavFailureReason.tooLarge);
          }
        }
        return bytes.takeBytes();
      });

  @override
  Future<Result<DateTime?>> lastUpload(WebDavAccount account) => _session(
    account,
    (request) async {
      final response = await request(
        'PROPFIND',
        _file(account),
        body: utf8.encode(_lastModifiedQuery),
        contentType: ContentType('application', 'xml', charset: 'utf-8'),
        headers: const {'Depth': '0'},
      );
      if (response.statusCode == HttpStatus.notFound) {
        await response.drain<void>();
        return null;
      }
      if (response.statusCode != HttpStatus.multiStatus) {
        await response.drain<void>();
        _expect(response, missing: WebDavFailureReason.noBackup);
        throw const WebDavFailure(WebDavFailureReason.refused);
      }
      final bytes = <int>[];
      await for (final chunk in request.received(response)) {
        bytes.addAll(chunk);
        if (bytes.length > _maxPropertiesBytes) {
          throw const WebDavFailure(WebDavFailureReason.tooLarge);
        }
      }
      final written = lastModifiedOf(utf8.decode(bytes, allowMalformed: true));
      if (written == null) {
        throw const WebDavFailure(WebDavFailureReason.refused);
      }
      return written;
    },
  );

  /// Plain HTTP goes only to an address this resolved and found local, every
  /// one the name has, since the system may pick any. A name resolved apart
  /// from the connection could answer otherwise by the time it is opened.
  Future<ConnectionTask<Socket>> _local(Uri url) async {
    final addresses = switch (InternetAddress.tryParse(url.host)) {
      final InternetAddress literal => [literal],
      null => await lookup(url.host),
    };
    if (addresses.isEmpty || !addresses.every(isLocalAddress)) {
      throw const WebDavFailure(WebDavFailureReason.insecure);
    }
    final task = await Socket.startConnect(addresses.first, url.port);
    final expiry = Timer(connectTimeout, task.cancel);
    unawaited(
      task.socket.then<void>(
        (_) => expiry.cancel(),
        onError: (Object _) => expiry.cancel(),
      ),
    );
    return task;
  }

  Uri _file(WebDavAccount account) =>
      account.folder.resolve('$_webDavBackupFolder$_webDavBackupFile');

  /// 405 means the folder already exists, 409 means the account folder is
  /// missing.
  Future<void> _makeFolder(_Exchange request, WebDavAccount account) async {
    final response = await request(
      'MKCOL',
      account.folder.resolve(_webDavBackupFolder),
    );
    await response.drain<void>();
    if (response.statusCode == HttpStatus.methodNotAllowed) return;
    if (response.statusCode == HttpStatus.conflict) {
      throw const WebDavFailure(WebDavFailureReason.folderMissing);
    }
    _expect(response, missing: WebDavFailureReason.folderMissing);
  }

  void _expect(
    HttpClientResponse response, {
    required WebDavFailureReason missing,
  }) {
    final status = response.statusCode;
    if (status >= 200 && status < 300) return;
    _logger.info('The storage answered $status');
    throw WebDavFailure(switch (status) {
      HttpStatus.unauthorized ||
      HttpStatus.forbidden => WebDavFailureReason.unauthorized,
      HttpStatus.notFound => missing,
      HttpStatus.insufficientStorage => WebDavFailureReason.full,
      _ => WebDavFailureReason.refused,
    });
  }

  Future<Result<T>> _session<T>(
    WebDavAccount account,
    Future<T> Function(_Exchange request) body,
  ) async {
    final folder = account.folder;
    final plain = folder.scheme != 'https';
    final literal = InternetAddress.tryParse(folder.host);
    if (plain && literal != null && !isLocalAddress(literal)) {
      return const Result.failure(WebDavFailure(WebDavFailureReason.insecure));
    }

    // Called only for certificates the system refused, so CA renewals pass.
    String? presented;
    final client = HttpClient()
      ..connectionTimeout = connectTimeout
      ..maxConnectionsPerHost = 1
      ..badCertificateCallback = (certificate, host, port) {
        presented = certificateFingerprint(certificate.der);
        return presented == account.certificate;
      };
    if (plain) {
      client.connectionFactory = (url, proxyHost, proxyPort) => _local(url);
    }
    final credentials = utf8.encode('${account.user}:${account.password}');
    final authorization = account.user.isEmpty
        ? null
        : 'Basic ${base64.encode(credentials)}';

    final exchange = _Exchange(client, authorization, silenceTimeout);
    try {
      return Result.success(
        await Future.any([body(exchange), exchange.silence]),
      );
    } on WebDavFailure catch (failure) {
      return Result.failure(failure);
    } on HandshakeException catch (error) {
      _logger.info('The storage did not pass the TLS handshake: $error');
      final certificate = presented ?? '';
      final changed =
          certificate.isNotEmpty &&
          account.certificate != null &&
          account.certificate != certificate;
      return Result.failure(
        WebDavFailure(
          changed
              ? WebDavFailureReason.certificateChanged
              : WebDavFailureReason.untrusted,
          certificate: certificate,
        ),
      );
    } on Object catch (error) {
      _logger.info('The storage did not answer: ${error.runtimeType}');
      return Result.failure(
        WebDavFailure(
          await _inLan(account.folder) && !await localNetworkGranted()
              ? WebDavFailureReason.localNetworkDenied
              : WebDavFailureReason.unreachable,
        ),
      );
    } finally {
      exchange.end();
      client.close(force: true);
    }
  }
}

final class _Exchange {
  _Exchange(this._client, this._authorization, this._silenceTimeout) {
    _moved();
  }

  static const int _chunkBytes = 16 * 1024;

  final HttpClient _client;
  final String? _authorization;
  final Duration _silenceTimeout;

  final Completer<Never> _silence = Completer<Never>();
  Timer? _watch;
  bool _ended = false;

  /// Fails once nothing has moved for the time allowed.
  Future<Never> get silence => _silence.future;

  void _moved() {
    if (_ended || _silence.isCompleted) return;
    _watch?.cancel();
    _watch = Timer(
      _silenceTimeout,
      () => _silence.completeError(
        TimeoutException('The storage went silent', _silenceTimeout),
      ),
    );
  }

  void end() {
    _ended = true;
    _watch?.cancel();
  }

  Future<HttpClientResponse> call(
    String method,
    Uri address, {
    Uint8List? body,
    ContentType? contentType,
    Map<String, String> headers = const {},
  }) async {
    final request = await _client.openUrl(method, address);
    request.followRedirects = false;
    if (_authorization case final String authorization) {
      request.headers.set(HttpHeaders.authorizationHeader, authorization);
    }
    headers.forEach(request.headers.set);
    if (body != null) {
      request.headers.contentType = contentType ?? ContentType.json;
      request.contentLength = body.length;
      await request.addStream(_sent(body));
    }
    final response = await request.close();
    _moved();
    return response;
  }

  /// The next piece is asked for only once the socket took the one before.
  Stream<List<int>> _sent(Uint8List body) async* {
    for (var start = 0; start < body.length; start += _chunkBytes) {
      yield Uint8List.sublistView(
        body,
        start,
        math.min(start + _chunkBytes, body.length),
      );
      _moved();
    }
  }

  Stream<List<int>> received(HttpClientResponse response) =>
      response.map((chunk) {
        _moved();
        return chunk;
      });
}

/// Lower-case hex SHA-256 of a DER certificate.
String certificateFingerprint(List<int> der) => sha256Hex(der);

/// Accepts any prefix of the `DAV:` namespace (`d:`, `D:`, `lp1:`, none).
DateTime? lastModifiedOf(String multistatus) {
  final match = RegExp(
    r'<(?:[A-Za-z][\w.-]*:)?getlastmodified(?:\s[^>]*)?>\s*([^<]+?)\s*</',
  ).firstMatch(multistatus);
  final value = match?.group(1);
  if (value == null) return null;
  try {
    return HttpDate.parse(value);
  } on HttpException {
    return null;
  }
}

Future<bool> _inLan(Uri folder) async {
  if (isLanHost(folder.host)) return true;
  if (InternetAddress.tryParse(folder.host) != null) return false;
  try {
    final resolved = await InternetAddress.lookup(folder.host);
    return resolved.isNotEmpty &&
        resolved.every((address) => isLanHost(address.address));
  } on SocketException {
    return false;
  }
}
