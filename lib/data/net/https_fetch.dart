import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/https_url.dart';
import '../../core/logging/app_logger.dart';

const AppLogger _logger = AppLogger('https');

enum HttpsFetchFailure {
  /// Not `https`, a redirect off it or past five, or an answer other than 200
  /// below 500 and other than 429.
  refused,

  /// A 429 or an answer of 500 or above: the server is there and failing.
  /// Its headers are read, `retry-after` among them.
  unavailable,

  unreachable,

  tooLarge,

  /// A 304 to a request carrying `if-none-match`: the copy the asker holds
  /// stands. Its headers are read.
  unchanged,
}

/// Exactly one of [body] and [failure] is set. Header names are lowercased.
typedef HttpsAnswer = ({
  String? body,
  Map<String, String> headers,
  HttpsFetchFailure? failure,
});

/// The loopback port of this app's own proxy-mode session. The app's requests
/// use it only when they ask for it.
typedef HttpsProxy = ({int port, String user, String password});

/// A forced close on timeout cannot abort a TLS handshake, `dart:io` has no
/// way to. [what] names the fetch in the log, the address never goes there. A
/// fetch that reached nothing is retried through [via], each within [limit].
Future<HttpsAnswer> fetchHttps(
  Uri url, {
  required String what,
  required int maxBytes,
  Map<String, String> headers = const {},
  Map<String, String> hostHeaders = const {},
  Duration limit = const Duration(seconds: 30),
  HttpsProxy? via,
}) async {
  final answer = await fetchHttpsBytes(
    url,
    what: what,
    maxBytes: maxBytes,
    headers: headers,
    hostHeaders: hostHeaders,
    limit: limit,
    via: via,
  );
  final bytes = answer.bytes;
  return (
    body: bytes == null ? null : utf8.decode(bytes, allowMalformed: true),
    headers: answer.headers,
    failure: answer.failure,
  );
}

/// [fetchHttps] for a body that is not text.
typedef HttpsBytes = ({
  Uint8List? bytes,
  Map<String, String> headers,
  HttpsFetchFailure? failure,
});

Future<HttpsBytes> fetchHttpsBytes(
  Uri url, {
  required String what,
  required int maxBytes,
  Map<String, String> headers = const {},
  Map<String, String> hostHeaders = const {},
  Duration limit = const Duration(seconds: 30),
  HttpsProxy? via,
}) async {
  if (httpsUrl(url.toString()) == null) {
    return (
      bytes: null,
      headers: const <String, String>{},
      failure: HttpsFetchFailure.refused,
    );
  }
  // A redirect to another host loses them.
  Map<String, String> headersOf(Uri hop) =>
      hop.host == url.host ? {...headers, ...hostHeaders} : headers;
  final direct = await _attempt(url, null, what, maxBytes, headersOf, limit);
  if (direct.failure != HttpsFetchFailure.unreachable) return direct;
  final proxy = _proxyLine(via);
  if (proxy == null) return direct;
  _logger.info('$what goes through the proxy session');
  return _attempt(url, proxy, what, maxBytes, headersOf, limit);
}

/// Null when there is no port or `dart:io` cannot spell its credentials: its
/// proxy line splits on `;` and takes the user up to the first `:`.
String? _proxyLine(HttpsProxy? via) {
  if (via == null) return null;
  final (:port, :user, :password) = via;
  final spellable =
      user.isNotEmpty &&
      password.isNotEmpty &&
      !user.contains(':') &&
      !'$user$password'.contains(';') &&
      user.trim() == user &&
      password.trim() == password;
  if (!spellable) {
    _logger.info('The proxy session credentials cannot be handed to dart:io');
    return null;
  }
  return 'PROXY $user:$password@127.0.0.1:$port';
}

Future<HttpsBytes> _attempt(
  Uri url,
  String? proxy,
  String what,
  int maxBytes,
  Map<String, String> Function(Uri hop) headersOf,
  Duration limit,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..maxConnectionsPerHost = 1;
  if (proxy != null) client.findProxy = (_) => proxy;
  try {
    return await _fetch(url, client, what, maxBytes, headersOf).timeout(
      limit,
      onTimeout: () => (
        bytes: null,
        headers: const <String, String>{},
        failure: HttpsFetchFailure.unreachable,
      ),
    );
  } finally {
    client.close(force: true);
  }
}

const int _maxRedirects = 5;

const Set<int> _redirectStatuses = {
  HttpStatus.movedPermanently,
  HttpStatus.found,
  HttpStatus.seeOther,
  HttpStatus.temporaryRedirect,
  HttpStatus.permanentRedirect,
};

