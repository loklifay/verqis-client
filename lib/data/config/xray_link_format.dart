import 'dart:convert';

import 'package:meta/meta.dart';

import '../../core/ip/host_literal.dart';
import 'json_read.dart';
import 'xray_flavour.dart';
import 'xray_links.dart';

/// [lost] names, by their place in the document, what the link does not
/// carry. It is learnt by reading the link back with [parseXrayLink], so it
/// cannot drift from the import.
@immutable
final class XrayShareLink {
  const XrayShareLink({required this.link, required this.lost});

  final String link;
  final List<String> lost;
}

/// The first server of [nativeConfig] as a share link, after XTLS's proposal
/// (github.com/XTLS/Xray-core/discussions/716) and v2rayN's vmess blob. Null
/// where the server has no scheme, as MASQUE, XDRIVE and WireGuard.
XrayShareLink? formatXrayLink(String nativeConfig, {String? name}) {
  final document = decodeJsonObject(nativeConfig);
  if (document == null) return null;
  final outbounds = readObjectList(document, 'outbounds');
  final outbound = outbounds.where(xrayLeads).firstOrNull;
  if (outbound == null) return null;

  final label = name == null || name.isEmpty ? null : name;
  final link = switch (readString(outbound, 'protocol')) {
    'vless' => _vless(outbound, label),
    'trojan' => _trojan(outbound, label),
    'vmess' => _vmess(outbound, label),
    'shadowsocks' => _shadowSocks(outbound, label),
    'hysteria' => _hysteria(outbound, label),
    _ => null,
  };
  if (link == null) return null;
  final back = switch (parseXrayLink(link)) {
    final parsed? => readObjectList(parsed.document, 'outbounds').firstOrNull,
    null => null,
  };
  if (back == null) return null;

  final lost = <String>[
    for (final key in document.keys)
      if (!_carriedByTheLink.contains(key)) key,
    for (final (index, other) in outbounds.indexed)
      if (xrayLeads(other) && !identical(other, outbound)) 'outbounds[$index]',
  ];
  _differences(_comparable(outbound), _comparable(back), '', lost);
  return XrayShareLink(link: link, lost: lost);
}

/// `inbounds` is this app's loopback port, which every receiver makes its own.
const Set<String> _carriedByTheLink = {'log', 'inbounds', 'outbounds'};

String? _vless(Map<String, Object?> outbound, String? name) {
  final server = readObject(outbound, 'settings');
  final id = readString(server, 'id');
  if (id == null) return null;

  final stream = readObject(outbound, 'streamSettings');
  final query = _streamQuery(stream);
  query['encryption'] = readString(server, 'encryption') ?? 'none';
  final flow = readString(server, 'flow');
  if (flow != null && flow.isNotEmpty) query['flow'] = flow;
  return _url('vless', id, server, query, name);
}

String? _trojan(Map<String, Object?> outbound, String? name) {
  final server = readObject(outbound, 'settings');
  final password = readString(server, 'password');
  if (password == null) return null;
  // The scheme implies TLS, so its absence is written.
  final query = <String, String>{
    'security': 'none',
    ..._streamQuery(readObject(outbound, 'streamSettings')),
  };
  return _url('trojan', password, server, query, name);
}

