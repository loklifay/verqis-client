import 'dart:convert';
import 'dart:io';

import '../../core/errors.dart';
import '../../core/ip/host_literal.dart';
import '../../core/result.dart';
import '../../domain/protocol/vpn_protocol.dart';
import 'config_keys.dart';

/// The original's `ImportController::extractWireGuardConfig`. Refused as
/// `multiplePeers` past one `[Peer]`, then as `malformed` without `Endpoint`,
/// `PrivateKey`, `Address` or `PublicKey`.
Result<Map<String, Object?>> parseWireGuardConf(String text) {
  final (:fields, :peers) = _readConf(text);
  if (peers > 1) {
    return const Result.failure(
      ConfigFailure(ConfigFailureReason.multiplePeers),
    );
  }

  final endpoint = _parseEndpoint(fields[WireGuardConfKeys.endpoint]);
  final privateKey = fields[WireGuardConfKeys.privateKey];
  final address = fields[WireGuardConfKeys.address];
  final serverPublicKey = fields[WireGuardConfKeys.publicKey];
  if (endpoint == null ||
      privateKey == null ||
      address == null ||
      serverPublicKey == null) {
    return const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
  }

  final isAwg = ConfigKeys.awgProtocolKeys.any(fields.containsKey);
  final protocol = isAwg ? VpnProtocol.awg : VpnProtocol.wireGuard;
  final container = isAwg ? DockerContainer.awg : DockerContainer.wireGuard;

  final client = <String, Object?>{
    ConfigKeys.config: text,
    ConfigKeys.hostName: endpoint.host,
    ConfigKeys.port: endpoint.port,
    ConfigKeys.clientPrivKey: privateKey,
    ConfigKeys.clientIp: address,
    ConfigKeys.serverPubKey: serverPublicKey,
    ConfigKeys.allowedIps: _parseAllowedIps(
      fields[WireGuardConfKeys.allowedIps],
    ),
  };

  final mtu = fields[WireGuardConfKeys.mtu];
  if (mtu != null) client[ConfigKeys.mtu] = mtu;

  final presharedKey =
      fields[WireGuardConfKeys.presharedKey] ??
      fields[WireGuardConfKeys.preSharedKey];
  if (presharedKey != null) client[ConfigKeys.pskKey] = presharedKey;

  final keepAlive = fields[WireGuardConfKeys.persistentKeepalive];
  if (keepAlive != null) client[ConfigKeys.persistentKeepAlive] = keepAlive;

  for (final key in ConfigKeys.awgProtocolKeys) {
    final value = fields[key];
    if (value != null) client[key] = value;
  }

  final server = <String, Object?>{
    ConfigKeys.lastConfig: jsonEncode(client),
    ConfigKeys.isThirdPartyConfig: true,
    ConfigKeys.port: '${endpoint.port}',
    ConfigKeys.transportProto: 'udp',
  };

  final dns = _parseDns(fields[WireGuardConfKeys.dns]);

  return Result.success(<String, Object?>{
    ConfigKeys.containers: [
      {ConfigKeys.container: container.wireName, protocol.wireName: server},
    ],
    ConfigKeys.defaultContainer: container.wireName,
    ConfigKeys.hostName: endpoint.host,
    if (dns.isNotEmpty) ConfigKeys.dns1: dns.first,
    if (dns.length > 1) ConfigKeys.dns2: dns[1],
  });
}

/// A file without the line gets one under `[Peer]`, or the next edit of the
/// text would quietly take the keepalive back.
String withConfKeepalive(String conf, String value) {
  if (_keepaliveLine.hasMatch(conf)) {
    return conf.replaceFirstMapped(
      _keepaliveLine,
      (match) => '${match[1]}$value',
    );
  }
  final lines = conf.split('\n');
  final peer = lines.indexWhere((line) => _uncommented(line) == _peerSection);
  if (peer < 0) return conf;
  final ending = lines[peer].endsWith('\r') ? '\r' : '';
  lines.insert(
    peer + 1,
    '${WireGuardConfKeys.persistentKeepalive} = $value$ending',
  );
  return lines.join('\n');
}

final RegExp _keepaliveLine = RegExp(
  r'^([ \t]*PersistentKeepalive[ \t]*=[ \t]*)[^\r\n]*',
  multiLine: true,
);

