import 'dart:io';

import 'package:meta/meta.dart';

import '../../core/text/punycode.dart';
import 'traffic_rule.dart';

/// The word a rule names the resolvers of the network under the tunnel by, the
/// same in storage and in the engines: they differ from network to network.
const String networkResolver = 'network';

/// Which resolver answers for a name, whatever direction its traffic takes.
@immutable
final class ResolverRule {
  const ResolverRule({
    required this.kind,
    required this.value,
    required this.resolver,
    this.enabled = true,
  });

  /// [RuleKind.domain] or [RuleKind.zone] only.
  final RuleKind kind;

  /// Punycode, normalized as a traffic rule is.
  final String value;

  /// An address or [networkResolver], never a name, which would need a
  /// resolver itself.
  final String resolver;

  bool get asksNetwork => resolver == networkResolver;

  final bool enabled;

  /// Storage keeps the ASCII form.
  String get displayValue => toUnicodeDomain(value);

  ResolverRule copyWith({bool? enabled}) => ResolverRule(
    kind: kind,
    value: value,
    resolver: resolver,
    enabled: enabled ?? this.enabled,
  );

  /// The answer too, which [==] leaves out.
  bool sameAs(ResolverRule other) =>
      this == other && resolver == other.resolver && enabled == other.enabled;

  /// One rule per name: otherwise list order, invisible on screen, would pick
  /// the answer.
  @override
  bool operator ==(Object other) =>
      other is ResolverRule && other.kind == kind && other.value == value;

  @override
  int get hashCode => Object.hash(kind, value);
}

/// Null when [value] is not an address. No port: the service asks on 53 and
/// the kill-switch filters match the address alone.
String? resolverAddress(String value) {
  final address = InternetAddress.tryParse(value.trim());
  if (address == null) return null;
  return address.address;
}

/// Null when either half is invalid.
ResolverRule? parseResolverRule({
  required RuleKind kind,
  required String value,
  required String resolver,
}) {
  if (kind != RuleKind.domain && kind != RuleKind.zone) return null;
  final name = normalizeRuleValue(kind, value);
  final address = resolver == networkResolver
      ? networkResolver
      : resolverAddress(resolver);
  if (name == null || address == null) return null;
  return ResolverRule(kind: kind, value: name, resolver: address);
}

/// The rule that names the resolver of [name], in the order the engines match:
/// the name itself, then its narrowest zone.
ResolverRule? resolverRuleOf(Iterable<ResolverRule> rules, String name) {
  ResolverRule? deciding;
  for (final rule in rules) {
    if (rule.kind == RuleKind.domain) {
      if (rule.value == name) return rule;
    } else if ((rule.value == name || name.endsWith('.${rule.value}')) &&
        rule.value.length > (deciding?.value.length ?? 0)) {
      deciding = rule;
    }
  }
  return deciding;
}
