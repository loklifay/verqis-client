import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../core/ids.dart';
import '../../core/logging/app_logger.dart';
import 'gateway_envelope.dart';
import 'gateway_identity.dart';
import 'gateway_mirrors.dart';

/// What one request to the gateway came to.
sealed class GatewayResponse {
  const GatewayResponse();
}

/// [status] is the `http_status` the answer names, or the HTTP status when it
/// names none. [body] is the answer opened, empty when it was not JSON.
/// [sealed] means it opened under the request's own key.
final class GatewayAnswered extends GatewayResponse {
  const GatewayAnswered({
    required this.status,
    required this.body,
    this.sealed = true,
  });

  final int status;
  final Map<String, Object?> body;
  final bool sealed;

  String get message => switch (body['message']) {
    final String message => message,
    _ => '',
  };
}

/// [sent] says the request left whole before the connection failed, so the
/// gateway may have acted on it.
final class GatewayUnreached extends GatewayResponse {
  const GatewayUnreached({required this.sent});

  final bool sent;
}

abstract interface class GatewayTransport {
  /// [path] relative to the gateway, as `v1/account_info`. [again] walks the
  /// routes once more under the same id while the deadline allows, for a
  /// request that may arrive twice.
  Future<GatewayResponse> post(
    String path,
    Map<String, Object?> request, {
    bool again = false,
  });
}

final Uri gatewayAddress = Uri.parse('http://gw.amnezia.org:80/');

const Duration _deadline = Duration(seconds: 90);

/// The gateway left silent this long has the mirrors looked up meanwhile.
const Duration _lookAheadAfter = Duration(seconds: 3);

const int _maxBytes = 1 << 20;

const AppLogger _logger = AppLogger('premium');

/// The same sealed request, under the same id, goes where it was answered
/// last, then to the gateway, then through the mirrors until something only
/// the gateway could have written comes back, all within one deadline.
class RoutedGatewayTransport implements GatewayTransport {
  RoutedGatewayTransport({
    required this._exchange,
    required this._identity,
    this._mirrors,
    Random? random,
    Duration Function()? clock,
  }) : _random = random ?? Random.secure(),
       _clock = clock ?? _monotonic();

  /// One sealed request to one address, given up after `within`.
  final Future<GatewayResponse> Function(
    Uri url,
    GatewaySeal seal,
    String requestId,
    Duration within,
  )
  _exchange;

  /// Null in a build given none: nothing is sent anywhere.
  final GatewayIdentity? _identity;
  final GatewayMirrors? _mirrors;
  final Random _random;

  /// Monotonic: the deadline must not stretch or vanish with the wall clock.
  final Duration Function() _clock;
  Uri? _answered;
  bool _known = false;
  Future<Uri?>? _recalling;

  @override
  Future<GatewayResponse> post(
    String path,
    Map<String, Object?> request, {
    bool again = false,
  }) async {
    final identity = _identity;
    if (identity == null) return const GatewayUnreached(sent: false);
    final seal = GatewaySeal.of(
      request,
      publicKey: identity.publicKey,
      random: _random,
    );
    final requestId = newUuid();
    final started = _clock();
    final ends = started + _deadline;
    Duration left() => ends - _clock();
    final trace = <String>[];
    GatewayAnswered? unsealed;
    var sent = false;
    Future<List<Uri>>? lookup;
    Future<List<Uri>> lookUp() => lookup ??= _candidates(request);
    Future<T> bounded<T>(Future<T> step, T otherwise) {
      final within = left();
      if (within <= Duration.zero) return Future.value(otherwise);
      return step.timeout(within, onTimeout: () => otherwise);
    }

    Future<GatewayResponse?> attempt(
      Set<Uri> tried,
      Uri base,
      String stage,
    ) async {
      if (!tried.add(base)) return null;
      final within = left();
      if (within <= Duration.zero) return null;
      final response = await _exchange(
        base.resolve(path),
        seal,
        requestId,
        within,
      );
      switch (response) {
        case GatewayAnswered(sealed: true):
          trace.add('$stage answered');
          unawaited(_aside(_remember(base)));
          return response;
        case GatewayAnswered(:final status):
          trace.add('$stage unsealed $status');
          unsealed = response;
        case GatewayUnreached(sent: true):
          trace.add('$stage lost');
          sent = true;
        case GatewayUnreached():
          trace.add('$stage unreached');
      }
      return null;
    }

    GatewayResponse done(GatewayResponse response) {
      final took = (_clock() - started).inMilliseconds;
      final route = trace.join(', ');
      if (trace.length > 1) {
        _logger.info('$path through $route in $took ms');
      } else {
        _logger.debug('$path through $route in $took ms');
      }
      return response;
    }

    for (var round = 0; round < (again ? 2 : 1); round++) {
      if (left() <= Duration.zero) break;
      final tried = <Uri>{};
      final remembered = await bounded(_recall(), null);
      if (remembered != null) {
        if (remembered != gatewayAddress) unawaited(lookUp());
        if (await attempt(tried, remembered, 'remembered')
            case final response?) {
          return done(response);
        }
        unawaited(_aside(_forget(remembered)));
      }
      final early = Timer(_lookAheadAfter, () => unawaited(lookUp()));
      final direct = await attempt(tried, gatewayAddress, 'direct');
      early.cancel();
      if (direct != null) return done(direct);
      if (_mirrors == null) continue;
      final candidates = await bounded(lookUp(), const <Uri>[]);
      for (final (index, base) in candidates.indexed) {
        if (left() <= Duration.zero) break;
        if (await attempt(
              tried,
              base,
              'mirror ${index + 1}/${candidates.length}',
            )
            case final response?) {
          return done(response);
        }
      }
    }
    final took = (_clock() - started).inMilliseconds;
    _logger.warning(
      '$path reached nowhere in $took ms: '
      '${trace.isEmpty ? 'nothing tried' : trace.join(', ')}',
    );
    return unsealed ?? GatewayUnreached(sent: sent);
  }

