import '../../domain/server/knock.dart';
import 'awg_tags.dart';
import 'config_keys.dart';
import 'json_read.dart';

/// Local consent to knock, never exported.
const String _storedKnockAllowedKey = 'knockAllowed';

/// An entry that cannot be read whole is dropped rather than half-sent.
ServerKnock decodeKnock(Map<String, Object?> json) {
  final entries = <KnockEntry>[
    for (final entry in readObjectList(json, ConfigKeys.sendPayload))
      ?_decodeEntry(entry),
  ];
  return ServerKnock(
    entries: entries,
    // Consent to removed entries does not carry over to their replacements.
    allowed:
        entries.isNotEmpty && (readBool(json, _storedKnockAllowedKey) ?? false),
  );
}

void encodeKnock(
  Map<String, Object?> json,
  ServerKnock knock, {
  required bool includeLocalState,
}) {
  if (knock.isEmpty) {
    json.remove(ConfigKeys.sendPayload);
  } else {
    json[ConfigKeys.sendPayload] = <Map<String, Object?>>[
      for (final entry in knock.entries)
        <String, Object?>{
          ConfigKeys.knockEndpoint: entry.endpoint,
          ConfigKeys.knockProtocol: entry.transport.wireName,
          ConfigKeys.knockPayload: entry.payload,
          if (entry.expectedResponse case final String expected)
            ConfigKeys.knockExpectedResponse: expected,
          ConfigKeys.knockTimeout: entry.timeout.inMilliseconds,
        },
    ];
  }
  if (includeLocalState && knock.allowed) {
    json[_storedKnockAllowedKey] = true;
  } else {
    json.remove(_storedKnockAllowedKey);
  }
}

KnockEntry? _decodeEntry(Map<String, Object?> json) {
  final endpoint = readString(json, ConfigKeys.knockEndpoint);
  final transport = KnockTransport.fromWireName(
    readString(json, ConfigKeys.knockProtocol),
  );
  final payload = readString(json, ConfigKeys.knockPayload);
  if (endpoint == null || transport == null || payload == null) return null;
  if (parseAwgTags(payload) case null || []) return null;

  final expected = readString(json, ConfigKeys.knockExpectedResponse);
  if (expected != null && parseAwgTags(expected) == null) return null;

  final address = parseKnockEndpoint(endpoint);
  if (address == null) return null;

  final timeout = readInt(json, ConfigKeys.knockTimeout);
  return KnockEntry(
    host: address.host,
    port: address.port,
    transport: transport,
    payload: payload,
    expectedResponse: expected,
    timeout: timeout == null || timeout <= 0
        ? KnockEntry.defaultTimeout
        : Duration(milliseconds: timeout),
  );
}

/// `host:port` with an IPv6 literal in brackets. Null otherwise.
({String host, int port})? parseKnockEndpoint(String endpoint) {
  final text = endpoint.trim();
  final int separator;
  if (text.startsWith('[')) {
    final closing = text.indexOf(']');
    if (closing < 0) return null;
    separator = text.indexOf(':', closing);
  } else {
    separator = text.lastIndexOf(':');
  }
  if (separator <= 0 || separator == text.length - 1) return null;

  final host = text.startsWith('[')
      ? text.substring(1, text.indexOf(']'))
      : text.substring(0, separator);
  final port = int.tryParse(text.substring(separator + 1));
  if (host.isEmpty || port == null || port < 1 || port > 65535) return null;
  return (host: host, port: port);
}
