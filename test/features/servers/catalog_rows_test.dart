import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/features/servers/catalog_rows.dart';

Server _server(String id) =>
    Server(id: id, name: id, hostName: '203.0.113.1', containers: const []);

List<String> _shown(List<CatalogRow> rows) => [
  for (final row in rows)
    switch (row) {
      CatalogServerRow(:final server, :final inGroup) =>
        inGroup ? '- ${server.id}' : server.id,
      CatalogGroupRow(:final group) => '[${group.id}]',
      CatalogShelvesRow() => '#',
    },
];

void main() {
  group('an order asked for', () {
    final servers = [for (final id in 'dcbahgfe'.split('')) _server(id)];
    final catalog = ServerCatalog([
      const ServerEntry('d'),
      const GroupEntry(
        ServerGroup(
          id: 'folder',
          name: 'Folder',
          serverIds: ['h', 'g', 'f', 'e'],
          pinned: {'g'},
        ),
      ),
      const ServerEntry('c'),
      const ServerEntry('b'),
      const ServerEntry('a'),
    ]);
    List<Server> alphabet(List<Server> servers) =>
        [...servers]..sort((left, right) => left.id.compareTo(right.id));

    test('moves servers among their own places and leaves the folder', () {
      expect(_shown(catalogRows(catalog, servers, expanded: const {})), [
        'd', '[folder]', 'c', 'b', 'a', //
      ]);
      expect(
        _shown(
          catalogRows(catalog, servers, expanded: const {}, order: alphabet),
        ),
        ['a', '[folder]', 'b', 'c', 'd'],
      );
    });

    test('keeps the favourites of a folder over the rest', () {
      expect(
        _shown(
          catalogRows(
            catalog,
            servers,
            expanded: const {'folder'},
            order: alphabet,
          ),
        ),
        ['a', '[folder]', '- g', '- e', '- f', '- h', 'b', 'c', 'd'],
      );
    });

    test('passes over a server the list does not offer', () {
      expect(
        _shown(
          catalogRows(
            catalog,
            servers,
            expanded: const {},
            order: alphabet,
            offered: (server) => server.id != 'c',
          ),
        ),
        ['a', '[folder]', 'b', 'd'],
      );
    });
  });
}
