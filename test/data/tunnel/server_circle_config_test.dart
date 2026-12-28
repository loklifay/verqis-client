import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/tunnel/server_circle_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/subscription.dart';

import '../config/config_fixtures.dart';

Server _server(String id, {bool hidden = false}) =>
    decodeServer(id: id, json: amneziaServerJson()).copyWith(hidden: hidden);

const Result<Map<String, Object?>> _built = Result.success(<String, Object?>{
  'sessionServerId': 'a',
});

Result<Map<String, Object?>> _configOf(Server server) =>
    Result.success(<String, Object?>{'sessionServerId': server.id});

List<String> _stops(Result<Map<String, Object?>> result) => switch (result) {
  Success(:final value) => [
    for (final entry
        in value[ConfigKeys.serverCircle] as List<Object?>? ?? const [])
      ((entry! as Map<String, Object?>)['config']!
              as Map<String, Object?>)['sessionServerId']!
          as String,
  ],
  Failure() => const [],
};

Result<Map<String, Object?>> _circle(
  ServerCatalog catalog,
  List<Server> servers, {
  Result<Map<String, Object?>> Function(Server server) configOf = _configOf,
}) => withServerCircle(
  _built,
  activeId: 'a',
  catalog: catalog,
  servers: {for (final server in servers) server.id: server},
  configOf: configOf,
);

void main() {
  group('withServerCircle', () {
    test('steps through the group in the order shown, pinned first, from the '
        'server after the active one round to it', () {
      final catalog = ServerCatalog([
        const ServerEntry('x'),
        const GroupEntry(
          ServerGroup(
            id: 'g',
            name: 'Group',
            serverIds: ['b', 'a', 'c', 'd'],
            pinned: {'d'},
          ),
        ),
      ]);

      expect(
        _stops(
          _circle(catalog, ['a', 'b', 'c', 'd', 'x'].map(_server).toList()),
        ),
        ['c', 'd', 'b', 'a'],
      );
    });

    test('a server outside groups steps through the others outside groups', () {
      final catalog = ServerCatalog([
        const ServerEntry('a'),
        const GroupEntry(
          ServerGroup(id: 'g', name: 'Group', serverIds: ['g1']),
        ),
        const ServerEntry('b'),
      ]);

      expect(_stops(_circle(catalog, ['a', 'b', 'g1'].map(_server).toList())), [
        'b',
        'a',
      ]);
    });

    test('leaves out servers hidden from the picker and servers that cannot '
        'be raised', () {
      final catalog = ServerCatalog([
        const GroupEntry(
          ServerGroup(id: 'g', name: 'Group', serverIds: ['a', 'b', 'c', 'd']),
        ),
      ]);

      expect(
        _stops(
          _circle(
            catalog,
            [
              _server('a'),
              _server('b', hidden: true),
              _server('c'),
              _server('d'),
            ],
            configOf: (server) => server.id == 'd'
                ? const Result.failure(
                    StorageFailure(StorageFailureReason.unreadable),
                  )
                : _configOf(server),
          ),
        ),
        ['c', 'a'],
      );
    });

    test('carries no circle for a lone server or a Premium group', () {
      final lone = ServerCatalog([
        const GroupEntry(ServerGroup(id: 'g', name: 'Group', serverIds: ['a'])),
        const ServerEntry('b'),
      ]);
      final premium = ServerCatalog([
        const GroupEntry(
          ServerGroup(
            id: 'p',
            name: 'Premium',
            serverIds: ['a', 'b'],
            source: PremiumSource(),
          ),
        ),
      ]);
      final servers = ['a', 'b'].map(_server).toList();

      expect(_circle(lone, servers), _built);
      expect(_circle(premium, servers), _built);
    });

    test('drops the far end of a circle past its budget', () {
      final ids = [for (var index = 0; index < 40; index++) 's$index'];
      final catalog = ServerCatalog([
        GroupEntry(
          ServerGroup(id: 'g', name: 'Group', serverIds: ['a', ...ids]),
        ),
      ]);
      final padding = 'x' * (serverCircleBudgetChars ~/ 10);

      final stops = _stops(
        _circle(
          catalog,
          [_server('a'), ...ids.map(_server)],
          configOf: (server) => Result.success(<String, Object?>{
            'sessionServerId': server.id,
            'padding': padding,
          }),
        ),
      );

      expect(stops, hasLength(9));
      expect(stops.first, 's0');
    });
  });
}