/// v2rayN's blob: what most clients read for vmess, where the URL form
/// differs from one to the next.
String? _vmess(Map<String, Object?> outbound, String? name) {
  final server = readObject(outbound, 'settings');
  final address = readString(server, 'address');
  final port = readInt(server, 'port');
  final id = readString(server, 'id');
  if (address == null || port == null || id == null) return null;

  final stream = readObject(outbound, 'streamSettings');
  final network = _networkOf(stream);
  final transport = readObject(stream, _transportKeys[network] ?? '');
  final (:host, :path, :type) = switch (network) {
    'ws' => (
      host: readString(readObject(transport, 'headers'), 'Host'),
      path: readString(transport, 'path'),
      type: null,
    ),
    'httpupgrade' || 'xhttp' => (
      host: readString(transport, 'host'),
      path: readString(transport, 'path'),
      type: network == 'xhttp' ? readString(transport, 'mode') : null,
    ),
    'http' => (
      host: readStringList(transport, 'host').join(','),
      path: readString(transport, 'path'),
      type: null,
    ),
    'grpc' => (
      host: readString(transport, 'authority'),
      path: readString(transport, 'serviceName'),
      type: readBool(transport, 'multiMode') == true ? 'multi' : null,
    ),
    'quic' => (
      host: readString(transport, 'security'),
      path: readString(transport, 'key'),
      type: _headerOf(transport),
    ),
    'tcp' => (
      host: _requestOf(transport).host,
      path: _requestOf(transport).path,
      type: _headerOf(transport),
    ),
    _ => (host: null, path: null, type: _headerOf(transport)),
  };
  final tls = readString(stream, 'security') == 'tls'
      ? readObject(stream, 'tlsSettings')
      : null;

  final blob = <String, Object?>{
    'v': '2',
    'ps': name ?? '',
    'add': address,
    'port': '$port',
    'id': id,
    'aid': '${readInt(server, 'alterId') ?? 0}',
    'scy': readString(server, 'security') ?? 'auto',
    'net': network == 'http' ? 'h2' : network,
    'type': type ?? 'none',
    'host': host ?? '',
    'path': path ?? '',
    'tls': tls == null ? '' : 'tls',
    if (tls != null) ...{
      'sni': readString(tls, 'serverName') ?? '',
      'alpn': readStringList(tls, 'alpn').join(','),
      'fp': readString(tls, 'fingerprint') ?? '',
    },
  };
  return 'vmess://${base64.encode(utf8.encode(jsonEncode(blob)))}';
}

/// SIP002. A 2022 method keeps the pair in clear, as SIP022 asks.
String? _shadowSocks(Map<String, Object?> outbound, String? name) {
  final server = readObject(outbound, 'settings');
  final method = readString(server, 'method');
  final password = readString(server, 'password');
  if (method == null || password == null) return null;

  final userInfo = method.startsWith('2022-')
      ? '${_encoded(method)}:${_encoded(password)}'
      : base64Url.encode(utf8.encode('$method:$password')).replaceAll('=', '');
  final authority = _authority(server);
  if (authority == null) return null;
  return 'ss://$userInfo@$authority${_fragment(name)}';
}

String? _hysteria(Map<String, Object?> outbound, String? name) {
  final settings = readObject(outbound, 'settings');
  if (readInt(settings, 'version') != 2) return null;
  final stream = readObject(outbound, 'streamSettings');
  final auth = readString(readObject(stream, 'hysteriaSettings'), 'auth');
  final host = readString(settings, 'address');
  final port = readInt(settings, 'port');
  if (auth == null || host == null || port == null) return null;

  var ports = '$port';
  final query = <String, String>{};
  final finalmask = readObject(stream, 'finalmask');
  var named = finalmask.keys.every((key) => key == 'udp');
  for (final mask in readObjectList(finalmask, 'udp')) {
    final maskSettings = readObject(mask, 'settings');
    switch (readString(mask, 'type')) {
      case 'udphop' when readString(maskSettings, 'mode') == 'intervalRemote':
        ports = readString(maskSettings, 'remotePorts') ?? ports;
        _putText(query, 'mportHopInt', maskSettings['interval']?.toString());
      case 'salamander':
        query['obfs'] = 'salamander';
        _putText(query, 'obfs-password', readString(maskSettings, 'password'));
        if ('${maskSettings['packetSize'] ?? ''}'.split('-') case [
          final smallest,
          final largest,
        ]) {
          query['obfs'] = 'gecko';
          query['minPacketSize'] = smallest;
          query['maxPacketSize'] = largest;
        }
      default:
        named = false;
    }
  }
  if (!named) query['fm'] = jsonEncode(finalmask);
  // The first port of the list is the one dialled.
  if (ports.split(RegExp('[,-]')).first != '$port') {
    query['mport'] = ports;
    ports = '$port';
  }

  final tls = readObject(stream, 'tlsSettings');
  _putText(query, 'sni', readString(tls, 'serverName'));
  _putText(query, 'ech', readString(tls, 'echConfigList'));
  final pin = readString(tls, 'pinnedPeerCertSha256');
  if (pin != null) {
    query['pinSHA256'] = pin;
  } else if (readBool(tls, 'allowInsecure') == true) {
    query['insecure'] = '1';
  }

  return 'hysteria2://${_encoded(auth)}@${bracketedHost(host)}:$ports/'
      '${_query(query)}${_fragment(name)}';
}

