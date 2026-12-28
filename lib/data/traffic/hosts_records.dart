import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';

import '../../domain/traffic/dns_record.dart';
import '../../domain/traffic/traffic_rule.dart';

/// Every record travels in the config of a session, and a hosts file may be a
/// block list of a hundred thousand names.
const int dnsRecordLimit = 200;

/// The lines read on a keystroke. The names past them count as not fitting.
const int _lineLimit = 2000;

enum HostsRefusal {
  /// Two addresses of one family, of which a record holds one.
  twoAddresses,

  address,

  /// The name takes no record of its own.
  name,
}

/// What a block of a hosts file would add to the records.
@immutable
final class HostsReading {
  const HostsReading({
    required this.added,
    required this.taken,
    required this.refused,
    required this.leftOut,
  });

  final List<DnsRecord> added;

  /// Over the record a name has already, which keeps its switch and the family
  /// the text leaves out.
  final List<({DnsRecord existing, DnsRecord replacement})> taken;
  final Map<HostsRefusal, List<String>> refused;

  final int leftOut;
}

/// [existing] are the records already there, [application] the names the
/// application itself needs.
HostsReading readHosts(
  String text, {
  List<DnsRecord> existing = const [],
  Set<String> application = const {},
}) {
  final found = <String, ({String? ipv4, String? ipv6})>{};
  final refused = <String, HostsRefusal>{};
  var leftOut = 0;
  for (final (index, line) in LineSplitter.split(text).indexed) {
    final fields = line.split('#').first.trim().split(_blanks);
    if (fields.length < 2) continue;
    final [address, ...names] = fields;
    if (index >= _lineLimit) {
      leftOut += names.length;
      continue;
    }
    final ipv4 = dnsRecordAddress(address, InternetAddressType.IPv4);
    final ipv6 = dnsRecordAddress(address, InternetAddressType.IPv6);
    for (final typed in names) {
      final name = normalizeRuleValue(RuleKind.domain, typed);
      if (name == null ||
          dnsRecordNameRefusal(name, application: application) != null) {
        refused[name ?? typed] = HostsRefusal.name;
        continue;
      }
      if (ipv4 == null && ipv6 == null) {
        refused.putIfAbsent(name, () => HostsRefusal.address);
        continue;
      }
      final held = found[name];
      if (_differ(held?.ipv4, ipv4) || _differ(held?.ipv6, ipv6)) {
        refused[name] = HostsRefusal.twoAddresses;
        continue;
      }
      found[name] = (ipv4: held?.ipv4 ?? ipv4, ipv6: held?.ipv6 ?? ipv6);
    }
  }

  final records = {for (final record in existing) record.name: record};
  final added = <DnsRecord>[];
  final taken = <({DnsRecord existing, DnsRecord replacement})>[];
  for (final MapEntry(key: name, value: (:ipv4, :ipv6)) in found.entries) {
    if (refused.containsKey(name)) continue;
    if (records[name] case final held?) {
      final replacement = DnsRecord(
        name: name,
        ipv4: ipv4 ?? held.ipv4,
        ipv6: ipv6 ?? held.ipv6,
        enabled: held.enabled,
      );
      if (replacement != held) {
        taken.add((existing: held, replacement: replacement));
      }
    } else if (records.length + added.length < dnsRecordLimit) {
      added.add(DnsRecord(name: name, ipv4: ipv4, ipv6: ipv6));
    } else {
      leftOut++;
    }
  }
  return HostsReading(
    added: added,
    taken: taken,
    refused: {
      for (final reason in HostsRefusal.values)
        if (refused.containsValue(reason))
          reason: [
            for (final MapEntry(:key, :value) in refused.entries)
              if (value == reason) key,
          ],
    },
    leftOut: leftOut,
  );
}

bool _differ(String? held, String? read) =>
    held != null && read != null && held != read;

final RegExp _blanks = RegExp(r'\s+');
