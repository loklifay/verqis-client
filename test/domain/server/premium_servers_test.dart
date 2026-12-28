import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/premium_account.dart';
import 'package:verqis_client/domain/server/premium_servers.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';

const List<PremiumCountry> _countries = [
  PremiumCountry(code: 'nl', name: 'Netherlands'),
  PremiumCountry(code: 'de-fra', name: 'Frankfurt', flag: 'de'),
];

Server _configured(String id, {String host = '203.0.113.10'}) => Server(
  id: id,
  name: id,
  hostName: host,
  containers: const [
    ContainerConfig(
      containerName: 'amnezia-awg',
      protocolConfig: AwgProtocolConfig(server: {}, client: {}),
    ),
  ],
  defaultContainerName: 'amnezia-awg',
);

void main() {
  test('a country stands under the group and its code, and back', () {
    final id = premiumServerId('g', 'de-fra');

    expect(premiumCountryOf('g', id), 'de-fra');
    expect(premiumCountryOf('other', id), isNull);
    expect(premiumCountryOf('g', 'plain'), isNull);
  });

  test('every country is a server with its flag, none configured', () {
    final servers = premiumServers(
      groupId: 'g',
      allowlistName: 'Allowlists',
      countries: _countries,
      current: const [],
    );

    expect(
      [for (final server in servers) server.name],
      ['Netherlands', 'Frankfurt'],
    );
    expect(servers.last.icon, const FlagIcon('de'));
    expect(servers.every((server) => server.containers.isEmpty), isTrue);
  });

  test('the allowlist entrance is named here and flies no flag', () {
    final servers = premiumServers(
      groupId: 'g',
      allowlistName: 'Allowlists',
      countries: const [PremiumCountry(code: 'gl', name: 'Greenland [WL]')],
      current: const [],
    );

    expect(servers.single.name, 'Allowlists');
    expect(servers.single.icon, const SymbolIcon(IconSymbol.shield));
    expect(servers.single.country, isNull);
    expect(isPremiumAllowlist('g', servers.single.id), isTrue);
  });

  test('only the issued country holds the config it was given', () {
    final servers = premiumServers(
      groupId: 'g',
      allowlistName: 'Allowlists',
      countries: _countries,
      current: [_configured(premiumServerId('g', 'nl'))],
      issuedCountry: 'de-fra',
      issued: _configured('arrived', host: '203.0.113.20'),
    );

    expect(servers.first.containers, isEmpty);
    expect(servers.last.hostName, '203.0.113.20');
    expect(servers.last.id, premiumServerId('g', 'de-fra'));
  });

  test('a country gone from the list stays while it holds the config', () {
    final servers = premiumServers(
      groupId: 'g',
      allowlistName: 'Allowlists',
      countries: _countries,
      current: [_configured(premiumServerId('g', 'fi'))],
      issuedCountry: 'fi',
    );

    expect(servers, hasLength(3));
    expect(servers.last.id, premiumServerId('g', 'fi'));
    expect(servers.last.containers, isNotEmpty);
  });

  test('a hidden country stays hidden', () {
    final servers = premiumServers(
      groupId: 'g',
      allowlistName: 'Allowlists',
      countries: _countries,
      current: [
        Server(
          id: premiumServerId('g', 'nl'),
          name: 'Netherlands',
          hostName: '',
          containers: const [],
          hidden: true,
        ),
      ],
    );

    expect(servers.first.hidden, isTrue);
  });
}
