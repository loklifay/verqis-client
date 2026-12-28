import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_policy_edits.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';

void main() {
  group('a name answered here', () {
    test('is kept as a traffic rule keeps it, with each address given', () {
      final record = parseDnsRecord(
        name: ' API.Stand.Example. ',
        ipv4: ' 192.0.2.40 ',
        ipv6: '2001:DB8::40',
      );

      expect(
        record,
        const DnsRecord(
          name: 'api.stand.example',
          ipv4: '192.0.2.40',
          ipv6: '2001:db8::40',
        ),
      );
      expect(record?.addresses, ['192.0.2.40', '2001:db8::40']);
      expect(
        parseDnsRecord(name: 'стенд.рф', ipv4: '192.0.2.40')?.displayName,
        'стенд.рф',
      );
    });

    test('needs an address, and each one to be of its family', () {
      expect(parseDnsRecord(name: 'api.stand.example'), isNull);
      expect(
        parseDnsRecord(name: 'api.stand.example', ipv4: '2001:db8::40'),
        isNull,
      );
      expect(
        parseDnsRecord(
          name: 'api.stand.example',
          ipv4: '192.0.2.40',
          ipv6: 'stand',
        ),
        isNull,
      );
    });

    test('is never sent to an address no host can have', () {
      for (final address in ['0.0.0.0', '224.0.0.1', '255.255.255.255']) {
        expect(
          dnsRecordAddress(address, InternetAddressType.IPv4),
          isNull,
          reason: address,
        );
      }
      for (final address in ['::', 'ff02::1', 'fe80::1', '::ffff:192.0.2.40']) {
        expect(
          dnsRecordAddress(address, InternetAddressType.IPv6),
          isNull,
          reason: address,
        );
      }
      expect(
        dnsRecordAddress('127.0.0.1', InternetAddressType.IPv4),
        '127.0.0.1',
      );
    });

    test('says why a name takes no record', () {
      expect(dnsRecordNameRefusal('printer.local'), DnsRecordNameRefusal.mdns);
      expect(dnsRecordNameRefusal('site.onion'), DnsRecordNameRefusal.reserved);
      expect(dnsRecordNameRefusal('nas'), DnsRecordNameRefusal.short);
      expect(
        dnsRecordNameRefusal('vpn.example', application: const {'vpn.example'}),
        DnsRecordNameRefusal.application,
      );
      expect(dnsRecordNameRefusal('nas.lan'), isNull);
    });

    /// The table the engines drop a record by.
    test('is refused where the engines refuse it', () {
      const shared = 'server/netkit/dnsrecord/testdata/reserved_names.json';
      final table =
          jsonDecode(File(shared).readAsStringSync()) as Map<String, Object?>;
      for (final name in (table['reserved']! as List<Object?>).cast<String>()) {
        expect(
          dnsRecordNameRefusal(name),
          isIn([DnsRecordNameRefusal.reserved, DnsRecordNameRefusal.mdns]),
          reason: name,
        );
      }
      for (final name in (table['free']! as List<Object?>).cast<String>()) {
        expect(
          dnsRecordNameRefusal(name),
          isIn([null, DnsRecordNameRefusal.short]),
          reason: name,
        );
      }
    });
  });

  group('the records of a policy', () {
    const api = DnsRecord(name: 'api.stand.example', ipv4: '192.0.2.40');
    const db = DnsRecord(name: 'db.stand.example', ipv4: '192.0.2.41');
    final policy = TrafficPolicy(dnsRecords: const [api, db]);

    test('an edit keeps the place, a new name included', () {
      const moved = DnsRecord(name: 'api2.stand.example', ipv4: '192.0.2.50');

      expect(policy.withDnsRecord(moved, replaced: api.name).dnsRecords, [
        moved,
        db,
      ]);
      expect(policy.withDnsRecord(moved).dnsRecords, [api, db, moved]);
    });

    test('one name never has two', () {
      const second = DnsRecord(name: 'db.stand.example', ipv6: '2001:db8::41');

      expect(policy.withDnsRecord(second).dnsRecords, [api, second]);
      expect(policy.withDnsRecord(second, replaced: api.name).dnsRecords, [
        second,
      ]);
      expect(
        policy.mergedWith(TrafficPolicy(dnsRecords: const [second])).dnsRecords,
        [api, db],
      );
    });
  });

  test(
    'the resolver a record outranks is the one that would have answered',
    () {
      const zone = ResolverRule(
        kind: RuleKind.zone,
        value: 'stand.example',
        resolver: '10.0.0.53',
      );
      const narrow = ResolverRule(
        kind: RuleKind.zone,
        value: 'api.stand.example',
        resolver: '10.0.0.54',
      );
      const exact = ResolverRule(
        kind: RuleKind.domain,
        value: 'api.stand.example',
        resolver: '10.0.0.55',
      );

      expect(resolverRuleOf(const [zone, narrow], 'api.stand.example'), narrow);
      expect(
        resolverRuleOf(const [narrow, zone, exact], 'api.stand.example'),
        exact,
      );
      expect(resolverRuleOf(const [zone, exact], 'db.stand.example'), zone);
      expect(resolverRuleOf(const [zone], 'mystand.example'), isNull);
    },
  );

  test('records are said to act only where something answers with them', () {
    DnsRecordsIdle? idle(
      VpnProtocol? protocol, {
      bool viaProxy = false,
      bool systemDns = false,
      bool serviceAnswers = true,
    }) => dnsRecordsIdle(
      protocol: protocol,
      viaProxy: viaProxy,
      systemDns: systemDns,
      serviceAnswers: serviceAnswers,
    );

    expect(idle(VpnProtocol.awg), isNull);
    expect(idle(VpnProtocol.wireGuard), isNull);
    expect(idle(VpnProtocol.local), isNull);
    expect(idle(null), isNull);
    expect(idle(VpnProtocol.xray), DnsRecordsIdle.engine);
    expect(idle(VpnProtocol.ikev2), DnsRecordsIdle.engine);
    expect(idle(VpnProtocol.awg, viaProxy: true), DnsRecordsIdle.proxy);
    expect(idle(VpnProtocol.awg, systemDns: true), DnsRecordsIdle.systemDns);
    expect(
      idle(VpnProtocol.awg, serviceAnswers: false),
      DnsRecordsIdle.service,
    );
  });
}