  /// Never fails: a lookup that broke leaves only the gateway itself.
  Future<List<Uri>> _candidates(Map<String, Object?> request) async {
    final mirrors = _mirrors;
    if (mirrors == null) return const [];
    try {
      return await mirrors.candidates(
        service: _text(request['service_type']),
        country: _text(request['user_country_code']),
      );
    } on Exception catch (error) {
      _logger.warning('The mirrors were not looked up', error);
      return const [];
    }
  }

  Future<Uri?> _recall() async {
    if (_known) return _answered;
    final recalled = await (_recalling ??=
        _mirrors?.preferred() ?? Future<Uri?>.value());
    if (!_known) {
      _known = true;
      _answered = recalled;
    }
    return _answered;
  }

  Future<void> _remember(Uri base) async {
    _known = true;
    if (base == _answered) return;
    _answered = base;
    _logger.info(
      base == gatewayAddress
          ? 'The gateway answered directly'
          : 'The gateway answered through a mirror',
    );
    await _mirrors?.prefer(base);
  }

  /// A route that let a request down is not worth its wait next time.
  Future<void> _forget(Uri base) async {
    if (_answered != base) return;
    _answered = null;
    await _mirrors?.forget(base);
  }

  /// The route kept for next time is a convenience: an answer in hand does
  /// not wait for it, nor fail with it.
  Future<void> _aside(Future<void> write) async {
    try {
      await write;
    } on Object catch (error, stackTrace) {
      _logger.warning(
        'The route was not kept for next time',
        error,
        stackTrace,
      );
    }
  }
}

String? _text(Object? value) => value is String ? value : null;

Duration Function() _monotonic() {
  final watch = Stopwatch()..start();
  return () => watch.elapsed;
}

/// Straight out, never through a proxy from the environment. The first
/// answer of a session was seen to take longer than the original's twelve
/// seconds.
final class IoGatewayTransport extends RoutedGatewayTransport {
  IoGatewayTransport({
    required super.identity,
    Duration limit = const Duration(seconds: 30),
    super.mirrors,
    super.random,
  }) : super(exchange: _IoExchange(limit).call);
}

/// A route that drops the connection costs this much, not the whole wait an
/// answer may need.
const Duration _connectLimit = Duration(seconds: 8);

final class _IoExchange {
  const _IoExchange(this.limit);

  final Duration limit;

  Future<GatewayResponse> call(
    Uri url,
    GatewaySeal seal,
    String requestId,
    Duration within,
  ) async {
    final wait = within < limit ? within : limit;
    final client = HttpClient()
      ..connectionTimeout = wait < _connectLimit ? wait : _connectLimit
      ..findProxy = (_) => 'DIRECT';
    final path = url.path;
    var sent = false;
    final watch = Stopwatch()..start();
    try {
      final response = await () async {
        final outgoing = await client.postUrl(url);
        outgoing
          ..followRedirects = false
          ..headers.contentType = ContentType.json
          ..headers.set('X-Client-Request-ID', requestId)
          ..add(seal.body);
        sent = true;
        final response = await outgoing.close();
        final bytes = <int>[];
        await for (final chunk in response) {
          bytes.addAll(chunk);
          if (bytes.length > _maxBytes) {
            return const GatewayUnreached(sent: true);
          }
        }
        final opened = seal.open(bytes);
        final body = switch (opened ?? _plain(bytes)) {
          final Map<String, Object?> json => json,
          _ => const <String, Object?>{},
        };
        return GatewayAnswered(
          status: switch (body['http_status']) {
            final int status => status,
            _ => response.statusCode,
          },
          body: body,
          sealed: opened != null,
        );
      }().timeout(wait);
      _logger.info(switch (response) {
        GatewayAnswered(:final status, :final sealed) =>
          '$path answered $status${sealed ? '' : ' unsealed'} '
              'in ${watch.elapsedMilliseconds} ms',
        GatewayUnreached() => '$path answer too large',
      });
      return response;
    } on SocketException catch (error) {
      return _unreached(path, watch, error, sent: sent);
    } on HttpException catch (error) {
      return _unreached(path, watch, error, sent: sent);
    } on TlsException catch (error) {
      return _unreached(path, watch, error, sent: sent);
    } on TimeoutException catch (error) {
      return _unreached(path, watch, error, sent: sent);
    } finally {
      client.close(force: true);
    }
  }
}

GatewayUnreached _unreached(
  String path,
  Stopwatch watch,
  Exception error, {
  required bool sent,
}) {
  _logger.info(
    '$path unreached after ${watch.elapsedMilliseconds} ms, '
    '${sent ? 'sent' : 'not sent'}: ${error.runtimeType}',
  );
  return GatewayUnreached(sent: sent);
}

/// An error the gateway sends unsealed, as for a request it could not open.
Object? _plain(List<int> bytes) {
  try {
    return jsonDecode(utf8.decode(bytes));
  } on FormatException {
    return null;
  }
}