/// Redirects are followed here, not by `HttpClient`: it would send the device
/// headers to an `http` hop before anyone could look at its address.
Future<HttpsBytes> _fetch(
  Uri url,
  HttpClient client,
  String what,
  int maxBytes,
  Map<String, String> Function(Uri hop) headersOf,
) async {
  HttpsBytes failed(HttpsFetchFailure failure) =>
      (bytes: null, headers: const <String, String>{}, failure: failure);
  try {
    var hop = url;
    var redirects = 0;
    HttpClientResponse response;
    while (true) {
      final request = await client.getUrl(hop)
        ..followRedirects = false;
      headersOf(hop).forEach(request.headers.set);
      response = await request.close();
      if (!_redirectStatuses.contains(response.statusCode)) break;
      await response.drain<void>();
      final location = response.headers.value(HttpHeaders.locationHeader);
      final next = location == null
          ? null
          : httpsUrl(hop.resolve(location).toString());
      if (next == null) {
        _logger.warning('$what redirected off HTTPS');
        return failed(HttpsFetchFailure.refused);
      }
      if (++redirects > _maxRedirects) {
        _logger.warning('$what redirected more than $_maxRedirects times');
        return failed(HttpsFetchFailure.refused);
      }
      hop = next;
    }

    if (response.statusCode == HttpStatus.notModified &&
        headersOf(url).containsKey('if-none-match')) {
      await response.drain<void>();
      return (
        bytes: null,
        headers: _headersOf(response),
        failure: HttpsFetchFailure.unchanged,
      );
    }
    if (response.statusCode != HttpStatus.ok) {
      _logger.warning('$what answered ${response.statusCode}');
      final status = response.statusCode;
      return status == HttpStatus.tooManyRequests ||
              status >= HttpStatus.internalServerError
          ? (
              bytes: null,
              headers: _headersOf(response),
              failure: HttpsFetchFailure.unavailable,
            )
          : failed(HttpsFetchFailure.refused);
    }
    if (response.contentLength > maxBytes) {
      return failed(HttpsFetchFailure.tooLarge);
    }

    // A chunked answer declares no length.
    final bytes = BytesBuilder();
    await for (final chunk in response) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) return failed(HttpsFetchFailure.tooLarge);
    }
    return (
      bytes: bytes.takeBytes(),
      headers: _headersOf(response),
      failure: null,
    );
  } on Object catch (error) {
    // Runs unattended with nobody to catch it.
    _logger.warning('$what did not arrive: $error');
    return failed(HttpsFetchFailure.unreachable);
  }
}

/// When a `retry-after` in [headers] lets the next ask go, in seconds or as
/// an HTTP date. Null when there is none or it cannot be read.
DateTime? retryAfterOf(Map<String, String> headers, DateTime now) {
  final value = headers['retry-after']?.trim();
  if (value == null || value.isEmpty) return null;
  if (int.tryParse(value) case final seconds?) {
    return seconds < 0 ? null : now.add(Duration(seconds: seconds));
  }
  try {
    return HttpDate.parse(value);
  } on HttpException {
    _logger.info('An unreadable retry-after was ignored');
    return null;
  }
}

Map<String, String> _headersOf(HttpClientResponse response) {
  final answered = <String, String>{};
  response.headers.forEach(
    (name, values) => answered[name.toLowerCase()] = values.join(','),
  );
  return answered;
}

/// [status] is null when nothing answered. [body] is read whatever the status,
/// as OAuth says why in its refusals.
typedef HttpsReply = ({int? status, String? body});

/// No redirect is followed: a POST is not repeated somewhere else.
Future<HttpsReply> postHttps(
  Uri url, {
  required String what,
  required String body,
  required String contentType,
  Map<String, String> headers = const {},
  String method = 'POST',
  int maxBytes = 64 * 1024,
  Duration limit = const Duration(seconds: 30),
}) async {
  if (httpsUrl(url.toString()) == null) return (status: null, body: null);
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..maxConnectionsPerHost = 1;
  try {
    return await _post(
      method,
      url,
      client,
      what,
      body,
      contentType,
      headers,
      maxBytes,
    ).timeout(limit, onTimeout: () => (status: null, body: null));
  } finally {
    client.close(force: true);
  }
}

Future<HttpsReply> _post(
  String method,
  Uri url,
  HttpClient client,
  String what,
  String body,
  String contentType,
  Map<String, String> headers,
  int maxBytes,
) async {
  try {
    final request = await client.openUrl(method, url)
      ..followRedirects = false;
    headers.forEach(request.headers.set);
    request.headers.contentType = ContentType.parse(contentType);
    request.write(body);
    final response = await request.close();
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
      if (bytes.length > maxBytes) return (status: null, body: null);
    }
    return (
      status: response.statusCode,
      body: utf8.decode(bytes, allowMalformed: true),
    );
  } on Object catch (error) {
    _logger.warning('$what did not arrive: $error');
    return (status: null, body: null);
  }
}
