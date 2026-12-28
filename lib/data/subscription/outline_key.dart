import 'dart:convert';

import 'package:meta/meta.dart';
import 'package:yaml/yaml.dart';

import '../../core/ip/host_literal.dart';
import '../../core/errors.dart';
import '../config/json_read.dart';

/// What an Outline access key turned out to be, after
/// developer.getoutline.org/vpn/reference/access-key-config.
sealed class OutlineKey {
  const OutlineKey();
}

/// One Shadowsocks server, as the `ss://` link that names it.
@immutable
final class OutlineServer extends OutlineKey {
  const OutlineServer(this.link);

  final String link;
}

/// The provider's word in place of a server: a key expired, a quota spent.
@immutable
final class OutlineRefusal extends OutlineKey {
  const OutlineRefusal({required this.message, this.details});

  final String message;
  final String? details;
}

/// A key this client cannot carry, as the import of a link would refuse it.
@immutable
final class OutlineUnsupported extends OutlineKey {
  const OutlineUnsupported(this.failure);

  final ConfigFailure failure;
}

const OutlineUnsupported _malformed = OutlineUnsupported(
  ConfigFailure(ConfigFailureReason.malformed),
);

/// A `$type` (or key) XRay has nothing for. No type at all is a broken key.
OutlineUnsupported _uncarried(Object? type) => type is String
    ? OutlineUnsupported(
        ConfigFailure(ConfigFailureReason.unsupportedXrayFeature, detail: type),
      )
    : _malformed;

/// Null when [document] is no Outline key: neither a tunnel, an error nor
/// the legacy `server`/`server_port` object.
OutlineKey? readOutlineKey(Map<String, Object?> document) {
  if (document['error'] case final Map<String, Object?> error) {
    return OutlineRefusal(
      message: readString(error, 'message') ?? '',
      details: readString(error, 'details'),
    );
  }
  if (document['transport'] case final Map<String, Object?> transport) {
    return _transport(transport);
  }
  if (!document.containsKey('server_port')) return null;
  return _shadowsocks(
    host: readString(document, 'server'),
    port: readInt(document, 'server_port'),
    method: readString(document, 'method'),
    password: readString(document, 'password'),
    prefix: readString(document, 'prefix'),
  );
}

/// The YAML form with its `<<` merge keys resolved, null for text that is not
/// one YAML mapping.
Map<String, Object?>? readYamlDocument(String text) {
  final Object? loaded;
  try {
    loaded = loadYaml(text);
  } on YamlException {
    return null;
  }
  return switch (_plain(loaded)) {
    final Map<String, Object?> document => document,
    _ => null,
  };
}

/// The SIP002 link of one server, with brackets around an IPv6 host.
String shadowsocksLink({
  required String host,
  required int port,
  required String method,
  required String password,
}) {
  final credentials = base64Url
      .encode(utf8.encode('$method:$password'))
      .replaceAll('=', '');
  return 'ss://$credentials@${bracketedHost(host)}:$port';
}

/// XRay sends TCP and UDP to one Shadowsocks server, so a UDP side that goes
/// elsewhere cannot be honoured.
OutlineKey _transport(Map<String, Object?> transport) {
  if (transport[r'$type'] case final type when type != 'tcpudp') {
    return _uncarried(type);
  }
  final tcp = _dialer(transport['tcp']);
  if (tcp is! OutlineServer) return tcp;
  final udpConfig = transport['udp'];
  if (udpConfig == null) return tcp;
  final udp = _dialer(udpConfig);
  if (udp is! OutlineServer) return udp;
  return udp.link == tcp.link ? tcp : _uncarried('transport.udp');
}

OutlineKey _dialer(Object? config) {
  if (config is! Map<String, Object?>) {
    return _malformed;
  }
  return switch (config[r'$type']) {
    'shadowsocks' => _shadowsocksDialer(config),
    'first-supported' => _firstSupported(
      config,
      _dialer,
      readable: (key) => key is! OutlineUnsupported,
      none: _malformed,
    ),
    final type => _uncarried(type),
  };
}

OutlineKey _shadowsocksDialer(Map<String, Object?> config) =>
    switch (_endpoint(config['endpoint'])) {
      _NoEndpoint(:final key) => key,
      _Endpoint(:final host, :final port) => _shadowsocks(
        host: host,
        port: port,
        method: readString(config, 'cipher'),
        password: readString(config, 'secret'),
        prefix: readString(config, 'prefix'),
      ),
    };

/// A plain `host:port`. `dial` and `websocket` have no XRay counterpart.
_EndpointRead _endpoint(Object? config) {
  if (config is String) {
    final colon = config.lastIndexOf(':');
    final port = int.tryParse(config.substring(colon + 1));
    if (colon <= 0 || port == null) return const _NoEndpoint(_malformed);
    final host = config.substring(0, colon);
    return _Endpoint(
      host.startsWith('[') && host.endsWith(']')
          ? host.substring(1, host.length - 1)
          : host,
      port,
    );
  }
  if (config is! Map<String, Object?>) return const _NoEndpoint(_malformed);
  return switch (config[r'$type']) {
    'first-supported' => _firstSupported(
      config,
      _endpoint,
      readable: (read) => read is _Endpoint,
      none: const _NoEndpoint(_malformed),
    ),
    final type => _NoEndpoint(_uncarried(type)),
  };
}

/// The first option this client reads, or when none, why the first one failed.
T _firstSupported<T>(
  Map<String, Object?> config,
  T Function(Object?) read, {
  required bool Function(T) readable,
  required T none,
}) {
  final options = config['options'];
  if (options is! List<Object?>) return none;
  T? first;
  for (final option in options) {
    final found = read(option);
    if (readable(found)) return found;
    first ??= found;
  }
  return first ?? none;
}

/// A salt prefix has no place in an XRay outbound.
OutlineKey _shadowsocks({
  required String? host,
  required int? port,
  required String? method,
  required String? password,
  required String? prefix,
}) {
  if (prefix != null) return _uncarried('prefix');
  if (host == null || port == null || method == null || password == null) {
    return _malformed;
  }
  return OutlineServer(
    shadowsocksLink(host: host, port: port, method: method, password: password),
  );
}

sealed class _EndpointRead {
  const _EndpointRead();
}

@immutable
final class _Endpoint extends _EndpointRead {
  const _Endpoint(this.host, this.port);

  final String host;
  final int port;
}

@immutable
final class _NoEndpoint extends _EndpointRead {
  const _NoEndpoint(this.key);

  final OutlineUnsupported key;
}

/// Maps with string keys and lists, merge keys folded in under the keys the
/// mapping names itself.
Object? _plain(Object? node) => switch (node) {
  final YamlMap map => _merged(map),
  final YamlList list => [for (final item in list) _plain(item)],
  _ => node,
};

Map<String, Object?> _merged(YamlMap map) {
  final merged = <String, Object?>{};
  final bases = switch (map['<<']) {
    final YamlMap one => [one],
    final YamlList many => [
      for (final item in many)
        if (item is YamlMap) item,
    ],
    _ => const <YamlMap>[],
  };
  for (final base in bases) {
    merged.addAll(_merged(base));
  }
  for (final MapEntry(:key, :value) in map.entries) {
    if (key != '<<') merged['$key'] = _plain(value);
  }
  return merged;
}
