import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/premium/gateway_envelope.dart';
import 'package:verqis_client/data/premium/gateway_mirrors.dart';
import 'package:verqis_client/data/premium/gateway_transport.dart';

import 'fake_gateway_transport.dart';

final Uri _mirrorA = Uri.parse('https://a.example/');
final Uri _mirrorB = Uri.parse('https://b.example/');

final class _Mirrors implements GatewayMirrors {
  _Mirrors(this.list, {this.remembered});

  final List<Uri> list;
  Uri? remembered;
  ({String? service, String? country})? askedFor;

  @override
  Future<List<Uri>> candidates({String? service, String? country}) async {
    askedFor = (service: service, country: country);
    return list;
  }

  @override
  Future<Uri?> preferred() async => remembered;

  @override
  Future<void> prefer(Uri address) async => remembered = address;

  @override
  Future<void> forget(Uri address) async {
    if (remembered == address) remembered = null;
  }
}

/// Never answers what it is told to stall on, as a slow disk or network.
final class _Stalled implements GatewayMirrors {
  _Stalled({this.lookup = false, this.keeping = false});

  final bool lookup;
  final bool keeping;

  @override
  Future<List<Uri>> candidates({String? service, String? country}) =>
      lookup ? Completer<List<Uri>>().future : Future.value(const []);

  @override
  Future<Uri?> preferred() async => null;

  @override
  Future<void> prefer(Uri address) =>
      keeping ? Completer<void>().future : Future.value();

  @override
  Future<void> forget(Uri address) async {}
}

/// Answers by the address asked, and records every request.
final class _Network {
  _Network(this.answers);

  final Map<String, GatewayResponse> answers;
  final List<({Uri url, GatewaySeal seal, String id})> asked = [];

  Future<GatewayResponse> exchange(
    Uri url,
    GatewaySeal seal,
    String requestId,
    Duration within,
  ) async {
    asked.add((url: url, seal: seal, id: requestId));
    return answers[url.host] ?? const GatewayUnreached(sent: false);
  }

  List<String> get hosts => [for (final request in asked) request.url.host];
}

const GatewayAnswered _done = GatewayAnswered(status: 200, body: {});