/// The query vless and trojan share: transport, security and the final mask.
Map<String, String> _streamQuery(Map<String, Object?> stream) {
  final query = <String, String>{};
  final network = _networkOf(stream);
  if (network != 'tcp') query['type'] = network;
  final transport = readObject(stream, _transportKeys[network] ?? '');

  switch (network) {
    case 'tcp':
      _putText(query, 'headerType', _headerOf(transport));
      _putText(query, 'path', _requestOf(transport).path);
      _putText(query, 'host', _requestOf(transport).host);
    case 'kcp':
      _putText(query, 'mtu', readInt(transport, 'mtu')?.toString());
      _putText(query, 'tti', readInt(transport, 'tti')?.toString());
    case 'ws':
      _putText(query, 'path', readString(transport, 'path'));
      _putText(
        query,
        'host',
        readString(readObject(transport, 'headers'), 'Host'),
      );
    case 'httpupgrade':
      _putText(query, 'path', readString(transport, 'path'));
      _putText(query, 'host', readString(transport, 'host'));
    case 'http':
      _putText(query, 'path', readString(transport, 'path'));
      _putText(query, 'host', readStringList(transport, 'host').join(','));
    case 'grpc':
      _putText(query, 'serviceName', readString(transport, 'serviceName'));
      _putText(query, 'authority', readString(transport, 'authority'));
      if (readBool(transport, 'multiMode') case final multi?) {
        query['mode'] = multi ? 'multi' : 'gun';
      }
    case 'quic':
      _putText(query, 'quicSecurity', readString(transport, 'security'));
      _putText(query, 'key', readString(transport, 'key'));
      _putText(query, 'headerType', _headerOf(transport));
    case 'xhttp':
      _putText(query, 'path', readString(transport, 'path'));
      _putText(query, 'host', readString(transport, 'host'));
      _putText(query, 'mode', readString(transport, 'mode'));
      // The core takes everything but these three from `extra` once it is present.
      final extra = <String, Object?>{
        for (final MapEntry(:key, :value) in _xhttpOf(transport).entries)
          if (!_xhttpInQuery.contains(key)) key: value,
      };
      if (extra.isNotEmpty) query['extra'] = jsonEncode(extra);
  }

  final security = readString(stream, 'security') ?? 'none';
  if (security != 'none') {
    query['security'] = security;
    final settings = readObject(stream, switch (security) {
      'tls' => 'tlsSettings',
      'xtls' => 'xtlsSettings',
      _ => 'realitySettings',
    });
    _putText(query, 'sni', readString(settings, 'serverName'));
    _putText(query, 'alpn', readStringList(settings, 'alpn').join(','));
    _putText(query, 'fp', readString(settings, 'fingerprint'));
    if (security == 'tls') {
      _putText(query, 'pcs', readString(settings, 'pinnedPeerCertSha256'));
      _putText(query, 'vcn', readString(settings, 'verifyPeerCertByName'));
      _putText(query, 'ech', readString(settings, 'echConfigList'));
    }
    if (security == 'reality') {
      _putText(query, 'pbk', readString(settings, 'publicKey'));
      _putText(query, 'sid', readString(settings, 'shortId'));
      _putText(query, 'spx', readString(settings, 'spiderX'));
      _putText(query, 'pqv', readString(settings, 'mldsa65Verify'));
    }
  }

  final mask = readObject(stream, 'finalmask');
  if (mask.isNotEmpty) query['fm'] = jsonEncode(mask);
  return query;
}

const Set<String> _xhttpInQuery = {'host', 'path', 'mode'};

const Map<String, String> _transportKeys = {
  'tcp': 'tcpSettings',
  'kcp': 'kcpSettings',
  'ws': 'wsSettings',
  'httpupgrade': 'httpupgradeSettings',
  'http': 'httpSettings',
  'grpc': 'grpcSettings',
  'quic': 'quicSettings',
  'xhttp': 'xhttpSettings',
};

String _networkOf(Map<String, Object?> stream) =>
    switch (readString(stream, 'network')) {
      null || 'raw' => 'tcp',
      'splithttp' => 'xhttp',
      'h2' => 'http',
      'mkcp' => 'kcp',
      final String other => other,
    };

String? _headerOf(Map<String, Object?> transport) {
  final type = readString(readObject(transport, 'header'), 'type');
  return type == 'none' ? null : type;
}

