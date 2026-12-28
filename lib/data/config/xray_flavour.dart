import 'dart:convert';
import 'dart:io';

import 'json_read.dart';
import 'xray_balancer.dart';

/// What carries an XRay entrance, as clients name it: «VLESS · gRPC · TLS»,
/// «Hysteria2». Read off the first outbound that leads somewhere. [short] keeps
/// one word past the protocol: the transport unless plain TCP, else the security.
String? xrayFlavourOf(String nativeConfig, {bool short = false}) {
  final outbound = _leadingOutbound(nativeConfig);
  if (outbound == null) return null;
  final protocol = readString(outbound, 'protocol');
  final name = _protocols[protocol] ?? '';
  switch (protocol) {
    case 'hysteria':
      final version = readInt(readObject(outbound, 'settings'), 'version');
      return version == 1 ? 'Hysteria' : name;
    // Its transport is its own, as Hysteria's is.
    case 'masque':
      return name;
  }
  final stream = readObject(outbound, 'streamSettings');
  final network = readString(stream, 'network') ?? 'tcp';
  final security = _securities[readString(stream, 'security')];
  final transport = _networks[network] ?? network.toUpperCase();
  if (short) {
    final telling = transport == 'TCP' ? security : transport;
    return [name, ?telling].join(' · ');
  }
  return [name, transport, ?security].join(' · ');
}

/// The protocol alone, as narrow as a chip: «VLESS», «SS», «Hysteria2».
String? xrayProtocolTagOf(String nativeConfig) {
  final outbound = _leadingOutbound(nativeConfig);
  if (outbound == null) return null;
  return switch (readString(outbound, 'protocol')) {
    'shadowsocks' => 'SS',
    'wireguard' => 'WG',
    'hysteria' when readInt(readObject(outbound, 'settings'), 'version') == 1 =>
      'Hysteria',
    final protocol => _protocols[protocol],
  };
}

/// XDRIVE: every exchange is a file written to a remote storage and polled
/// for, so an answer takes seconds where any other transport takes a moment.
bool xrayGoesThroughStorage(String nativeConfig) {
  final outbound = _leadingOutbound(nativeConfig);
  return outbound != null &&
      readString(readObject(outbound, 'streamSettings'), 'network') == 'xdrive';
}

/// Whether the first outbound that leads somewhere carries its bytes over one
/// TCP connection, as a filter counting bytes per connection sees it.
/// Hysteria2, MASQUE, WireGuard, mKCP, QUIC, XDRIVE and XHTTP over HTTP/3 do not.
bool xrayCarriesTcp(String nativeConfig) {
  final outbound = _leadingOutbound(nativeConfig);
  if (outbound == null) return false;
  switch (readString(outbound, 'protocol')) {
    case 'hysteria' || 'masque' || 'wireguard':
      return false;
  }
  final stream = readObject(outbound, 'streamSettings');
  final network = readString(stream, 'network') ?? 'tcp';
  if (!_tcpNetworks.contains(network)) return false;
  final alpn = [
    ...readStringList(readObject(stream, 'tlsSettings'), 'alpn'),
    ...readStringList(readObject(stream, 'realitySettings'), 'alpn'),
  ];
  return !alpn.contains('h3');
}

const Set<String> _tcpNetworks = {
  'tcp',
  'raw',
  'ws',
  'grpc',
  'xhttp',
  'splithttp',
  'httpupgrade',
  'h2',
  'http',
};

/// The servers past the first that a balancer picks among, 0 without one.
int xrayOtherCandidates(String nativeConfig) {
  final document = decodeJsonObject(nativeConfig);
  if (document == null || xrayBalancerTagOf(document) == null) return 0;
  final leading = _leadingOutbounds(document).length;
  return leading > 1 ? leading - 1 : 0;
}

/// The name the session dials over datagrams, where it is one server: the core
/// takes the first address of such a name, while a TCP transport tries them by
/// connecting. Null for a literal, a balancer, a chain and anything over TCP.
String? xrayDatagramHost(String nativeConfig) {
  final document = decodeJsonObject(nativeConfig);
  if (document == null || xrayBalancerTagOf(document) != null) return null;
  if (xrayCarriesTcp(nativeConfig) || xrayGoesThroughStorage(nativeConfig)) {
    return null;
  }
  final outbound = _leadingOutbounds(document).firstOrNull;
  if (outbound == null) return null;
  final stream = readObject(outbound, 'streamSettings');
  if (readString(readObject(stream, 'sockopt'), 'dialerProxy') != null) {
    return null;
  }
  final entry = _addressed(outbound);
  final host = entry == null ? null : readString(entry, 'address')?.trim();
  if (host == null || host.isEmpty || InternetAddress.tryParse(host) != null) {
    return null;
  }
  return host;
}

/// [nativeConfig] dialing [address] for the name [xrayDatagramHost] gave. TLS
/// keeps asking for that name.
String withXrayAddress(String nativeConfig, String address) {
  final document = decodeJsonObject(nativeConfig);
  final outbound = document == null
      ? null
      : _leadingOutbounds(document).firstOrNull;
  final entry = outbound == null ? null : _addressed(outbound);
  final name = entry == null ? null : readString(entry, 'address');
  if (document == null || outbound == null || entry == null || name == null) {
    return nativeConfig;
  }
  entry['address'] = address;
  final stream = readObject(outbound, 'streamSettings');
  if (readString(stream, 'security') == 'tls') {
    final tls = Map<String, Object?>.of(readObject(stream, 'tlsSettings'));
    if ((readString(tls, 'serverName') ?? '').isEmpty) {
      tls['serverName'] = name;
      outbound['streamSettings'] = <String, Object?>{
        ...stream,
        'tlsSettings': tls,
      };
    }
  }
  return jsonEncode(document);
}

