import 'dart:convert';

import '../../core/ip/host_literal.dart';
import 'awg_generator.dart';
import 'config_keys.dart';
import 'json_read.dart';

/// `awg-quick` cannot read angle brackets, so `I1`–`I5` stay commented in
/// `awg0.conf`. Uncommented, the interface refuses to start.
const Set<String> awgCommentedOnServer = {
  ConfigKeys.specialJunk1,
  ConfigKeys.specialJunk2,
  ConfigKeys.specialJunk3,
  ConfigKeys.specialJunk4,
  ConfigKeys.specialJunk5,
};

/// The client file as the server's template lays it out, from the fields of an
/// issued client half. Null without a field the template cannot do without.
String? awgClientConf(
  Map<String, Object?> client, {
  required String primaryDns,
  required String secondaryDns,
}) {
  final clientIp = readString(client, ConfigKeys.clientIp);
  final privateKey = readString(client, ConfigKeys.clientPrivKey);
  final serverPublicKey = readString(client, ConfigKeys.serverPubKey);
  final hostName = readString(client, ConfigKeys.hostName);
  final port = readInt(client, ConfigKeys.port);
  final allowedIps = readStringList(client, ConfigKeys.allowedIps);
  if (clientIp == null ||
      privateKey == null ||
      serverPublicKey == null ||
      hostName == null ||
      port == null ||
      allowedIps.isEmpty) {
    return null;
  }

  final addresses = [
    for (final address in clientIp.split(','))
      if (address.trim() case final String trimmed when trimmed.isNotEmpty)
        trimmed.contains(':') ? '$trimmed/128' : '$trimmed/32',
  ];
  final presharedKey = readString(client, ConfigKeys.pskKey);
  final keepAlive = readString(client, ConfigKeys.persistentKeepAlive);
  return [
    _interface,
    'Address = ${addresses.join(', ')}',
    'DNS = $primaryDns, $secondaryDns',
    'PrivateKey = $privateKey',
    for (final key in ConfigKeys.awgProtocolKeys)
      if (readString(client, key) case final String value) '$key = $value',
    '',
    '[Peer]',
    'PublicKey = $serverPublicKey',
    if (presharedKey != null) 'PresharedKey = $presharedKey',
    'AllowedIPs = ${allowedIps.join(', ')}',
    'Endpoint = ${bracketedHost(hostName)}:$port',
    if (keepAlive != null) 'PersistentKeepalive = $keepAlive',
    '',
  ].join('\n');
}

/// Commented lines included.
Map<String, Object?> readAwgObfuscation(String conf) {
  final fields = _fieldsOf(conf);
  return <String, Object?>{
    for (final key in ConfigKeys.awgProtocolKeys)
      if (fields[key] case final String value) key: value,
  };
}

/// Sections are not told apart: the keys that matter appear in one only.
String? readAwgField(String conf, String key) => _fieldsOf(conf)[key];

/// Replaces the obfuscation in `[Interface]`, leaving keys, address, port and
/// peers untouched so issued accesses stay valid.
String writeAwgObfuscation(
  String conf,
  Map<String, Object?> settings, {
  Set<String> commented = const <String>{},
}) {
  final lines = const LineSplitter().convert(conf);
  final block = [
    for (final key in ConfigKeys.awgProtocolKeys)
      if (readString(settings, key) case final String value)
        '${commented.contains(key) ? '# ' : ''}$key = $value',
  ];

  final kept = <String>[];
  var section = '';
  var inserted = false;
  var insertAt = -1;

  for (final line in lines) {
    final trimmed = line.trim();
    if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
      if (section == _interface && !inserted) {
        insertAt = kept.length;
        inserted = true;
      }
      section = trimmed;
      kept.add(line);
      continue;
    }

    final key = section == _interface ? _keyOf(trimmed) : null;
    if (key != null && ConfigKeys.awgProtocolKeys.contains(key)) {
      if (!inserted) {
        insertAt = kept.length;
        inserted = true;
      }
      continue;
    }
    kept.add(line);
  }

  if (!inserted) insertAt = kept.length;
  kept.insertAll(insertAt, block);

  final text = kept.join('\n');
  return conf.endsWith('\n') ? '$text\n' : text;
}

/// The keepalive is rewritten too: it is a range only from 3.1, which an older
/// engine cannot read. Keys, address and endpoint stay.
Map<String, Object?> clientWithObfuscation(
  Map<String, Object?> client,
  Map<String, Object?> settings,
) {
  final keepAlive = awgVersionOf(settings) == AwgVersion.v3
      ? ProtocolDefaults.awgPersistentKeepAlive
      : ProtocolDefaults.persistentKeepAlive;
  final conf = readString(client, ConfigKeys.config);

  return <String, Object?>{
    for (final entry in client.entries)
      if (!ConfigKeys.awgProtocolKeys.contains(entry.key))
        entry.key: entry.value,
    for (final key in ConfigKeys.awgProtocolKeys)
      if (readString(settings, key) case final String value) key: value,
    ConfigKeys.persistentKeepAlive: keepAlive,
    if (conf != null)
      ConfigKeys.config: _withKeepalive(
        writeAwgObfuscation(conf, settings),
        keepAlive,
      ),
  };
}

final RegExp _keepaliveLine = RegExp(
  r'^([ \t]*PersistentKeepalive[ \t]*=[ \t]*).*$',
  multiLine: true,
);

String _withKeepalive(String conf, String value) =>
    conf.replaceFirstMapped(_keepaliveLine, (match) => '${match[1]}$value');

const String _interface = '[Interface]';

/// A commented `# I1 = ...` is still that parameter, so a rewrite does not
/// leave the old value beside the new one.
String? _keyOf(String line) {
  final separator = line.indexOf('=');
  if (separator <= 0) return null;
  var name = line.substring(0, separator).trim();
  if (name.startsWith('#')) name = name.substring(1).trim();
  return name.isEmpty ? null : name;
}

Map<String, String> _fieldsOf(String conf) {
  final fields = <String, String>{};
  for (final rawLine in const LineSplitter().convert(conf)) {
    final line = rawLine.trim();
    if (line.startsWith('[') && line.endsWith(']')) continue;
    final separator = line.indexOf('=');
    if (separator <= 0) continue;
    final value = line.substring(separator + 1).trim();
    if (value.isEmpty) continue;
    if (_keyOf(line) case final String key) fields[key] = value;
  }
  return fields;
}
