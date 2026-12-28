import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/geo/country_names.dart';
import 'package:verqis_client/features/servers/server_shelves.dart';

const CountryNames _names = CountryNames(
  names: {},
  english: {},
  subregions: {'fi': '154', 'de': '155', 'pl': '151', 'jp': '030'},
  regions: {
    '150': ['154', '155', '151', '039'],
    '142': ['030'],
  },
);

ServerPlace _at(String? country, {bool favorite = false}) =>
    ServerPlace.of(country, _names, favorite: favorite, allowlist: false);

void main() {
  final finland = _at('fi', favorite: true);
  final germany = _at('de');
  final poland = _at('pl');
  final japan = _at('jp');
  const allowlist = ServerPlace(allowlist: true);
  final nowhere = _at(null);
  final places = [finland, germany, poland, japan, allowlist, nowhere];

  group('the chips of a group', () {
    test('count every shelf that holds a server, all of them first', () {
      expect(shelvesOf(places), [
        (shelf: const EveryServer(), count: 6),
        (shelf: const FavoriteServers(), count: 1),
        (shelf: const AllowlistServers(), count: 1),
        (shelf: const RegionServers('150'), count: 3),
        (shelf: const RegionServers('142'), count: 1),
        (shelf: const UnplacedServers(), count: 1),
      ]);
    });

    test('are left out when nothing would split the list', () {
      expect(shelvesOf([germany, poland]), isEmpty);
    });

    test('split a chosen continent into the subregions it holds', () {
      expect(subshelvesOf(const RegionServers('150', '155'), places, _names), [
        (shelf: const RegionServers('150', '154'), count: 1),
        (shelf: const RegionServers('150', '155'), count: 1),
        (shelf: const RegionServers('150', '151'), count: 1),
      ]);
      expect(subshelvesOf(const RegionServers('142'), places, _names), isEmpty);
      expect(subshelvesOf(const EveryServer(), places, _names), isEmpty);
    });

    test('keep the allowlist entrance off every continent', () {
      final greenland = ServerPlace.of(
        'gl',
        const CountryNames(
          names: {},
          english: {},
          subregions: {'gl': '021'},
          regions: {
            '019': ['021'],
          },
        ),
        favorite: false,
        allowlist: true,
      );

      expect(greenland.continent, isNull);
      expect(const UnplacedServers().holds(greenland), isFalse);
      expect(const AllowlistServers().holds(greenland), isTrue);
    });
  });

  group('the sections sorted by region', () {
    final named = {
      'finland': finland,
      'germany': germany,
      'poland': poland,
      'japan': japan,
      'allowlist': allowlist,
      'nowhere': nowhere,
    };
    List<(ServerShelf?, String)> sections(ServerShelf chosen) => [
      for (final (:shelf, :items) in sectionsOf(
        [
          for (final MapEntry(:key, :value) in named.entries)
            if (chosen.holds(value)) key,
        ],
        (name) => named[name] ?? const ServerPlace(),
        chosen,
        _names,
      ))
        (shelf, items.join(' ')),
    ];

    test('put the favourites and the allowlist above the continents', () {
      expect(sections(const EveryServer()), [
        (const FavoriteServers(), 'finland'),
        (const AllowlistServers(), 'allowlist'),
        (const RegionServers('150'), 'germany poland'),
        (const RegionServers('142'), 'japan'),
        (const UnplacedServers(), 'nowhere'),
      ]);
    });

    test('go one level down under a continent and stop at a subregion', () {
      expect(sections(const RegionServers('150')), [
        (const RegionServers('150', '154'), 'finland'),
        (const RegionServers('150', '155'), 'germany'),
        (const RegionServers('150', '151'), 'poland'),
      ]);
      expect(sections(const RegionServers('150', '155')), [(null, 'germany')]);
    });
  });
}
