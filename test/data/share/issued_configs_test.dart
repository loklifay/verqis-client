import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/share/issued_configs.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';

import '../storage/in_memory_secure_store.dart';

void main() {
  group('the accesses handed out', () {
    Future<IssuedConfigs> loaded(String key) async {
      final store = InMemorySecureStore();
      await store.save(<String, Object?>{
        'Share/issued': <String, Object?>{
          key: <String, Object?>{
            'container': 'amnezia-awg-alt',
            'awg': <String, Object?>{'port': '55425'},
          },
        },
      });
      return (await IssuedConfigsRepository(store).load()
              as Success<IssuedConfigs>)
          .value;
    }

    test(
      'from the second entrance an older client named are its own',
      () async {
        final issued = await loaded('server/amnezia-awg-alt/client');

        const access = IssuedAccess(
          serverId: 'server',
          containerName: 'verqis-awg-alt',
          clientId: 'client',
        );
        expect(issued.holds(access), isTrue);
        expect(issued[access]?.container, DockerContainer.awgAlt);
        expect(issued.accessesOf('server', 'verqis-awg-alt'), hasLength(1));
      },
    );

    test('from another container keep their key', () async {
      final issued = await loaded('server/amnezia-awg2/client');

      expect(issued.accessesOf('server', 'amnezia-awg2'), hasLength(1));
    });
  });
}
