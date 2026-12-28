import 'dart:io';

import '../../domain/traffic/managed_rules.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../subscription/provider_rules_codec.dart';
import 'json_read.dart';

/// Never published: the responder is reached through the tunnel alone.
const int managedRulesPort = 8453;

abstract final class ManagedRulesKeys {
  static const String address = 'address';
  static const String port = 'port';

  /// In the patch settings only: the set the server answers now.
  static const String document = 'document';
}

Map<String, Object?> encodeManagedRulesSource(ManagedRulesSource source) => {
  ManagedRulesKeys.address: source.address,
  ManagedRulesKeys.port: source.port,
};

/// A key is foreign input: only an IPv4 address and a real port pass, so it
/// cannot point the fetch anywhere a URL would.
ManagedRulesSource? decodeManagedRulesSource(Map<String, Object?> json) {
  final address = InternetAddress.tryParse(
    readString(json, ManagedRulesKeys.address) ?? '',
  );
  final port = readInt(json, ManagedRulesKeys.port);
  if (address == null || address.type != InternetAddressType.IPv4) return null;
  if (port == null || port <= 0 || port > 65535) return null;
  return ManagedRulesSource(address: address.address, port: port);
}

/// What the patch keeps in the server record: where it answers and what.
Map<String, Object?> encodeManagedRulesSettings(
  ManagedRulesSource source,
  List<TrafficRule> rules,
) => {
  ...encodeManagedRulesSource(source),
  ManagedRulesKeys.document: providerRuleSetDocument(rules),
};

/// Empty where the settings name no set, as before the first publication.
List<TrafficRule> decodeManagedRules(Map<String, Object?> settings) {
  final document = readString(settings, ManagedRulesKeys.document);
  if (document == null) return const [];
  return parseProviderRuleSet(document).set?.rules ?? const [];
}

/// The settings a publication of [rules] hands the patch. The address is the
/// patch's to read.
Map<String, Object?> managedRulesRequest(List<TrafficRule> rules) => {
  ManagedRulesKeys.document: providerRuleSetDocument(rules),
};

String managedRulesDocumentOf(Map<String, Object?> settings) =>
    readString(settings, ManagedRulesKeys.document) ??
    providerRuleSetDocument(const []);