/// The server the first leading outbound dials. Null where none names one, as
/// an entrance through storage does not.
({String host, int? port})? xrayEndpointOf(String nativeConfig) {
  final outbound = _leadingOutbound(nativeConfig);
  final entry = outbound == null ? null : _addressed(outbound);
  final host = entry == null ? null : readString(entry, 'address')?.trim();
  if (entry == null || host == null || host.isEmpty) return null;
  return (host: host, port: readInt(entry, 'port'));
}

/// The one outbound of [nativeConfig] whose server the device dials itself: the
/// last of a chain that leads somewhere, as each is reached through the next.
/// [masked] is null where the connection opens with no TLS.
({String document, String host, int port, bool? masked})? xrayDialledOf(
  String nativeConfig,
) {
  final document = decodeJsonObject(nativeConfig);
  if (document == null) return null;
  final outbound = _leadingOutbounds(document).lastOrNull;
  if (outbound == null) return null;
  final settings = readObject(outbound, 'settings');
  final host = readString(settings, 'address')?.trim() ?? '';
  final port = readInt(settings, 'port');
  if (host.isEmpty || port == null) return null;
  final stream = readObject(outbound, 'streamSettings');
  return (
    document: jsonEncode(<String, Object?>{
      'outbounds': [outbound],
    }),
    host: host,
    port: port,
    masked: switch (readString(stream, 'security')) {
      'reality' => true,
      'tls' => false,
      _ => null,
    },
  );
}

/// Every leading outbound that dials [from] dials [host] instead, on [port]
/// where one is given. The rest of a chain or balancer is another server's. A
/// name given up for an address stays the TLS name, as in [withXrayAddress].
String withXrayEndpoint(
  String nativeConfig, {
  required String from,
  required String host,
  int? port,
}) {
  final document = decodeJsonObject(nativeConfig);
  if (document == null) return nativeConfig;
  _moveEndpoint(document, from: from, host: host, port: port);
  return jsonEncode(document);
}

/// [withXrayEndpoint] for a document already decoded, which is left as it is.
Map<String, Object?> withXrayDocumentEndpoint(
  Map<String, Object?> document, {
  required String from,
  required String host,
  int? port,
}) {
  final moved = jsonObjectCopy(document);
  _moveEndpoint(moved, from: from, host: host, port: port);
  return moved;
}

void _moveEndpoint(
  Map<String, Object?> document, {
  required String from,
  required String host,
  required int? port,
}) {
  final pinsName =
      InternetAddress.tryParse(from) == null &&
      InternetAddress.tryParse(host) != null;
  for (final outbound in _leadingOutbounds(document)) {
    final entry = _addressed(outbound);
    final address = entry == null ? null : readString(entry, 'address')?.trim();
    if (entry == null ||
        address == null ||
        address.toLowerCase() != from.toLowerCase()) {
      continue;
    }
    entry['address'] = host;
    if (port != null) entry['port'] = port;
    final stream = readObject(outbound, 'streamSettings');
    if (!pinsName || readString(stream, 'security') != 'tls') continue;
    final tls = Map<String, Object?>.of(readObject(stream, 'tlsSettings'));
    if ((readString(tls, 'serverName') ?? '').isNotEmpty) continue;
    tls['serverName'] = address;
    outbound['streamSettings'] = <String, Object?>{
      ...stream,
      'tlsSettings': tls,
    };
  }
}

/// The settings, where every outbound names its one server.
Map<String, Object?>? _addressed(Map<String, Object?> outbound) {
  final settings = readObject(outbound, 'settings');
  return readString(settings, 'address') != null ? settings : null;
}

Map<String, Object?>? _leadingOutbound(String nativeConfig) {
  final document = decodeJsonObject(nativeConfig);
  return document == null ? null : _leadingOutbounds(document).firstOrNull;
}

Iterable<Map<String, Object?>> _leadingOutbounds(
  Map<String, Object?> document,
) => readObjectList(document, 'outbounds').where(xrayLeads);

/// Whether [outbound] reaches a server. `freedom`, `blackhole` and `dns` do not.
bool xrayLeads(Map<String, Object?> outbound) =>
    _protocols.containsKey(readString(outbound, 'protocol'));

const Map<String, String> _protocols = {
  'vless': 'VLESS',
  'vmess': 'VMess',
  'trojan': 'Trojan',
  'shadowsocks': 'Shadowsocks',
  'hysteria': 'Hysteria2',
  'masque': 'MASQUE',
  'socks': 'SOCKS',
  'http': 'HTTP',
  'wireguard': 'WireGuard',
};

const Map<String, String> _networks = {
  'tcp': 'TCP',
  'raw': 'TCP',
  'ws': 'WS',
  'grpc': 'gRPC',
  'xhttp': 'XHTTP',
  'splithttp': 'XHTTP',
  'httpupgrade': 'HTTPUpgrade',
  'h2': 'H2',
  'http': 'H2',
  'kcp': 'mKCP',
  'mkcp': 'mKCP',
  'quic': 'QUIC',
  'xdrive': 'XDRIVE',
};

const Map<String, String> _securities = {
  'tls': 'TLS',
  'reality': 'REALITY',
  'xtls': 'XTLS',
};
