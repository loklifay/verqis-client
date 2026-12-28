import 'dart:convert';

import '../../domain/protocol/vpn_protocol.dart';
import 'awg_conf.dart';
import 'config_keys.dart';
import 'json_read.dart';

/// A server document as a key, without what the original connects without:
/// the client file and the copies of the fields. Each goes only where
/// [completeKeyDocument] gives the same value back.
Map<String, Object?> compactKeyDocument(Map<String, Object?> document) =>
    _eachAwg(document, _compact);

/// The fields [compactKeyDocument] leaves out, put back. A field the document
/// carries is kept as it is.
Map<String, Object?> completeKeyDocument(Map<String, Object?> document) =>
    _eachAwg(document, _complete);

typedef _Dns = ({String primary, String secondary});

typedef _Change = Map<String, Object?> Function(
  Map<String, Object?> awg,
  _Dns dns,
);

Map<String, Object?> _eachAwg(Map<String, Object?> document, _Change change) {
  final containers = document[ConfigKeys.containers];
  if (containers is! List) return document;
  final dns = (
    primary:
        readString(document, ConfigKeys.dns1) ?? ProtocolDefaults.primaryDns,
    secondary:
        readString(document, ConfigKeys.dns2) ?? ProtocolDefaults.secondaryDns,
  );
  return {
    ...document,
    ConfigKeys.containers: [
      for (final container in containers) _changed(container, change, dns),
    ],
  };
}

Object? _changed(Object? container, _Change change, _Dns dns) {
  if (container is! Map<String, Object?>) return container;
  final key = VpnProtocol.awg.wireName;
  return switch (container[key]) {
    final Map<String, Object?> awg => {...container, key: change(awg, dns)},
    _ => container,
  };
}

Map<String, Object?> _compact(Map<String, Object?> awg, _Dns dns) {
  final client = _clientOf(awg);
  if (client == null) return awg;
  final conf = awgClientConf(
    client,
    primaryDns: dns.primary,
    secondaryDns: dns.secondary,
  );
  final compacted = {
    for (final MapEntry(:key, :value) in client.entries)
      if (!(key == ConfigKeys.config && value == conf) &&
          !(key == ConfigKeys.clientId &&
              value == client[ConfigKeys.clientPubKey]))
        key: value,
  };
  return {
    for (final MapEntry(:key, :value) in awg.entries)
      if (!(ConfigKeys.awgProtocolKeys.contains(key) && value == client[key]))
        key: key == ConfigKeys.lastConfig ? jsonEncode(compacted) : value,
  };
}

Map<String, Object?> _complete(Map<String, Object?> awg, _Dns dns) {
  final client = _clientOf(awg);
  if (client == null) return awg;
  final publicKey = readString(client, ConfigKeys.clientPubKey);
  final conf = readString(client, ConfigKeys.config) == null
      ? awgClientConf(
          client,
          primaryDns: dns.primary,
          secondaryDns: dns.secondary,
        )
      : null;
  final completed = {
    ...client,
    if (publicKey != null && !client.containsKey(ConfigKeys.clientId))
      ConfigKeys.clientId: publicKey,
    ConfigKeys.config: ?conf,
  };
  return {
    for (final key in ConfigKeys.awgProtocolKeys)
      if (client[key] case final String value) key: value,
    ...awg,
    if (completed.length != client.length)
      ConfigKeys.lastConfig: jsonEncode(completed),
  };
}

Map<String, Object?>? _clientOf(Map<String, Object?> awg) =>
    switch (awg[ConfigKeys.lastConfig]) {
      final String text => decodeJsonObject(text),
      _ => null,
    };