({String path, String host}) _requestOf(Map<String, Object?> transport) {
  final request = readObject(readObject(transport, 'header'), 'request');
  return (
    path: readStringList(request, 'path').join(','),
    host: readStringList(readObject(request, 'headers'), 'Host').join(','),
  );
}

/// XHTTP settings as the core reads them: `extra`, where present, in place of
/// everything but host, path and mode.
Map<String, Object?> _xhttpOf(Map<String, Object?> settings) {
  final extra = readObject(settings, 'extra');
  if (extra.isEmpty) return settings;
  return {
    ...extra,
    for (final key in _xhttpInQuery)
      if (settings.containsKey(key)) key: settings[key],
  };
}

String? _url(
  String scheme,
  String secret,
  Map<String, Object?> server,
  Map<String, String> query,
  String? name,
) {
  final authority = _authority(server);
  if (authority == null) return null;
  return '$scheme://${_encoded(secret)}@$authority${_query(query)}'
      '${_fragment(name)}';
}

String? _authority(Map<String, Object?> server) {
  final address = readString(server, 'address');
  final port = readInt(server, 'port');
  if (address == null || port == null) return null;
  return '${bracketedHost(address)}:$port';
}

/// Every value escaped as `encodeURIComponent` would, as the proposal asks of
/// `extra` and `fm`. `Uri`'s own query encoding leaves `,` and `:` bare.
String _query(Map<String, String> query) => query.isEmpty
    ? ''
    : '?${[for (final MapEntry(:key, :value) in query.entries) '$key=${_encoded(value)}'].join('&')}';

String _fragment(String? name) => name == null ? '' : '#${_encoded(name)}';

String _encoded(String text) => Uri.encodeComponent(text);

void _putText(Map<String, String> query, String key, String? value) {
  if (value != null && value.isNotEmpty) query[key] = value;
}

/// The outbound with what the core reads the same either way taken out, so
/// that only a real difference is left between the two sides.
Object? _comparable(Map<String, Object?> outbound) {
  final copy = jsonObjectCopy(outbound);
  copy.remove('tag');

  final stream = readObject(copy, 'streamSettings');
  if (stream.isNotEmpty) {
    final network = _networkOf(stream);
    stream['network'] = network == 'tcp' ? null : network;
    if (readString(stream, 'security') == 'none') stream.remove('security');
    final xhttp = readObject(stream, 'xhttpSettings');
    if (xhttp.isNotEmpty) stream['xhttpSettings'] = _xhttpOf(xhttp);
  }

  final protocol = readString(copy, 'protocol');
  if (copy['settings'] case final Map<String, Object?> server) {
    if (protocol == 'vless' && readString(server, 'encryption') == 'none') {
      server.remove('encryption');
    }
    if (protocol == 'vmess') {
      if (readInt(server, 'alterId') == 0) server.remove('alterId');
      if (readString(server, 'security') == 'auto') server.remove('security');
    }
  }
  return _withoutEmpty(copy);
}

Object? _withoutEmpty(Object? value) => switch (value) {
  final Map<String, Object?> map => {
    for (final MapEntry(:key, :value) in map.entries)
      if (_withoutEmpty(value) case final kept? when !_isEmpty(kept)) key: kept,
  },
  final List<Object?> list => [for (final item in list) _withoutEmpty(item)],
  _ => value,
};

bool _isEmpty(Object value) => switch (value) {
  final String text => text.isEmpty,
  final Map<String, Object?> map => map.isEmpty,
  final List<Object?> list => list.isEmpty,
  _ => false,
};

void _differences(Object? sent, Object? read, String path, List<String> out) {
  // A side without the object names each of its leaves, not the object.
  if ((sent is Map<String, Object?> || read is Map<String, Object?>) &&
      (sent is Map<String, Object?>? && read is Map<String, Object?>?)) {
    sent ??= const <String, Object?>{};
    read ??= const <String, Object?>{};
    for (final key in {...sent.keys, ...read.keys}) {
      _differences(
        sent[key],
        read[key],
        path.isEmpty ? key : '$path.$key',
        out,
      );
    }
    return;
  }
  if (sent is List<Object?> &&
      read is List<Object?> &&
      sent.length == read.length) {
    for (final (index, item) in sent.indexed) {
      _differences(item, read[index], '$path[$index]', out);
    }
    return;
  }
  if (sent != read) out.add(path);
}
