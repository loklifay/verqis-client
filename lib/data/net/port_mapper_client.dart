import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/logging/app_logger.dart';
import '../../domain/server/port_forwarding.dart';
import '../../domain/server/port_lease.dart';
import '../config/json_read.dart';

const AppLogger _logger = AppLogger('ports');

/// `8454` on the Go side, NAT-PMP keeps its own `5351`.
const int _portMapperApiPort = 8454;

const Duration _patience = Duration(seconds: 8);

/// Far more than a device may hold.
const int _largestAnswer = 256 * 1024;

/// The port mapper inside the container, asked across the tunnel by its
/// address there. The caller is who the source address says it is.
abstract interface class PortMapper {
  Future<PortMapperAnswer<PortMapperStatus>> status();

  /// [port] null takes any free port of the pool, [lifetime] null holds it
  /// until it is taken away. Asking again for a port already held renews it.
  Future<PortMapperAnswer<List<PortLease>>> open({
    required ForwardedProtocol protocol,
    int? port,
    String name = '',
    Duration? lifetime,
  });

  Future<PortMapperAnswer<void>> close(ForwardedProtocol protocol, int port);
}

final class HttpPortMapper implements PortMapper {
  HttpPortMapper(String address, {int port = _portMapperApiPort})
    : _base = Uri(scheme: 'http', host: address, port: port);

  final Uri _base;

  Uri get _ports => _base.replace(path: '/v1/ports');

  @override
  Future<PortMapperAnswer<PortMapperStatus>> status() async {
    final answer = await _ask('GET', _ports);
    return switch (answer) {
      (200, final Map<String, Object?> body) => PortMapperGranted(
        _decodePortMapperStatus(body),
      ),
      (final int code, final body) => PortMapperRefused(_refusalOf(code, body)),
    };
  }

  @override
  Future<PortMapperAnswer<List<PortLease>>> open({
    required ForwardedProtocol protocol,
    int? port,
    String name = '',
    Duration? lifetime,
  }) async {
    final answer = await _ask(
      'POST',
      _ports,
      body: {
        'protocol': protocol.wireName,
        'port': port ?? 0,
        'name': name,
        'lifetime': lifetime?.inSeconds ?? 0,
      },
    );
    return switch (answer) {
      (200 || 201, final Map<String, Object?> body) => PortMapperGranted([
        for (final json in readObjectList(body, 'leases'))
          if (decodePortLease(json) case final PortLease lease) lease,
      ]),
      (final int code, final body) => PortMapperRefused(_refusalOf(code, body)),
    };
  }

  @override
  Future<PortMapperAnswer<void>> close(
    ForwardedProtocol protocol,
    int port,
  ) async {
    final answer = await _ask(
      'DELETE',
      _ports.replace(
        queryParameters: {'protocol': protocol.wireName, 'port': '$port'},
      ),
    );
    return switch (answer) {
      (204 || 200, _) => const PortMapperGranted(null),
      (final int code, final body) => PortMapperRefused(_refusalOf(code, body)),
    };
  }

  /// Status zero is no answer, the body is null where it was not an object.
  Future<(int, Map<String, Object?>?)> _ask(
    String method,
    Uri uri, {
    Map<String, Object?>? body,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = _patience
      // The address lives inside the tunnel, a system proxy cannot reach it.
      ..findProxy = (_) => 'DIRECT';
    try {
      final request = await client.openUrl(method, uri).timeout(_patience);
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(_patience);
      final bytes = <int>[];
      await for (final chunk in response.timeout(_patience)) {
        bytes.addAll(chunk);
        if (bytes.length > _largestAnswer) return (0, null);
      }
      return (response.statusCode, _objectOf(bytes));
    } on Object catch (error, stackTrace) {
      _logger.warning('The port mapper was not asked', error, stackTrace);
      return (0, null);
    } finally {
      client.close(force: true);
    }
  }

  static Map<String, Object?>? _objectOf(List<int> bytes) {
    if (bytes.isEmpty) return null;
    try {
      return switch (jsonDecode(utf8.decode(bytes))) {
        final Map<String, Object?> object => object,
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  static PortMapperRefusal _refusalOf(int code, Map<String, Object?>? body) =>
      switch (body == null ? null : readString(body, 'error')) {
        'forbidden' => PortMapperRefusal.forbidden,
        'limit' => PortMapperRefusal.limit,
        'outside-pool' => PortMapperRefusal.outsidePool,
        'taken' => PortMapperRefusal.taken,
        'exhausted' => PortMapperRefusal.exhausted,
        'not-found' => PortMapperRefusal.notFound,
        'bad-request' => PortMapperRefusal.badRequest,
        _ when code == HttpStatus.forbidden => PortMapperRefusal.forbidden,
        _ => PortMapperRefusal.silent,
      };
}

PortMapperStatus _decodePortMapperStatus(Map<String, Object?> json) =>
    PortMapperStatus(
      allowed: readBool(json, 'allowed') ?? false,
      limit: readInt(json, 'limit') ?? unlimitedPorts,
      publicAddress: readString(json, 'public') ?? '',
      pool: [
        for (final range in readObjectList(json, 'pool'))
          if ((readInt(range, 'from'), readInt(range, 'to'))
              case (final int from, final int to)
              when from >= minimumPort && to <= maximumPort && from <= to)
            PortRange(from, to),
      ],
      leases: [
        for (final lease in readObjectList(json, 'leases'))
          if (decodePortLease(lease) case final PortLease decoded) decoded,
      ],
    );

PortLease? decodePortLease(Map<String, Object?> json) {
  final protocol = switch (readString(json, 'protocol')) {
    'tcp' => ForwardedProtocol.tcp,
    'udp' => ForwardedProtocol.udp,
    _ => null,
  };
  final external = readInt(json, 'external');
  if (protocol == null || external == null) return null;
  return PortLease(
    protocol: protocol,
    external: external,
    internal: readInt(json, 'internal') ?? external,
    origin: readString(json, 'origin') == 'natpmp'
        ? PortLeaseOrigin.natPmp
        : PortLeaseOrigin.app,
    address: readString(json, 'address') ?? '',
    name: readString(json, 'name') ?? '',
    created: DateTime.tryParse(readString(json, 'created') ?? ''),
    expires: DateTime.tryParse(readString(json, 'expires') ?? ''),
  );
}
