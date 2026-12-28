import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/vpn_link.dart';
import 'package:verqis_client/data/premium/gateway_transport.dart';
import 'package:verqis_client/data/premium/premium_gateway.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/premium_account.dart';
import 'package:verqis_client/domain/server/server.dart';

import 'fake_gateway_transport.dart';

T? _valueOf<T>(Result<T> result) => switch (result) {
  Success(:final value) => value,
  Failure() => null,
};

PremiumFailureReason? _reasonOf<T>(Result<T> result) => switch (result) {
  Failure(failure: PremiumFailure(:final reason)) => reason,
  _ => null,
};

String? _clientKeyOf(Server server) =>
    switch (server.containers.single.protocolConfig) {
      AwgProtocolConfig(:final clientConfig?) => clientConfig.clientPrivateKey,
      _ => null,
    };

void main() {
  late FakeGatewayTransport transport;
  late PremiumGateway gateway;

  setUp(() {
    transport = FakeGatewayTransport();
    gateway = PremiumGateway(
      transport,
      os: 'windows',
      language: () => 'ru',
      version: '2026.10.12',
    );
  });

  group('PremiumKey', () {
    test('reads the authorisation and service of a gateway key', () {
      final key = PremiumKey.read(premiumKey);

      expect(key?.authorisation, {'api_key': 'subscription'});
      expect(key?.serviceType, 'amnezia-premium');
      expect(key?.userCountry, 'RU');
    });

    test('a legacy key or a server config is not one', () {
      final legacy = encodeVpnLink(
        utf8.encode(
          jsonEncode({
            'config_version': 1,
            'auth_data': {'api_key': 'old'},
            'api_config': {'service_type': 'amnezia-premium'},
          }),
        ),
      );

      expect(PremiumKey.read(legacy), isNull);
      expect(PremiumKey.read('vpn://not-a-key'), isNull);
    });
  });

  group('PremiumGateway', () {
    test('names itself and this installation honestly', () async {
      transport.answerAccount();

      await gateway.account(premiumKey, installationId);

      final request = transport.sent.single.request;
      expect(request['cli_name'], 'Verqis');
      expect(request['app_version'], '2026.10.12');
      expect(request['cli_version'], '2026.10.12');
      expect(request['installation_uuid'], installationId);
      expect(request['os_version'], 'windows');
      expect(request['app_language'], 'ru');
      expect(request['distribution'], 'github');
      expect(request['service_type'], 'amnezia-premium');
      expect(request['user_country_code'], 'RU');
      expect(request['auth_data'], {'api_key': 'subscription'});
    });

    test('reads devices, support and renewal out of the account', () async {
      transport.answerAccount();

      final account = _valueOf(
        await gateway.account(premiumKey, installationId),
      );

      expect(account?.plan, 'Premium');
      expect(account?.renewable, isTrue);
      expect(account?.support.telegram, '@amnezia_support');
      expect(account?.countries.last.code, 'de-fra');
      expect(account?.countries.last.flagCode, 'de');
      expect(account?.devices.single.os, 'android');
      expect(
        account?.devices.single.installation,
        '6e1d4c2b-0000-4000-8000-000000000001',
      );
    });

    test('an AmneziaWG issue gets this device its own key put in', () async {
      transport.answerJson('v1/config', awgIssueAnswer());

      final issued = _valueOf(
        await gateway.issue(
          premiumKey,
          installationId,
          country: 'nl',
          protocol: PremiumProtocol.awg,
        ),
      );

      final request = transport.sent.single.request;
      expect(request['service_protocol'], 'awg');
      expect(request['server_country_code'], 'nl');
      expect(base64.decode('${request['public_key']}'), hasLength(32));
      expect(issued?.server.containers.single.containerName, 'amnezia-awg');
      expect(
        _clientKeyOf(issued!.server),
        allOf(isNotNull, isNot(contains(r'$WIREGUARD'))),
      );
      expect(issued.accessExpiresAt, DateTime.utc(2027));
    });

    test('a VLESS issue sends a client id, not a key', () async {
      transport.answerJson('v1/config', vlessIssueAnswer());

      final issued = _valueOf(
        await gateway.issue(
          premiumKey,
          installationId,
          country: 'nl',
          protocol: PremiumProtocol.vless,
        ),
      );

      expect(
        transport.sent.single.request['public_key'],
        matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-')),
      );
      expect(issued?.server.containers.single.containerName, 'amnezia-xray');
    });

    test('an answer of another protocol than asked is refused', () async {
      transport.answerJson('v1/config', vlessIssueAnswer());

      final result = await gateway.issue(
        premiumKey,
        installationId,
        country: 'nl',
        protocol: PremiumProtocol.awg,
      );

      expect(_reasonOf(result), PremiumFailureReason.unavailable);
    });

    test('an issue lost after it left is not repeated', () async {
      transport.answer('v1/config', const GatewayUnreached(sent: true));

      final result = await gateway.issue(
        premiumKey,
        installationId,
        country: 'nl',
        protocol: PremiumProtocol.awg,
      );

      expect(_reasonOf(result), PremiumFailureReason.outcomeUnknown);
      expect(transport.pathsSent(), ['v1/config']);
    });

    test('an issue on the way to a connection says so; a re-issue may go '
        'again', () async {
      transport.answerJson('v1/config', vlessIssueAnswer());

      await gateway.issue(
        premiumKey,
        installationId,
        country: 'nl',
        protocol: PremiumProtocol.vless,
        again: true,
        connecting: true,
      );

      final sent = transport.sent.single;
      expect(sent.request['is_connect_event'], isTrue);
      expect(sent.again, isTrue);
    });

    test(
      'an answer not sealed to the request is never the gateway word',
      () async {
        transport
          ..answer(
            'v1/revoke_config',
            const GatewayAnswered(status: 200, body: {}, sealed: false),
          )
          ..answer(
            'v1/account_info',
            const GatewayAnswered(status: 404, body: {}, sealed: false),
          )
          ..answer(
            'v1/config',
            const GatewayAnswered(status: 200, body: {}, sealed: false),
          );

        final revoked = await gateway.revoke(
          premiumKey,
          installationId,
          country: 'nl',
        );
        final read = await gateway.account(premiumKey, installationId);
        final issued = await gateway.issue(
          premiumKey,
          installationId,
          country: 'nl',
          protocol: PremiumProtocol.awg,
        );

        expect(_reasonOf(revoked), PremiumFailureReason.unreached);
        expect(_reasonOf(read), PremiumFailureReason.unreached);
        expect(_reasonOf(issued), PremiumFailureReason.outcomeUnknown);
      },
    );

    test('nowhere answering is told apart from a strange answer', () async {
      transport.answer('v1/account_info', const GatewayUnreached(sent: false));
      expect(
        _reasonOf(await gateway.account(premiumKey, installationId)),
        PremiumFailureReason.unreached,
      );

      transport.answer(
        'v1/account_info',
        const GatewayAnswered(status: 500, body: {}),
      );
      expect(
        _reasonOf(await gateway.account(premiumKey, installationId)),
        PremiumFailureReason.unavailable,
      );
    });

    test('a read may go round the routes again, under one request', () async {
      transport
        ..answer('v1/account_info', const GatewayUnreached(sent: false))
        ..answerAccount();

      final account = await gateway.account(premiumKey, installationId);

      expect(_valueOf(account)?.plan, 'Premium');
      expect(transport.sent.single.again, isTrue);
    });

    test('the gateway\'s refusals keep their meaning', () async {
      Future<PremiumFailureReason?> refusedWith(
        int status, [
        Map<String, Object?> body = const {},
      ]) async {
        transport.answer(
          'v1/config',
          GatewayAnswered(status: status, body: body),
        );
        return _reasonOf(
          await gateway.issue(
            premiumKey,
            installationId,
            country: 'nl',
            protocol: PremiumProtocol.vless,
          ),
        );
      }

      expect(await refusedWith(409), PremiumFailureReason.forbidden);
      expect(await refusedWith(402), PremiumFailureReason.inactive);
      expect(
        await refusedWith(402, {'captcha_id': 'x'}),
        PremiumFailureReason.rateLimited,
      );
      expect(await refusedWith(429), PremiumFailureReason.rateLimited);
      expect(
        await refusedWith(501, {
          'message': 'client version update is required',
        }),
        PremiumFailureReason.updateRequired,
      );
      expect(await refusedWith(404), PremiumFailureReason.keyRejected);
      expect(await refusedWith(500), PremiumFailureReason.outcomeUnknown);
    });

    test('revoking what is gone already is done, for any device', () async {
      final result = await gateway.revoke(
        premiumKey,
        installationId,
        country: 'fi',
        device: '6e1d4c2b-0000-4000-8000-000000000001',
      );

      expect(result, isA<Success<void>>());
      expect(
        transport.sent.single.request['installation_uuid'],
        '6e1d4c2b-0000-4000-8000-000000000001',
      );
    });

    test('only an https renewal link is taken', () async {
      transport
        ..answerJson('v1/renewal_link', {
          'renewal_url': 'https://pay.example.org/r',
        })
        ..answerJson('v1/renewal_link', {
          'renewal_url': 'http://pay.example.org/r',
        });

      expect(
        _valueOf(
          await gateway.renewalLink(
            premiumKey,
            installationId,
            PremiumStanding.endsSoon,
          ),
        ),
        Uri.parse('https://pay.example.org/r'),
      );
      expect(
        transport.sent.single.request['subscription_status'],
        'expire_soon',
      );
      expect(
        _reasonOf(
          await gateway.renewalLink(
            premiumKey,
            installationId,
            PremiumStanding.active,
          ),
        ),
        PremiumFailureReason.unavailable,
      );
    });

    test('a router file gets its key and loses the subscription', () async {
      transport.answerJson('v1/native_config', routerFileAnswer());

      final file = _valueOf(
        await gateway.routerFile(premiumKey, installationId, country: 'nl'),
      );

      final request = transport.sent.single.request;
      expect(request['service_protocol'], 'awg');
      expect(base64.decode('${request['public_key']}'), hasLength(32));
      expect(file, contains('[Interface]'));
      expect(file, isNot(contains(r'$WIREGUARD')));
      expect(file, isNot(contains('vpn://')));
    });

    test('a router file without the key marker is refused', () async {
      transport.answerJson('v1/native_config', {
        'config': '[Interface]\nPrivateKey = someone-else\n',
      });

      final result = await gateway.routerFile(
        premiumKey,
        installationId,
        country: 'nl',
      );

      expect(_reasonOf(result), PremiumFailureReason.unavailable);
    });

    test('a router file lost after it left is not repeated', () async {
      transport.answer('v1/native_config', const GatewayUnreached(sent: true));

      final result = await gateway.routerFile(
        premiumKey,
        installationId,
        country: 'nl',
      );

      expect(_reasonOf(result), PremiumFailureReason.outcomeUnknown);
      expect(transport.pathsSent(), ['v1/native_config']);
    });

    test('revoking a router file that is gone is done', () async {
      final result = await gateway.revokeRouterFile(
        premiumKey,
        installationId,
        country: 'nl',
      );

      expect(result, isA<Success<void>>());
      expect(transport.sent.single.path, 'v1/revoke_native_config');
      expect(transport.sent.single.request['service_protocol'], 'awg');
    });

    test('a key that is no subscription never reaches the gateway', () async {
      final result = await gateway.account('vpn://nothing', installationId);

      expect(_reasonOf(result), PremiumFailureReason.keyRejected);
      expect(transport.sent, isEmpty);
    });
  });
}
