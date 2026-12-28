import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/traffic/telegram_check.dart';
import 'package:verqis_client/domain/traffic/telegram_endpoints.dart';
import 'package:verqis_client/domain/traffic/telegram_relay.dart';

import '../desktop/fake_service.dart';

// Skipped when the client is cloned without the service beside it.
const _fixtures = '../verqis-service/internal/rpc/testdata';
final Object _noService = Directory(_fixtures).existsSync()
    ? false
    : 'no service beside this repository';

Object? _fixture(String name) =>
    jsonDecode(File('$_fixtures/$name').readAsStringSync());

void main() {
  group('the answer of a check', () {
    test('names the endpoint that carried a datacenter', () {
      final outcome = decodeTelegramCheck(_fixture('telegram_check.json'));

      final reach = outcome.datacenters.single;
      expect(reach.datacenter, 2);
      expect(reach.endpoint, 'kws2.example.com');
      expect(reach.kind, TelegramEndpointKind.fronting);
      expect(reach.elapsed, const Duration(milliseconds: 182));
      expect(reach.failure, isNull);
      expect(outcome.held, isTrue);
    }, skip: _noService);

    test('says why a datacenter was not reached', () {
      final outcome = decodeTelegramCheck(
        _fixture('telegram_check_unreached.json'),
      );

      final reach = outcome.datacenters.single;
      expect(reach.datacenter, 4);
      expect(reach.failure, TelegramReachFailure.silent);
      expect(reach.endpoint, isNull);
      expect(outcome.held, isFalse);
    }, skip: _noService);

    test('reads the bare list the Android router answers', () {
      final outcome = decodeTelegramCheck(
        jsonDecode(
          '[{"dc":1,"endpoint":"kws1.web.telegram.org","kind":"direct",'
          '"millis":40},{"dc":3,"failure":"unfinished"},'
          '{"dc":5,"failure":"unreached"}]',
        ),
      );

      expect(outcome.datacenters.map((reach) => reach.kind), [
        TelegramEndpointKind.direct,
        null,
        null,
      ]);
      expect(outcome.datacenters[1].failure, TelegramReachFailure.unfinished);
      expect(outcome.datacenters.last.failure, TelegramReachFailure.unreached);
    });
  });

  test('the port reads as the service holds it', () {
    final status = decodeTelegramRelayStatus(_fixture('telegram_relay.json'));

    expect(status.state, TelegramRelayState.listening);
    expect(status.port, 1443);
    expect(status.held, isTrue);
  }, skip: _noService);

  test('the service is asked with the endpoints shown', () async {
    final service = FakeService();
    final client = ServiceClient(service.connect);
    addTearDown(client.dispose);
    service.telegramCheck = <String, Object?>{
      'datacenters': <Object?>[
        <String, Object?>{'dc': 3, 'failure': 'unreached'},
      ],
    };

    final result = await ServiceTelegramCheck(client).check(
      const TelegramEndpoints(
        fronting: ['own.example'],
        workers: ['relay.someone.workers.dev'],
      ),
    );

    expect(
      result,
      isA<Success<TelegramCheckOutcome>>().having(
        (success) => success.value.datacenters.single.datacenter,
        'datacenter',
        3,
      ),
    );
    final asked = service.requests.lastWhere(
      (request) => request['method'] == ServiceProtocol.methodTelegramCheck,
    );
    expect(asked['params'], <String, Object?>{
      'fronting': ['own.example'],
      'workers': ['relay.someone.workers.dev'],
      'community': <Object?>[],
    });
  });

  test('the link Telegram takes carries the port and its credentials', () {
    expect(
      telegramSocksLink(
        host: '127.0.0.1',
        port: '11443',
        user: 'telegram',
        password: 'secret',
      ).toString(),
      'tg://socks?server=127.0.0.1&port=11443&user=telegram&pass=secret',
    );
  });
}