void main() {
  group('RoutedGatewayTransport', () {
    test('the gateway answering directly asks no mirror', () async {
      final network = _Network({gatewayAddress.host: _done});
      final mirrors = _Mirrors([_mirrorA]);
      final transport = RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: network.exchange,
        mirrors: mirrors,
      );

      final response = await transport.post('v1/account_info', {});

      expect(response, _done);
      expect(network.hosts, [gatewayAddress.host]);
      expect(mirrors.askedFor, isNull);
    });

    test('a gateway cut off is reached through a mirror, with the same '
        'request under the same id', () async {
      final network = _Network({
        gatewayAddress.host: const GatewayUnreached(sent: true),
        _mirrorB.host: _done,
      });
      final mirrors = _Mirrors([_mirrorA, _mirrorB]);
      final transport = RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: network.exchange,
        mirrors: mirrors,
      );

      final response = await transport.post('v1/config', {
        'service_type': 'amnezia-premium',
        'user_country_code': 'RU',
      });

      expect(response, _done);
      expect(network.hosts, [
        gatewayAddress.host,
        _mirrorA.host,
        _mirrorB.host,
      ]);
      expect(network.asked.last.url, Uri.parse('https://b.example/v1/config'));
      expect(network.asked.map((request) => request.id).toSet(), hasLength(1));
      expect(
        network.asked.map((request) => request.seal).toSet(),
        hasLength(1),
      );
      expect(mirrors.askedFor, (service: 'amnezia-premium', country: 'RU'));
      expect(mirrors.remembered, _mirrorB);
    });

    test(
      'the route that answered last goes first, also after a restart',
      () async {
        final network = _Network({
          gatewayAddress.host: const GatewayUnreached(sent: true),
          _mirrorB.host: _done,
        });
        final mirrors = _Mirrors([_mirrorA, _mirrorB], remembered: _mirrorB);

        await RoutedGatewayTransport(
          identity: testGatewayIdentity,
          exchange: network.exchange,
          mirrors: mirrors,
        ).post('v1/account_info', {});

        expect(network.hosts, [_mirrorB.host]);
      },
    );

    test('an answer not sealed to the request does not end the walk', () async {
      final network = _Network({
        gatewayAddress.host: const GatewayAnswered(
          status: 403,
          body: {},
          sealed: false,
        ),
        _mirrorA.host: _done,
      });

      final response = await RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: network.exchange,
        mirrors: _Mirrors([_mirrorA]),
      ).post('v1/account_info', {});

      expect(response, _done);
    });

    test('the gateway refusing, sealed, is its word and not a block', () async {
      const refused = GatewayAnswered(status: 402, body: {});
      final network = _Network({gatewayAddress.host: refused});
      final mirrors = _Mirrors([_mirrorA]);

      final response = await RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: network.exchange,
        mirrors: mirrors,
      ).post('v1/account_info', {});

      expect(response, refused);
      expect(mirrors.askedFor, isNull);
    });

    test('nowhere answering says whether the request ever left', () async {
      final sentNowhere = await RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: _Network({}).exchange,
        mirrors: _Mirrors([_mirrorA]),
      ).post('v1/config', {});
      final sentOnce = await RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: _Network({_mirrorA.host: const GatewayUnreached(sent: true)})
            .exchange,
        mirrors: _Mirrors([_mirrorA]),
      ).post('v1/config', {});

      expect(
        sentNowhere,
        isA<GatewayUnreached>().having((r) => r.sent, 'sent', false),
      );
      expect(
        sentOnce,
        isA<GatewayUnreached>().having((r) => r.sent, 'sent', true),
      );
    });

    test('an unsealed answer is returned when nothing better came', () async {
      const html = GatewayAnswered(status: 403, body: {}, sealed: false);
      final response = await RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: _Network({gatewayAddress.host: html}).exchange,
        mirrors: _Mirrors([_mirrorA]),
      ).post('v1/account_info', {});

      expect(response, html);
    });

    test('mirrors stop being tried once the deadline has passed', () async {
      var now = Duration.zero;
      final network = _Network({});
      final transport = RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: (url, seal, id, within) {
          now += const Duration(seconds: 60);
          return network.exchange(url, seal, id, within);
        },
        mirrors: _Mirrors([_mirrorA, _mirrorB]),
        clock: () => now,
      );

      await transport.post('v1/account_info', {});

      expect(network.hosts, [gatewayAddress.host, _mirrorA.host]);
    });

    test('each try is given only what is left of the deadline', () async {
      var now = Duration.zero;
      final given = <Duration>[];
      final transport = RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: (url, seal, id, within) async {
          given.add(within);
          now += const Duration(seconds: 50);
          return const GatewayUnreached(sent: false);
        },
        mirrors: _Mirrors([_mirrorA, _mirrorB], remembered: _mirrorB),
        clock: () => now,
      );

      await transport.post('v1/account_info', {}, again: true);

      expect(given, [const Duration(seconds: 90), const Duration(seconds: 40)]);
    });

    test('a slow lookup of the mirrors waits only what is left', () async {
      var now = Duration.zero;
      final transport = RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: (url, seal, id, within) async {
          now += const Duration(seconds: 89, milliseconds: 950);
          return const GatewayUnreached(sent: true);
        },
        mirrors: _Stalled(lookup: true),
        clock: () => now,
      );

      final response = await transport
          .post('v1/account_info', {})
          .timeout(const Duration(seconds: 10));

      expect(response, isA<GatewayUnreached>());
    });

    test('an answer is not held back by keeping its route', () async {
      final transport = RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: _Network({gatewayAddress.host: _done}).exchange,
        mirrors: _Stalled(keeping: true),
      );

      final response = await transport
          .post('v1/account_info', {})
          .timeout(const Duration(seconds: 10));

      expect(response, _done);
    });

    test('a remembered route that let a request down is forgotten', () async {
      final network = _Network({gatewayAddress.host: _done});
      final mirrors = _Mirrors([_mirrorA], remembered: _mirrorB);
      final transport = RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: network.exchange,
        mirrors: mirrors,
      );

      await transport.post('v1/account_info', {});
      await transport.post('v1/account_info', {});

      expect(network.hosts, [
        _mirrorB.host,
        gatewayAddress.host,
        gatewayAddress.host,
      ]);
      expect(mirrors.remembered, gatewayAddress);
    });

    test('a route that answered nothing is not remembered either', () async {
      final mirrors = _Mirrors([], remembered: _mirrorB);

      await RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: _Network({}).exchange,
        mirrors: mirrors,
      ).post('v1/account_info', {});

      expect(mirrors.remembered, isNull);
    });

    test('two first requests both go where it was answered last', () async {
      final network = _Network({_mirrorB.host: _done});
      final transport = RoutedGatewayTransport(
        identity: testGatewayIdentity,
        exchange: network.exchange,
        mirrors: _Mirrors([], remembered: _mirrorB),
      );

      await Future.wait([
        transport.post('v1/account_info', {}),
        transport.post('v1/renewal_link', {}),
      ]);

      expect(network.hosts, [_mirrorB.host, _mirrorB.host]);
    });

    test(
      'a request that may arrive twice walks again under the same id',
      () async {
        final ids = <String>[];
        final transport = RoutedGatewayTransport(
          identity: testGatewayIdentity,
          exchange: (url, seal, id, within) async {
            ids.add(id);
            return ids.length == 3
                ? _done
                : const GatewayUnreached(sent: false);
          },
          mirrors: _Mirrors([_mirrorA]),
        );

        final response = await transport.post('v1/config', {}, again: true);

        expect(response, _done);
        expect(ids, hasLength(3));
        expect(ids.toSet(), hasLength(1));
      },
    );
  });
}
