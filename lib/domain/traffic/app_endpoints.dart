import 'dart:io';

import 'package:meta/meta.dart';

import '../../core/ip/subnet.dart';
import 'rule_list.dart';
import 'traffic_rule.dart';

/// What the application itself fetches from a host.
enum AppEndpointUse { releases, premiumGateway, subscription, ruleList }

/// A host the application's own requests go to. Site rules act on them as on
/// any other traffic while a session is up.
@immutable
final class AppEndpoint {
  const AppEndpoint({required this.host, required this.use, this.label});

  /// Lowercase punycode, or an address as [InternetAddress] prints it.
  final String host;

  final AppEndpointUse use;

  /// The group the host comes from, null for the application's fixed ones.
  final String? label;

  /// Null when [url] has no host a rule could name.
  static AppEndpoint? of(String url, AppEndpointUse use, {String? label}) {
    // Uri keeps a host outside ASCII percent-encoded.
    final host = Uri.decodeComponent(Uri.tryParse(url.trim())?.host ?? '');
    if (host.isEmpty) return null;
    final address = InternetAddress.tryParse(host);
    final name = address == null
        ? normalizeRuleValue(RuleKind.domain, host)
        : address.address;
    if (name == null) return null;
    return AppEndpoint(host: name, use: use, label: label);
  }

  @override
  bool operator ==(Object other) =>
      other is AppEndpoint &&
      other.host == host &&
      other.use == use &&
      other.label == label;

  @override
  int get hashCode => Object.hash(host, use, label);
}

/// The [endpoints] [rule] blocks or sends past the tunnel, in their order.
/// Sets stay out: which names a table holds is not known before it loads.
List<AppEndpoint> endpointsTakenBy(
  TrafficRule rule,
  Iterable<AppEndpoint> endpoints, {
  RuleListLookup? lists,
}) {
  if (rule.direction == RuleDirection.tunnel) return const [];
  return [
    for (final endpoint in endpoints)
      if (_covers(rule, endpoint.host, lists)) endpoint,
  ];
}

bool _covers(TrafficRule rule, String host, RuleListLookup? lists) {
  final isAddress = InternetAddress.tryParse(host) != null;
  return switch (rule.kind) {
    RuleKind.ip => isAddress && cidrContains(rule.value, host),
    RuleKind.domain ||
    RuleKind.zone ||
    RuleKind.regex ||
    RuleKind.list => !isAddress && ruleMatchesName(rule, host, lists: lists),
    RuleKind.geoip || RuleKind.geosite => false,
  };
}
