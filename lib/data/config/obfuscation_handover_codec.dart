import 'dart:convert';

import '../../domain/server/obfuscation_handover.dart';
import 'awg_settings.dart';
import 'config_keys.dart';
import 'json_read.dart';
import 'managed_rules_codec.dart';

abstract final class _Keys {
  static const String settings = 'settings';
  static const String prepared = 'prepared';
  static const String version = 'version';
  static const String obfuscation = 'obfuscation';
}

const int _documentVersion = 1;

Map<String, Object?> encodeObfuscationSource(ObfuscationSource source) => {
  ManagedRulesKeys.address: source.address,
  ManagedRulesKeys.port: source.port,
};

/// Foreign input, read as strictly as the rule mark: an IPv4 address and a
/// real port only.
ObfuscationSource? decodeObfuscationSource(Map<String, Object?> json) =>
    switch (decodeManagedRulesSource(json)) {
      final source? => ObfuscationSource(
        address: source.address,
        port: source.port,
      ),
      null => null,
    };

/// The obfuscation keys of [settings] as text, in writing order.
Map<String, String> obfuscationKeysOf(Map<String, Object?> settings) => {
  for (final key in ConfigKeys.awgProtocolKeys)
    if (readString(settings, key) case final String value) key: value,
};

/// What the responder answers on `/obfuscation/<container>`.
String preparedObfuscationDocument(Map<String, Object?> settings) =>
    jsonEncode({
      _Keys.version: _documentVersion,
      _Keys.obfuscation: obfuscationKeysOf(settings),
    });

/// Null for anything but a set the engine would take: the body comes from
/// the network, and a refused value would stop the engine rather than the
/// handshake.
Map<String, String>? parsePreparedObfuscation(String body) {
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    return null;
  }
  if (decoded is! Map<String, Object?>) return null;
  if (readInt(decoded, _Keys.version) != _documentVersion) {
    return null;
  }
  final set = obfuscationKeysOf(readObject(decoded, _Keys.obfuscation));
  if (set.isEmpty ||
      validateAwgSettings(set).values
          .any((problem) => problem.refusedByEngine)) {
    return null;
  }
  return set;
}

Map<String, Object?> encodeSecondObfuscation(SecondObfuscation second) => {
  _Keys.settings: second.settings,
  if (second.prepared) _Keys.prepared: true,
};

SecondObfuscation? decodeSecondObfuscation(Map<String, Object?> json) {
  final settings = obfuscationKeysOf(readObject(json, _Keys.settings));
  if (settings.isEmpty) return null;
  return SecondObfuscation(
    settings: settings,
    prepared: readBool(json, _Keys.prepared) ?? false,
  );
}
