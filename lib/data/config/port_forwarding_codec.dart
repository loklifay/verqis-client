import '../../domain/server/port_forwarding.dart';
import 'json_read.dart';

/// Ports are stored as typed text so storage and the form share one parser.
abstract final class ForwardingKeys {
  static const String rules = 'rules';
  static const String id = 'id';
  static const String name = 'name';
  static const String ports = 'ports';
  static const String protocol = 'protocol';
  static const String target = 'target';
  static const String createdAt = 'createdAt';
  static const String pool = 'pool';
  static const String grants = 'grants';
  static const String address = 'address';
  static const String limit = 'limit';
}

PortForwarding decodePortForwarding(Map<String, Object?> settings) {
  final pool = parsePortList(readString(settings, ForwardingKeys.pool) ?? '');
  return PortForwarding(
    rules: decodeForwardingRules(settings),
    pool: pool.isValid ? pool.ranges : const [],
    grants: {
      for (final json in readObjectList(settings, ForwardingKeys.grants))
        if ((
              readString(json, ForwardingKeys.address),
              readInt(json, ForwardingKeys.limit),
            )
            case (final String address, final int limit) when limit >= 0)
          address: limit,
    },
  );
}

/// Without a pool, no grant is kept: there would be nothing to take from.
Map<String, Object?> encodePortForwarding(PortForwarding forwarding) => {
  ...encodeForwardingRules(forwarding.rules),
  if (forwarding.pool.isNotEmpty) ...{
    ForwardingKeys.pool: formatPortList(forwarding.pool),
    ForwardingKeys.grants: [
      for (final MapEntry(:key, :value) in forwarding.grants.entries)
        <String, Object?>{
          ForwardingKeys.address: key,
          ForwardingKeys.limit: value,
        },
    ],
  },
};

List<ForwardingRule> decodeForwardingRules(Map<String, Object?> settings) => [
  for (final json in readObjectList(settings, ForwardingKeys.rules))
    if (_decodeRule(json) case final ForwardingRule rule) rule,
];

Map<String, Object?> encodeForwardingRules(List<ForwardingRule> rules) => {
  ForwardingKeys.rules: [
    for (final rule in rules)
      <String, Object?>{
        ForwardingKeys.id: rule.id,
        ForwardingKeys.name: rule.name,
        ForwardingKeys.ports: formatPortList(rule.ports),
        ForwardingKeys.protocol: rule.protocol.wireName,
        ForwardingKeys.target: rule.targetAddress,
        ForwardingKeys.createdAt: rule.createdAt.toIso8601String(),
      },
  ],
};

ForwardingRule? _decodeRule(Map<String, Object?> json) {
  final id = readString(json, ForwardingKeys.id);
  final target = readString(json, ForwardingKeys.target);
  final ports = parsePortList(readString(json, ForwardingKeys.ports) ?? '');
  if (id == null || target == null || !ports.isValid) return null;

  return ForwardingRule(
    id: id,
    name: readString(json, ForwardingKeys.name) ?? '',
    ports: ports.ranges,
    protocol:
        ForwardedProtocol.fromWireName(
          readString(json, ForwardingKeys.protocol) ?? '',
        ) ??
        ForwardedProtocol.both,
    targetAddress: target,
    createdAt:
        DateTime.tryParse(readString(json, ForwardingKeys.createdAt) ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0),
  );
}