/// The file this device keeps beside the fields, so the next edit of the text
/// does not take the endpoint back.
String withConfEndpoint(String conf, String host, int port) =>
    conf.replaceFirstMapped(
      _endpointLine,
      (match) => '${match[1]}${bracketedHost(host)}:$port',
    );

final RegExp _endpointLine = RegExp(
  r'^([ \t]*Endpoint[ \t]*=[ \t]*)[^\r\n]*',
  multiLine: true,
);

/// Only an existing line moves: a file without one names a peer that takes no
/// preshared key, and a key added to it alone would not match the server.
String withConfPresharedKey(String conf, String value) =>
    conf.replaceFirstMapped(_presharedKeyLine, (match) => '${match[1]}$value');

final RegExp _presharedKeyLine = RegExp(
  r'^([ \t]*Pre[Ss]haredKey[ \t]*=[ \t]*)[^\r\n]*',
  multiLine: true,
);

/// `[Interface]` together with the first `[Peer]`: a later peer would
/// otherwise overwrite the first one key by key. The list keys add up when
/// repeated, as wg-quick reads them.
Map<String, String> readConfFields(String text) => _readConf(text).fields;

({Map<String, String> fields, int peers}) _readConf(String text) {
  final fields = <String, String>{};
  var peers = 0;
  for (final rawLine in const LineSplitter().convert(text)) {
    final line = _uncommented(rawLine);
    if (line.startsWith('[') && line.endsWith(']')) {
      if (line == _peerSection) peers++;
      continue;
    }
    if (peers > 1) continue;
    final separator = line.indexOf('=');
    if (separator <= 0) continue;
    final value = line.substring(separator + 1).trim();
    if (value.isEmpty) continue;
    final key = line.substring(0, separator).trim();
    final previous = fields[key];
    fields[key] = previous != null && _listKeys.contains(key)
        ? '$previous, $value'
        : value;
  }
  return (fields: fields, peers: peers);
}

/// As wg-quick reads a line: everything from the first `#` is a comment.
String _uncommented(String line) {
  final pound = line.indexOf('#');
  return (pound < 0 ? line : line.substring(0, pound)).trim();
}

const String _peerSection = '[Peer]';

const Set<String> _listKeys = <String>{
  WireGuardConfKeys.address,
  WireGuardConfKeys.allowedIps,
  WireGuardConfKeys.dns,
};

({String host, int port})? _parseEndpoint(String? value) {
  if (value == null) return null;
  final endpoint = value.trim();
  if (endpoint.isEmpty) return null;

  if (endpoint.startsWith('[')) {
    final closing = endpoint.indexOf(']');
    if (closing < 1) return null;
    final host = endpoint.substring(1, closing);
    final rest = endpoint.substring(closing + 1);
    return (host: host, port: _parsePort(rest.replaceFirst(':', '')));
  }

  final separator = endpoint.lastIndexOf(':');
  if (separator <= 0 || _isBareIPv6(endpoint, separator)) {
    return (host: endpoint, port: _parsePort(null));
  }
  return (
    host: endpoint.substring(0, separator),
    port: _parsePort(endpoint.substring(separator + 1)),
  );
}

/// Without brackets the last colon is the port's, unless what precedes it is
/// no address while the whole is one: `2001:db8::1` carries no port.
bool _isBareIPv6(String endpoint, int separator) =>
    InternetAddress.tryParse(endpoint)?.type == InternetAddressType.IPv6 &&
    InternetAddress.tryParse(endpoint.substring(0, separator)) == null;

int _parsePort(String? value) =>
    int.tryParse(value?.trim() ?? '') ??
    int.parse(ProtocolDefaults.wireGuardPort);

/// The default is written out: an empty list means «everything» to the desktop
/// service and «no route» to the Android module.
List<String> _parseAllowedIps(String? value) {
  final entries = [
    for (final entry in (value ?? '').split(','))
      if (entry.trim().isNotEmpty) entry.trim(),
  ];
  return entries.isEmpty ? const ['0.0.0.0/0', '::/0'] : entries;
}

/// Unlike the original, a single `DNS` entry is kept, and an IPv6 one too.
/// What is no address is a search domain, which the engines take none of.
List<String> _parseDns(String? value) => [
  for (final entry in (value ?? '').split(','))
    if (InternetAddress.tryParse(entry.trim()) != null) entry.trim(),
];
