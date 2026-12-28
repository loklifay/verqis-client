import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/hosts_records.dart';
import 'package:verqis_client/domain/traffic/dns_record.dart';

void main() {
  test('aliases are records of their own, and the families of a name one', () {
    final reading = readHosts('''
# the stand
10.0.0.5\tNas.Example. cloud.example  # both
fd00::5   nas.example
10.0.0.5  nas.example
''');

    expect(reading.added, const [
      DnsRecord(name: 'nas.example', ipv4: '10.0.0.5', ipv6: 'fd00::5'),
      DnsRecord(name: 'cloud.example', ipv4: '10.0.0.5'),
    ]);
    expect(reading.refused, isEmpty);
    expect(reading.leftOut, 0);
  });

  test('each refused name is told with its reason', () {
    final reading = readHosts(
      '''
127.0.0.1 localhost
10.0.0.5 nas
10.0.0.5 vpn.example
0.0.0.0 ads.example
10.0.0.6 twice.example
10.0.0.7 twice.example
''',
      application: {'vpn.example'},
    );

    expect(reading.added, isEmpty);
    expect(reading.refused, {
      HostsRefusal.twoAddresses: ['twice.example'],
      HostsRefusal.address: ['ads.example'],
      HostsRefusal.name: ['localhost', 'nas', 'vpn.example'],
    });
  });

  test('a name with an answer is a conflict unless the text says the same', () {
    const nas = DnsRecord(
      name: 'nas.example',
      ipv4: '10.0.0.5',
      ipv6: 'fd00::5',
      enabled: false,
    );
    const cloud = DnsRecord(name: 'cloud.example', ipv4: '10.0.0.5');

    final reading = readHosts(
      '10.0.0.9 nas.example\n10.0.0.5 cloud.example',
      existing: const [nas, cloud],
    );

    expect(reading.added, isEmpty);
    expect(reading.taken.single, (
      existing: nas,
      replacement: const DnsRecord(
        name: 'nas.example',
        ipv4: '10.0.0.9',
        ipv6: 'fd00::5',
        enabled: false,
      ),
    ));
  });

  test('no more records are taken than the limit, the rest are counted', () {
    String line(int index) => '10.0.0.5 host$index.example';

    final reading = readHosts(
      [for (var index = 0; index < 3000; index++) line(index)].join('\n'),
      existing: const [DnsRecord(name: 'nas.example', ipv4: '10.0.0.5')],
    );

    expect(reading.added, hasLength(dnsRecordLimit - 1));
    expect(reading.leftOut, 3000 - reading.added.length);
  });
}
