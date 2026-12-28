import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/geo/country_names.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/server_search.dart';

const CountryNames _names = CountryNames(
  names: {'nl': 'Нидерланды'},
  english: {'nl': 'Netherlands'},
  subregions: {},
  regions: {},
);

Server _server(String name, {String host = '203.0.113.1'}) =>
    Server(id: name, name: name, hostName: host, containers: const []);

void main() {
  final korolev = _server('Королёв VLESS');
  final amsterdam = _server('🇳🇱 Amsterdam REALITY', host: 'nl.example.org');
  late List<Server> members;

  setUp(() => members = [korolev, amsterdam]);

  List<String> find(String query) => [
    for (final server in findServers(
      members,
      query,
      _names,
      titleOf: (server) => server.name,
    ))
      server.name,
  ];

  test('ё and е are one letter, either way', () {
    expect(find('королев'), ['Королёв VLESS']);
    expect(find('КОРОЛЁВ'), ['Королёв VLESS']);
  });

  test('every word has to be found, in any order', () {
    expect(find('vless королев'), ['Королёв VLESS']);
    expect(find('королев reality'), isEmpty);
  });

  test('the address is matched by the whole query', () {
    expect(find('nl.example'), ['🇳🇱 Amsterdam REALITY']);
    expect(find('reality 203.0.113'), isEmpty);
  });

  test('a word may be the country of the flag', () {
    expect(find('нидерланды reality'), ['🇳🇱 Amsterdam REALITY']);
  });

  test('a word may be what people call the country', () {
    expect(find('голландия'), ['🇳🇱 Amsterdam REALITY']);
  });

  test('a city finds the servers of its country', () {
    expect(find('роттердам reality'), ['🇳🇱 Amsterdam REALITY']);
    expect(find('париж'), isEmpty);
  });

  test('a server named after the city goes before the rest of its country', () {
    members.add(_server('🇳🇱 Rotterdam'));

    expect(find('rotterdam'), ['🇳🇱 Rotterdam']);
  });

  test('a query typed on the other layout still finds', () {
    expect(find('rjhjktd'), ['Королёв VLESS']);
  });

  test('an empty query keeps every member', () {
    expect(find('  '), hasLength(2));
  });
}
