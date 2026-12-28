import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_providers.dart';
import 'package:verqis_client/features/settings/dns_records_providers.dart';

import '../../data/desktop/fake_service.dart';
import '../../data/desktop/test_service.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  for (final answers in [true, false]) {
    test('a service ${answers ? 'with' : 'older than'} the records says so '
        'once it has answered', () async {
      final channel = FakeTunnelChannel();
      final client = ServiceClient(FakeService(dnsRecords: answers).connect);
      final container = ProviderContainer(
        overrides: TestService(channel: channel, client: client).overrides,
      );
      addTearDown(() async {
        container.dispose();
        await client.dispose();
        await channel.dispose();
      });
      final told = container.listen(
        serviceAnswersDnsRecordsProvider,
        (_, _) {},
      );
      expect(told.read(), isTrue);

      await client.probe();
      container.invalidate(desktopServiceStatusProvider);
      await container.read(desktopServiceStatusProvider.future);
      await container.pump();

      expect(told.read(), answers);
    });
  }
}
