import 'dart:convert';

import 'package:meta/meta.dart';

import '../../core/text/base64_text.dart';

import 'config_keys.dart';
import 'json_read.dart';
import 'xray_outbound_migration.dart';
import 'xray_udp_masks.dart';

/// A port of the original's Qv2ray deserializers. Every link becomes one
/// outbound plus the loopback SOCKS inbound the tunnel talks to.
@immutable
final class XrayLink {
  const XrayLink({
    required this.document,
    required this.hostName,
    required this.isShadowSocks,
    this.name,
    this.wantsNoVerification = false,
  });

  final Map<String, Object?> document;

  /// The address the tunnel keeps off its own routes.
  final String hostName;

  /// ShadowSocks over an XRay outbound, not the retired `amnezia-shadowsocks`.
  final bool isShadowSocks;

  final String? name;

  /// The link asks for an unchecked certificate and pins none. The core has no
  /// such switch, so a self-signed server refuses at the handshake.
  final bool wantsNoVerification;
}

bool isXrayLink(String text) => _schemeOf(text) != null;

/// Null when malformed, a broken `%` escape included. Never throws.
XrayLink? parseXrayLink(String text) {
  final trimmed = text.trim();
  try {
    return switch (_schemeOf(trimmed)) {
      _Scheme.vless => _parseVless(trimmed),
      _Scheme.vmess => _parseVmess(trimmed),
      _Scheme.trojan => _parseTrojan(trimmed),
      _Scheme.shadowSocks => _parseShadowSocks(trimmed),
      _Scheme.hysteria => _parseHysteria(trimmed),
      null => null,
    };
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

enum _Scheme { vless, vmess, trojan, shadowSocks, hysteria }

_Scheme? _schemeOf(String text) {
  final lower = text.trimLeft().toLowerCase();
  if (lower.startsWith('vless://')) return _Scheme.vless;
  if (lower.startsWith('vmess://')) return _Scheme.vmess;
  if (lower.startsWith('trojan://')) return _Scheme.trojan;
  if (lower.startsWith('hysteria2://') || lower.startsWith('hy2://')) {
    return _Scheme.hysteria;
  }
  // An XRay outbound carries neither a plugin nor Outline's salt prefix. The original skips the plugin.
  if (lower.startsWith('ss://') &&
      !lower.contains('plugin=') &&
      !lower.contains('prefix=')) {
    return _Scheme.shadowSocks;
  }
  return null;
}

XrayLink? _parseVless(String text) {
  final uri = _uriOf(text);
  if (uri == null) return null;

  final id = Uri.decodeComponent(uri.userInfo);
  if (id.isEmpty) return null;

  final query = uri.queryParameters;
  final settings = <String, Object?>{
    'address': uri.host,
    'port': uri.port,
    'id': id,
    'encryption': _text(query['encryption']) ?? 'none',
  };

  final transport = _transportOf(query);
  final security = _securityOf(query, transport.stream);
  if (security != 'none' || settings['encryption'] != 'none') {
    _put(settings, 'flow', query['flow']);
  }

  return _link(
    uri: uri,
    query: query,
    outbound: <String, Object?>{
      'protocol': 'vless',
      'settings': settings,
      'streamSettings': transport.stream,
    },
  );
}

XrayLink? _parseTrojan(String text) {
  final uri = _uriOf(text);
  if (uri == null) return null;

  final password = Uri.decodeComponent(uri.userInfo);
  if (password.isEmpty) return null;

  // The scheme implies TLS, and older links name the server `peer`.
  final written = uri.queryParameters;
  final query = <String, String>{
    'sni': ?written['peer'],
    ...written,
    if (_text(written['security']) == null) 'security': 'tls',
  };
  final transport = _transportOf(query);
  _securityOf(query, transport.stream);

  return _link(
    uri: uri,
    query: query,
    outbound: <String, Object?>{
      'protocol': 'trojan',
      'settings': <String, Object?>{
        'address': uri.host,
        'port': uri.port,
        'password': password,
      },
      'streamSettings': transport.stream,
    },
  );
}

/// A base64 JSON blob or a URL, told apart by `@` as the original does.
XrayLink? _parseVmess(String text) =>
    text.contains('@') ? _parseVmessUrl(text) : _parseVmessBase64(text);

XrayLink? _parseVmessUrl(String text) {
  final uri = _uriOf(text);
  if (uri == null) return null;

  // `<network>[+tls]:<uuid>-<alterId>`.
  final network = <String>[];
  var tls = false;
  for (final part in Uri.decodeComponent(
    uri.userInfo.split(':').first,
  ).split('+')) {
    if (part == 'tls') {
      tls = true;
    } else if (part.isNotEmpty) {
      network.add(part);
    }
  }
  if (network.length != 1 || !_networks.contains(network.single)) return null;

  final credentials = uri.userInfo.contains(':')
      ? Uri.decodeComponent(uri.userInfo.split(':').sublist(1).join(':'))
      : '';
  final separator = credentials.lastIndexOf('-');
  if (separator <= 0) return null;
  final id = credentials.substring(0, separator);
  final alterId = int.tryParse(credentials.substring(separator + 1)) ?? 0;

  final query = uri.queryParameters;
  final stream = <String, Object?>{};
  _applyTransport(stream, _networkOf(network.single), query);
  if (tls) {
    stream['security'] = 'tls';
    final serverName = query['tlsServerName'];
    if (serverName != null && serverName.isNotEmpty) {
      stream['tlsSettings'] = <String, Object?>{'serverName': serverName};
    }
  }

  return _link(
    uri: uri,
    query: query,
    outbound: _vmessOutbound(
      address: uri.host,
      port: uri.port,
      id: id,
      alterId: alterId,
      security: 'auto',
      stream: stream,
    ),
  );
}

XrayLink? _parseVmessBase64(String text) {
  final payload = base64Text(text.substring('vmess://'.length));
  if (payload == null) return null;

  final decoded = decodeJsonObject(payload);
  if (decoded == null) return null;

  final address = _text(decoded['add']);
  final id = _text(decoded['id']);
  final port = _number(decoded['port']);
  if (address == null || id == null || port == null) return null;

  var network = _text(decoded['net']) ?? 'tcp';
  final headerType = _text(decoded['type']) ?? 'none';
  final host = _text(decoded['host']) ?? '';
  final path = _text(decoded['path']) ?? (network == 'quic' ? '' : '/');

  // vmess writes h2 where xray writes http.
  if (network == 'h2') network = 'http';
  if (!_networks.contains(network)) return null;
  network = _networkOf(network);

  final query = <String, String>{
    'headerType': headerType,
    'host': host,
    'path': path,
    'seed': ?_text(decoded['path']),
    'quicSecurity': host,
    'key': path,
    'serviceName': path,
    'authority': host,
    // The transport's mode is the blob's `type`, and some panels write `mode`.
    'mode':
        ?_text(decoded['mode']) ?? (headerType == 'none' ? null : headerType),
    'extra': ?switch (decoded['extra']) {
      final Map<String, Object?> extra => jsonEncode(extra),
      final Object? extra => _text(extra),
    },
    'security': _text(decoded['tls']) ?? 'none',
    'sni': _text(decoded['sni']) ?? host,
    for (final key in _blobSecurityKeys) key: ?_text(decoded[key]),
  };
  final stream = <String, Object?>{};
  _applyTransport(stream, network, query);
  _securityOf(query, stream);

  final alterId = _number(decoded['aid']) ?? _number(decoded['alterId']) ?? 0;
  return XrayLink(
    document: _document(
      _vmessOutbound(
        address: address,
        port: port,
        id: id,
        alterId: alterId,
        security: _text(decoded['scy']) ?? 'auto',
        stream: stream,
      ),
    ),
    hostName: address,
    isShadowSocks: false,
    name: _text(decoded['ps']),
    wantsNoVerification: _wantsNoVerification(query),
  );
}

/// What v2rayN and Marzban add to the blob under the names a link has.
const List<String> _blobSecurityKeys = <String>[
  'alpn',
  'fp',
  'pbk',
  'sid',
  'spx',
  'pqv',
  'pcs',
  'vcn',
  'ech',
  ..._insecureKeys,
];

Map<String, Object?> _vmessOutbound({
  required String address,
  required int port,
  required String id,
  required int alterId,
  required String security,
  required Map<String, Object?> stream,
}) => <String, Object?>{
  'protocol': 'vmess',
  'settings': <String, Object?>{
    'address': address,
    'port': port,
    'id': id,
    'alterId': alterId,
    'security': security,
  },
  'streamSettings': stream,
};

/// SIP002 puts the credentials in the userinfo, the older form base64-encodes
/// the whole `method:password@host:port`.
XrayLink? _parseShadowSocks(String text) {
  var body = text.substring('ss://'.length);
  String? name;

  final hash = body.lastIndexOf('#');
  if (hash >= 0) {
    name = Uri.decodeComponent(_withoutDescription(body.substring(hash + 1)));
    body = body.substring(0, hash);
  }

  final String method;
  final String password;
  final String address;
  final int port;

  if (!body.contains('@')) {
    final decoded = base64Text(body);
    if (decoded == null) return null;
    final colon = decoded.indexOf(':');
    final at = decoded.lastIndexOf('@');
    if (colon < 0 || at < colon) return null;
    final lastColon = decoded.lastIndexOf(':');
    if (lastColon < at) return null;

    method = decoded.substring(0, colon);
    password = decoded.substring(colon + 1, at);
    address = decoded.substring(at + 1, lastColon);
    final parsed = int.tryParse(decoded.substring(lastColon + 1));
    if (parsed == null) return null;
    port = parsed;
  } else {
    final uri = _uriOf('ss://$body');
    if (uri == null) return null;
    // Base64 has no colon, SIP022 and Outline keys leave the pair in clear.
    final clear = uri.userInfo.contains(':');
    final credentials = clear ? uri.userInfo : base64Text(uri.userInfo);
    if (credentials == null) return null;
    final colon = credentials.indexOf(':');
    if (colon < 0) return null;

    String clearOf(String part) => clear ? Uri.decodeComponent(part) : part;
    method = clearOf(credentials.substring(0, colon));
    password = clearOf(credentials.substring(colon + 1));
    address = uri.host;
    port = uri.port;
  }

  if (method.isEmpty || address.isEmpty || port == 0) return null;

  return XrayLink(
    document: _document(<String, Object?>{
      'protocol': 'shadowsocks',
      'settings': <String, Object?>{
        'address': address,
        'port': port,
        'method': method,
        'password': password,
      },
    }),
    hostName: address,
    isShadowSocks: true,
    name: name != null && name.isNotEmpty ? name : null,
  );
}

/// Hysteria 2's own scheme. The port may be a hopping list such as
/// `443,5000-6000`, which `Uri` refuses, so the authority is split by hand.
XrayLink? _parseHysteria(String text) {
  var body = text.substring(text.indexOf('://') + 3);
  var name = '';
  final hash = body.indexOf('#');
  if (hash >= 0) {
    name = _decodeFragment(body.substring(hash + 1));
    body = body.substring(0, hash);
  }
  var query = const <String, String>{};
  final question = body.indexOf('?');
  if (question >= 0) {
    query = Uri.splitQueryString(body.substring(question + 1));
    body = body.substring(0, question);
  }
  if (body.endsWith('/')) body = body.substring(0, body.length - 1);

  final at = body.lastIndexOf('@');
  final auth = at < 0 ? '' : Uri.decodeComponent(body.substring(0, at));
  if (auth.isEmpty) return null;
  final endpoint = _hostAndPorts(body.substring(at + 1));
  if (endpoint == null) return null;
  final (:host, :ports, :port) = endpoint;

  final tls = <String, Object?>{
    'alpn': <String>['h3'],
  };
  _put(tls, 'serverName', query['sni']);
  _put(tls, 'echConfigList', _echOf(query));
  final pin = query['pinSHA256'];
  if (pin != null && pin.isNotEmpty) {
    tls['pinnedPeerCertSha256'] = pin;
  } else if (_wantsNoVerification(query)) {
    // Written so the import refuses it by name: this core dropped the switch.
    tls['allowInsecure'] = true;
  }

  final mask = _jsonObject(query['fm']) ?? const <String, Object?>{};
  final masks = readObjectList(mask, 'udp');
  bool has(String type) =>
      masks.any((mask) => readString(mask, 'type') == type);
  final hops = switch (query['mport']) {
    final written? when _firstPort(written) != null => written,
    _ => ports,
  };
  // The core reverses the list, so the hop that owns the socket comes last.
  final udpMasks = <Object?>[
    ...masks,
    if (!has('salamander')) ?_obfsMask(query),
    if (!has('udphop') && (hops.contains(',') || hops.contains('-')))
      udpHopMask(hops, interval: query['mportHopInt']),
  ];

  return XrayLink(
    document: _document(<String, Object?>{
      'protocol': 'hysteria',
      'settings': <String, Object?>{
        'version': 2,
        'address': host,
        'port': port,
      },
      'streamSettings': <String, Object?>{
        'network': 'hysteria',
        'hysteriaSettings': <String, Object?>{'version': 2, 'auth': auth},
        'security': 'tls',
        'tlsSettings': tls,
        if (mask.isNotEmpty || udpMasks.isNotEmpty)
          'finalmask': <String, Object?>{
            ...mask,
            if (udpMasks.isNotEmpty) 'udp': udpMasks,
          },
      },
    }),
    hostName: host,
    isShadowSocks: false,
    name: name.isEmpty ? null : name,
  );
}

/// Gecko is Salamander that also cuts packets to a size, which v2rayN names
/// outside the official scheme and defaults to 512-1200.
Map<String, Object?>? _obfsMask(Map<String, String> query) {
  final obfs = query['obfs'];
  if (obfs == null || obfs.isEmpty || obfs == 'none') return null;
  final gecko = obfs == 'gecko';
  final smallest =
      query['minPacketSize'] ?? query['obfs-min-packet-size'] ?? '512';
  final largest =
      query['maxPacketSize'] ?? query['obfs-max-packet-size'] ?? '1200';
  return <String, Object?>{
    'type': gecko ? 'salamander' : obfs,
    'settings': <String, Object?>{
      'password': query['obfs-password'] ?? '',
      if (gecko) 'packetSize': '$smallest-$largest',
    },
  };
}

/// The port list is checked here, since the core would take a malformed one
/// for a single port and say nothing. The first port is the one dialled.
({String host, String ports, int port})? _hostAndPorts(String authority) {
  final String host;
  final String rest;
  if (authority.startsWith('[')) {
    final close = authority.indexOf(']');
    if (close < 0) return null;
    host = authority.substring(1, close);
    rest = authority.substring(close + 1);
  } else {
    final colon = authority.indexOf(':');
    host = colon < 0 ? authority : authority.substring(0, colon);
    rest = colon < 0 ? '' : authority.substring(colon);
  }
  if (host.isEmpty) return null;
  if (rest.isEmpty) return (host: host, ports: '443', port: 443);
  if (!rest.startsWith(':')) return null;

  final ports = rest.substring(1);
  final first = _firstPort(ports);
  return first == null ? null : (host: host, ports: ports, port: first);
}

/// Null where any part of the list is not a port or a range.
int? _firstPort(String ports) {
  int? first;
  for (final part in ports.split(',')) {
    final bounds = part.split('-');
    if (bounds.length > 2) return null;
    final from = int.tryParse(bounds.first);
    final to = int.tryParse(bounds.last);
    if (from == null || to == null || from < 1 || to > 65535 || from > to) {
      return null;
    }
    first ??= from;
  }
  return first;
}

const Set<String> _networks = <String>{
  'tcp',
  'http',
  'h2',
  'ws',
  'kcp',
  'quic',
  'grpc',
  'httpupgrade',
  'xhttp',
  'splithttp',
};

typedef _Transport = ({Map<String, Object?> stream});

/// `type` names the network here, never the header it names in a vmess blob.
_Transport _transportOf(Map<String, String> query) {
  final stream = <String, Object?>{};
  _applyTransport(
    stream,
    _networkOf(query['type']),
    {...query}..remove('type'),
  );
  if (_jsonObject(query['fm']) case final mask?) stream['finalmask'] = mask;
  return (stream: stream);
}

/// The core's own name: `splithttp` is the old one of `xhttp`, `raw` the new
/// one of `tcp`.
String _networkOf(String? type) => switch (type) {
  null || '' || 'raw' => 'tcp',
  'splithttp' => 'xhttp',
  final String other => other,
};

/// `tcp` is the default and stays unwritten, as in the original.
void _applyTransport(
  Map<String, Object?> stream,
  String network,
  Map<String, String> query,
) {
  if (network != 'tcp') stream['network'] = network;

  switch (network) {
    case 'kcp':
      final settings = <String, Object?>{};
      _putInt(settings, 'mtu', query['mtu']);
      _putInt(settings, 'tti', query['tti']);
      if (settings.isNotEmpty) stream['kcpSettings'] = settings;
      final masks = _legacyKcpMasks(
        query['headerType'] ?? query['type'],
        query['seed'],
        domain: query['host'],
      );
      if (masks.isNotEmpty) stream['finalmask'] = {'udp': masks};
    case 'http' || 'h2':
      final settings = <String, Object?>{};
      final path = query['path'];
      if (path != null && path.isNotEmpty && path != '/') {
        settings['path'] = path;
      }
      final hosts = _split(query['host']);
      if (hosts.isNotEmpty) settings['host'] = hosts;
      if (settings.isNotEmpty) stream['httpSettings'] = settings;
    case 'ws':
      final settings = <String, Object?>{};
      final path = query['path'];
      if (path != null && path.isNotEmpty && path != '/') {
        settings['path'] = path;
      }
      final host = query['host'];
      if (host != null && host.isNotEmpty) {
        settings['headers'] = <String, Object?>{'Host': host};
      }
      _putInt(settings, 'heartbeatPeriod', query['heartbeatPeriod']);
      if (settings.isNotEmpty) stream['wsSettings'] = settings;
    case 'quic':
      final settings = <String, Object?>{};
      final security = query['quicSecurity'] ?? query['security'];
      if (security != null && security.isNotEmpty && security != 'none') {
        settings['security'] = security;
        _put(settings, 'key', query['key']);
      }
      _putHeader(settings, query['headerType'] ?? query['type']);
      if (settings.isNotEmpty) stream['quicSettings'] = settings;
    case 'httpupgrade':
      final settings = <String, Object?>{};
      _put(settings, 'path', query['path']);
      _put(settings, 'host', query['host']);
      if (settings.isNotEmpty) stream['httpupgradeSettings'] = settings;
    case 'xhttp':
      final settings = <String, Object?>{};
      _put(settings, 'path', query['path']);
      _put(settings, 'host', query['host']);
      _put(settings, 'mode', query['mode']);
      if (_jsonObject(query['extra']) case final extra?) {
        settings['extra'] = extra;
      }
      if (settings.isNotEmpty) stream['xhttpSettings'] = settings;
    case 'grpc':
      final settings = <String, Object?>{};
      _put(settings, 'serviceName', query['serviceName']);
      _put(settings, 'authority', query['authority']);
      if (query['mode'] != null) {
        settings['multiMode'] = query['mode'] == 'multi';
      }
      if (settings.isNotEmpty) stream['grpcSettings'] = settings;
    case 'tcp':
      final type = query['headerType'];
      if (type != null && type.isNotEmpty && type != 'none') {
        final paths = _split(query['path']);
        final hosts = _split(query['host']);
        final request = <String, Object?>{
          if (paths.isNotEmpty) 'path': paths,
          if (hosts.isNotEmpty) 'headers': <String, Object?>{'Host': hosts},
        };
        stream['tcpSettings'] = <String, Object?>{
          'header': <String, Object?>{
            'type': type,
            if (type == 'http' && request.isNotEmpty) 'request': request,
          },
        };
      }
  }
}

/// mKCP's header and seed, which the core refuses since v26, as the masks that
/// took them over. The header wraps what the seed sealed, so it is written
/// last, as the core reverses the list. A `dns` header names [domain].
List<Object?> _legacyKcpMasks(String? header, String? seed, {String? domain}) {
  final type = switch (header) {
    null || '' || 'none' => null,
    'wechat-video' => 'wechat',
    final String other => other,
  };
  final sealed = seed != null && seed.isNotEmpty;
  if (type == null && !sealed) return const [];
  if (type != null && !_kcpHeaders.contains(type)) {
    throw FormatException('no mKCP header is called $type');
  }
  return [
    <String, Object?>{
      'type': 'mkcp-legacy',
      'settings': <String, Object?>{if (sealed) 'value': seed},
    },
    if (type != null)
      <String, Object?>{
        'type': 'mkcp-legacy',
        'settings': <String, Object?>{
          'header': type,
          if (type == 'dns' && domain != null && domain.isNotEmpty)
            'value': domain,
        },
      },
  ];
}

const Set<String> _kcpHeaders = {
  'dns',
  'dtls',
  'srtp',
  'utp',
  'wechat',
  'wireguard',
};

/// Returns the flavour, which decides whether the user gets a flow.
String _securityOf(Map<String, String> query, Map<String, Object?> stream) {
  final security = _text(query['security']) ?? 'none';
  if (security == 'none') return security;
  stream['security'] = security;

  final key = switch (security) {
    'xtls' => 'xtlsSettings',
    'tls' => 'tlsSettings',
    _ => 'realitySettings',
  };
  final settings = <String, Object?>{};

  final serverName = query['sni'] ?? '';
  _put(
    settings,
    'serverName',
    serverName.isEmpty && security == 'tls'
        ? _split(query['host']).firstOrNull
        : serverName,
  );

  // A websocket and an HTTP upgrade need HTTP/1.1 and the original drops h2 for them, gRPC and XHTTP need h2.
  final upgrades = switch (stream['network']) {
    'ws' || 'httpupgrade' => true,
    _ => false,
  };
  final alpn = _split(query['alpn'])
      .where((name) => !upgrades || name != 'h2')
      .toList();
  if (alpn.isNotEmpty) settings['alpn'] = alpn;

  if (security == 'tls') {
    final fingerprint = query['fp'];
    if (fingerprint != null && fingerprint != 'none') {
      _put(settings, 'fingerprint', fingerprint);
    }
    _put(settings, 'pinnedPeerCertSha256', query['pcs']);
    _put(settings, 'verifyPeerCertByName', query['vcn']);
    _put(settings, 'echConfigList', _echOf(query));
    _put(settings, 'cipherSuites', query['cs']);
  }

  if (security == 'reality') {
    _put(settings, 'fingerprint', query['fp']);
    _put(settings, 'publicKey', query['pbk']);
    _put(settings, 'shortId', query['sid']);
    _put(settings, 'spiderX', query['spiderX'] ?? query['spx']);
    _put(settings, 'mldsa65Verify', query['pqv']);
  }

  if (settings.isNotEmpty) stream[key] = settings;
  return security;
}

/// Spelled three ways among the clients that write it.
const List<String> _insecureKeys = <String>[
  'insecure',
  'allowInsecure',
  'allow_insecure',
];

bool _wantsNoVerification(Map<String, String> query) =>
    (query['pcs'] ?? '').isEmpty &&
    _insecureKeys.any((key) => query[key] == '1' || query[key] == 'true');

/// Base64 or `name+resolver`: neither holds a space, which is a bare `+` that
/// the query decoding turned.
String? _echOf(Map<String, String> query) => query['ech']?.replaceAll(' ', '+');

XrayLink _link({
  required Uri uri,
  required Map<String, String> query,
  required Map<String, Object?> outbound,
}) {
  // `Uri` leaves the fragment percent-encoded.
  final name = _decodeFragment(uri.fragment);
  return XrayLink(
    document: _document(outbound),
    hostName: uri.host,
    isShadowSocks: false,
    name: name.isEmpty ? null : name,
    wantsNoVerification: _wantsNoVerification(query),
  );
}

/// One server out of a document that holds several, as a link to it would
/// give it. The outbound's own tag and routing are left behind.
XrayLink xrayLinkOfOutbound(Map<String, Object?> outbound) {
  final flat = currentProxy(outbound);
  return XrayLink(
    document: _document({
      for (final MapEntry(:key, :value) in flat.entries)
        if (key != 'tag') key: value,
    }),
    hostName: _text(readObject(flat, 'settings')['address']) ?? '',
    isShadowSocks: outbound['protocol'] == 'shadowsocks',
  );
}

/// The SOCKS port is a placeholder: both native sides move it to a free port
/// and add a password before the core starts.
Map<String, Object?> _document(Map<String, Object?> outbound) =>
    withUdpHopMasks(<String, Object?>{
      'log': <String, Object?>{'loglevel': 'error'},
      'inbounds': <Object?>[
        <String, Object?>{
          'listen': '127.0.0.1',
          'port': _defaultSocksPort,
          'protocol': XrayKeys.socks,
          'settings': <String, Object?>{'udp': true},
        },
      ],
      'outbounds': <Object?>[currentProxy(outbound)],
    });

const int _defaultSocksPort = 10808;

String _decodeFragment(String fragment) {
  final name = _withoutDescription(fragment);
  try {
    return Uri.decodeComponent(name);
  } on ArgumentError {
    return name;
  }
}

/// Remnawave appends the server's description after the name for the clients
/// that show it. A `?` of the name itself comes escaped.
String _withoutDescription(String fragment) =>
    fragment.split('?serverDescription=').first;

Uri? _uriOf(String text) {
  final Uri uri;
  try {
    uri = Uri.parse(text);
  } on FormatException {
    return null;
  }
  if (uri.host.isEmpty || !uri.hasPort) return null;
  return uri;
}

/// Links use both alphabets, usually without padding.
List<String> _split(String? value) {
  if (value == null || value.isEmpty) return const <String>[];
  return <String>[
    for (final part in value.split(','))
      if (part.trim().isNotEmpty) part.trim(),
  ];
}

void _put(Map<String, Object?> target, String key, String? value) {
  if (value != null && value.isNotEmpty) target[key] = value;
}

void _putInt(Map<String, Object?> target, String key, String? value) {
  final number = value == null ? null : int.tryParse(value);
  if (number != null) target[key] = number;
}

/// Null for anything but a JSON object: a broken `extra` is left out rather
/// than refusing the whole link.
Map<String, Object?>? _jsonObject(String? text) {
  if (text == null || text.isEmpty) return null;
  return decodeJsonObject(text);
}

void _putHeader(Map<String, Object?> settings, String? type) {
  if (type != null && type.isNotEmpty && type != 'none') {
    settings['header'] = <String, Object?>{'type': type};
  }
}

String? _text(Object? value) => switch (value) {
  final String text => text.isEmpty ? null : text,
  final num number => number.toString(),
  _ => null,
};

int? _number(Object? value) => switch (value) {
  final int number => number,
  final num number => number.toInt(),
  final String text => int.tryParse(text.trim()),
  _ => null,
};
