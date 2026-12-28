import '../../domain/protocol/protocol_config.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../traffic/rule_translation.dart';
import 'config_keys.dart';
import 'json_read.dart';

const String _countryPrefix = 'geoip:';
const String _categoryPrefix = 'geosite:';

/// xray-core refuses a whole config over one missing set at connect time, so
/// the names are read out at import to refuse there instead.
({Set<String> countries, Set<String> categories}) geoCodesInRouting(
  Server server,
) {
  final countries = <String>{};
  final categories = <String>{};

  for (final container in server.containers) {
    final config = container.protocolConfig;
    if (config is! XrayProtocolConfig) continue;
    final document = config.clientConfig?.nativeConfig;
    if (document == null) continue;

    final asked = geoCodesInDocument(document);
    countries.addAll(asked.countries);
    categories.addAll(asked.categories);
  }
  return (countries: countries, categories: categories);
}

({Set<String> countries, Set<String> categories}) geoCodesInDocument(
  String document,
) {
  final countries = <String>{};
  final categories = <String>{};
  for (final String value in _valuesIn(document)) {
    final String lowered = value.trim().toLowerCase();
    if (lowered.startsWith(_countryPrefix)) {
      countries.add(_setName(lowered.substring(_countryPrefix.length)));
    } else if (lowered.startsWith(_categoryPrefix)) {
      categories.add(_setName(lowered.substring(_categoryPrefix.length)));
    }
  }
  countries.remove('');
  categories.remove('');
  return (countries: countries, categories: categories);
}

/// Asked of the built document, where protocol, name routing and server key
/// have already decided which rules reach the engine.
bool tunnelConfigNamesGeoSets(Map<String, Object?> config) {
  final asked = geoCodesInTunnelConfig(config);
  return asked.countries.isNotEmpty || asked.categories.isNotEmpty;
}

/// The sets the built config reads from the device's tables, in its rules and
/// in its documents. A rule with a table of its own asks nothing of them.
({Set<String> countries, Set<String> categories}) geoCodesInTunnelConfig(
  Map<String, Object?> config,
) {
  final countries = <String>{};
  final categories = <String>{};
  for (final rule in readObjectList(config, SplitTunnelKeys.domainRules)) {
    final value = readString(rule, 'value')?.trim().toLowerCase();
    if (value == null || value.isEmpty || rule['table'] != null) continue;
    switch (readString(rule, 'kind')) {
      case final kind when kind == RuleKind.geoip.name:
        countries.add(value);
      case final kind when kind == RuleKind.geosite.name:
        categories.add(value);
    }
  }
  for (final Object? value in config.values) {
    if (value is! Map<String, Object?>) continue;
    final document = readString(value, ConfigKeys.config);
    if (document == null) continue;
    final asked = geoCodesInDocument(document);
    countries.addAll(asked.countries);
    categories.addAll(asked.categories);
  }
  return (countries: countries, categories: categories);
}

/// Every string under `routing.rules` and `dns`: sets appear under many fields,
/// including fork-specific ones.
Iterable<String> _valuesIn(String document) sync* {
  final decoded = decodeJsonObject(document);
  if (decoded == null) return;

  if (decoded['routing'] case final Map<String, Object?> routing) {
    if (routing['rules'] case final List<Object?> rules) {
      for (final Object? rule in rules) {
        yield* _strings(rule);
      }
    }
  }
  if (decoded['dns'] case final Map<String, Object?> dns) {
    yield* _strings(dns['servers']);
  }
}

Iterable<String> _strings(Object? node) sync* {
  if (node is String) {
    yield node;
  } else if (node is List<Object?>) {
    for (final Object? entry in node) {
      yield* _strings(entry);
    }
  } else if (node is Map<String, Object?>) {
    for (final Object? entry in node.values) {
      yield* _strings(entry);
    }
  }
}

/// `geoip:!ru` still needs the `ru` set.
String _setName(String value) =>
    value.startsWith('!') ? value.substring(1).trim() : value.trim();
