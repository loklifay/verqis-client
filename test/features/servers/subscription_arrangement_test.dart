import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/geo/country_names.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/server/subscription_view.dart';
import 'package:verqis_client/features/servers/server_shelves.dart';
import 'package:verqis_client/features/servers/subscription_arrangement.dart';

Server _server(String id, String name, {String? country}) => Server(
  id: id,
  name: name,
  hostName: '203.0.113.1',
  containers: const [],
  icon: country == null ? null : FlagIcon(country),
);

void main() {
  group('a shown name', () {
    test('loses the flag alone by default', () {
      expect(
        shownName('🇳🇱 ⚡ ⭐ Нидерланды', NameEmoji.flag),
        '⚡ ⭐ Нидерланды',
      );
    });

    test('loses every emoji before the first letter when asked', () {
      expect(shownName('🇳🇱 ⚡ ⭐ Нидерланды', NameEmoji.all), 'Нидерланды');
      expect(shownName('🎮 LTE Авто', NameEmoji.all), 'LTE Авто');
    });

    test('keeps what is nothing but emoji, and everything when kept', () {
      expect(shownName('🇳🇱', NameEmoji.flag), '🇳🇱');
      expect(shownName('🇳🇱 Amsterdam', NameEmoji.keep), '🇳🇱 Amsterdam');
    });
  });

  group('the servers of a subscription', () {
    final fast = _server('fast', '🇳🇱 Fast', country: 'nl');
    final slow = _server('slow', '🇩🇪 Slow', country: 'de');
    final silent = _server('silent', '🇩🇪 Alpha', country: 'de');
    final fresh = _server('fresh', 'Beta');
    final members = [silent, slow, fresh, fast];
    final facts = <String, ServerFacts>{
      'fast': (
        ping: const ProbeAnswered(Duration(milliseconds: 30)),
        protocol: 'VLESS · REALITY',
        country: 'nl',
        place: const ServerPlace(continent: '150', subregion: '155'),
      ),
      'slow': (
        ping: const ProbeAnswered(Duration(milliseconds: 300)),
        protocol: 'VLESS · gRPC',
        country: 'de',
        place: const ServerPlace(continent: '150', subregion: '155'),
      ),
      'silent': (
        ping: const ProbeSilence(),
        protocol: 'Hysteria2',
        country: 'de',
        place: const ServerPlace(continent: '150', subregion: '155'),
      ),
      'fresh': (
        ping: null,
        protocol: 'VLESS · gRPC',
        country: null,
        place: const ServerPlace(),
      ),
    };
    const names = CountryNames(
      names: {},
      english: {},
      subregions: {},
      regions: {
        '150': ['154', '155'],
      },
    );
    List<String> arranged(SubscriptionView view) => [
      for (final server in arrangeSubscription(
        members,
        view,
        (server) =>
            facts[server.id] ??
            (
              ping: null,
              protocol: '',
              country: null,
              place: const ServerPlace(),
            ),
        names: names,
      ))
        server.id,
    ];

    test('come as the provider listed them by default', () {
      expect(arranged(SubscriptionView.standard), [
        'silent',
        'slow',
        'fresh',
        'fast',
      ]);
    });

    test('by ping put answers first, then the unmeasured, then silence', () {
      expect(arranged(const SubscriptionView(sort: SubscriptionSort.ping)), [
        'fast',
        'slow',
        'fresh',
        'silent',
      ]);
    });

    test('by name read the name as shown', () {
      expect(arranged(const SubscriptionView(sort: SubscriptionSort.name)), [
        'silent',
        'fresh',
        'fast',
        'slow',
      ]);
    });

    test('by name keep the provider\'s order among equals', () {
      final alike = [
        _server('second', '🇩🇪 Node', country: 'de'),
        _server('first', '🇳🇱 node', country: 'nl'),
        _server('other', 'Alpha'),
      ];

      expect(
        arrangeSubscription(
          alike,
          const SubscriptionView(sort: SubscriptionSort.name),
          (server) => (
            ping: null,
            protocol: '',
            country: server.country,
            place: const ServerPlace(),
          ),
          names: names,
        ).map((server) => server.id),
        ['other', 'second', 'first'],
      );
    });

    test('by country group the flags and leave the flagless last', () {
      expect(arranged(const SubscriptionView(sort: SubscriptionSort.country)), [
        'slow',
        'silent',
        'fast',
        'fresh',
      ]);
    });

    test('by region follow the continents, then the names, placeless last', () {
      expect(arranged(const SubscriptionView(sort: SubscriptionSort.region)), [
        'silent',
        'fast',
        'slow',
        'fresh',
      ]);
    });

    test('lose the silent but keep the unmeasured when asked', () {
      expect(arranged(const SubscriptionView(hideSilent: true)), [
        'slow',
        'fresh',
        'fast',
      ]);
    });

    test('lose answers outside the ping range, nothing else', () {
      expect(arranged(const SubscriptionView(pingTo: 100)), [
        'silent',
        'fresh',
        'fast',
      ]);
    });

    test('keep only the chosen protocols and countries', () {
      expect(arranged(const SubscriptionView(protocols: {'VLESS · gRPC'})), [
        'slow',
        'fresh',
      ]);
      expect(arranged(const SubscriptionView(countries: {'de'})), [
        'silent',
        'slow',
      ]);
    });
  });
}
