import 'dart:io';

import 'package:meta/meta.dart';

import '../../core/text/punycode.dart';
import '../protocol/vpn_protocol.dart';
import 'traffic_rule.dart';

/// A name the session answers itself, with nobody asked. A family left out is
/// answered with no addresses.
@immutable
final class DnsRecord {
  const DnsRecord({
    required this.name,
    this.ipv4,
    this.ipv6,
    this.enabled = true,
  });

  /// Punycode, normalized as a traffic rule is. One record per name.
  final String name;

  final String? ipv4;
  final String? ipv6;
  final bool enabled;

  /// Storage keeps the ASCII form.
  String get displayName => toUnicodeDomain(name);

  List<String> get addresses => [?ipv4, ?ipv6];

  DnsRecord copyWith({bool? enabled}) => DnsRecord(
    name: name,
    ipv4: ipv4,
    ipv6: ipv6,
    enabled: enabled ?? this.enabled,
  );

  @override
  bool operator ==(Object other) =>
      other is DnsRecord &&
      other.name == name &&
      other.ipv4 == ipv4 &&
      other.ipv6 == ipv6 &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(name, ipv4, ipv6, enabled);
}

/// Why a name takes no record.
enum DnsRecordNameRefusal {
  /// A single label, which a system completes or asks its neighbours about.
  short,

  /// Devices answer for it themselves over mDNS.
  mdns,

  /// It has an answerer of its own.
  reserved,

  /// The application asks for it.
  application,
}

/// Null when [name], in its stored form, may have a record. [application] are
/// the names the application itself needs.
DnsRecordNameRefusal? dnsRecordNameRefusal(
  String name, {
  Set<String> application = const {},
}) => switch (name) {
  _ when _under(name, 'local') => DnsRecordNameRefusal.mdns,
  _ when _isReserved(name) => DnsRecordNameRefusal.reserved,
  _ when !name.contains('.') => DnsRecordNameRefusal.short,
  _ when application.contains(name) => DnsRecordNameRefusal.application,
  _ => null,
};

/// The zones `netkit/dnsrecord` leaves out too, `.local` aside.
const List<String> _reservedZones = [
  'localhost',
  'onion',
  'arpa',
  'use-application-dns.net',
];

bool _isReserved(String name) =>
    !_under(name, 'home.arpa') &&
    _reservedZones.any((zone) => _under(name, zone));

bool _under(String name, String zone) =>
    name == zone || name.endsWith('.$zone');

/// The stored form of an address a record of [family] may carry, null for
/// anything else: one no host can have, and one that needs a scope.
String? dnsRecordAddress(String typed, InternetAddressType family) {
  final address = InternetAddress.tryParse(typed.trim());
  if (address == null || address.type != family || address.isMulticast) {
    return null;
  }
  final bytes = address.rawAddress;
  final refused = family == InternetAddressType.IPv4
      ? bytes.first == 0 || bytes.first >= 0xe0
      : address.isLinkLocal ||
            address.address.contains('%') ||
            _mapsIpv4(bytes) ||
            bytes.every((byte) => byte == 0);
  // The text of a parsed address is the text that was typed.
  return refused ? null : InternetAddress.fromRawAddress(bytes).address;
}

/// `::ffff:0:0/96`, an IPv4 address written as IPv6.
bool _mapsIpv4(List<int> bytes) =>
    bytes.take(10).every((byte) => byte == 0) &&
    bytes[10] == 0xff &&
    bytes[11] == 0xff;

/// Null when the name takes no record or either address is not one.
DnsRecord? parseDnsRecord({
  required String name,
  String? ipv4,
  String? ipv6,
  bool enabled = true,
}) {
  final asked = normalizeRuleValue(RuleKind.domain, name);
  if (asked == null || dnsRecordNameRefusal(asked) != null) return null;
  final four = ipv4 == null
      ? null
      : dnsRecordAddress(ipv4, InternetAddressType.IPv4);
  final six = ipv6 == null
      ? null
      : dnsRecordAddress(ipv6, InternetAddressType.IPv6);
  if ((ipv4 != null && four == null) || (ipv6 != null && six == null)) {
    return null;
  }
  if (four == null && six == null) return null;
  return DnsRecord(name: asked, ipv4: four, ipv6: six, enabled: enabled);
}

/// Why no record of the session acts.
enum DnsRecordsIdle {
  /// The engine has no resolver of its own to answer with.
  engine,

  /// A proxy session resolves inside its own stack.
  proxy,

  /// Names are left to the resolvers of the network.
  systemDns,

  /// A service older than the records drops them in silence.
  service,
}

/// Null where records act. [protocol] null is no server chosen, which rules
/// nothing out.
DnsRecordsIdle? dnsRecordsIdle({
  required VpnProtocol? protocol,
  required bool viaProxy,
  required bool systemDns,
  bool serviceAnswers = true,
}) => switch (protocol) {
  VpnProtocol.awg || VpnProtocol.wireGuard || VpnProtocol.local || null =>
    viaProxy
        ? DnsRecordsIdle.proxy
        : systemDns
        ? DnsRecordsIdle.systemDns
        : serviceAnswers
        ? null
        : DnsRecordsIdle.service,
  _ => DnsRecordsIdle.engine,
};
