import 'dart:convert';

import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/features/servers/server_labels.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Server _server({required String name, String hostName = '203.0.113.10'}) =>
    Server(id: 'stored', name: name, hostName: hostName, containers: const []);

const ServerGroup _subscription = ServerGroup(
  id: 'g',
  name: 'Provider',
  source: SubscriptionSource(url: 'https://sub.test/abc'),
);

void main() {
  group('what the name of a server is', () {
    test('a name nobody chose is the address it was reached at', () {
      expect(
        serverNamePrivacy(_server(name: '203.0.113.10'), group: null),
        PrivacyCategory.addresses,
      );
    });

    test('a name that parses as an address is one wherever it came from', () {
      expect(
        serverNamePrivacy(
          _server(name: '2001:db8::1', hostName: 'vpn.test'),
          group: _subscription,
        ),
        PrivacyCategory.addresses,
      );
    });

    test('a host name repeated as the name is still the address', () {
      expect(
        serverNamePrivacy(
          _server(name: 'vpn.test', hostName: 'vpn.test'),
          group: null,
        ),
        PrivacyCategory.addresses,
      );
    });

    test('a name somebody typed is a name', () {
      expect(
        serverNamePrivacy(
          _server(name: 'Дом'),
          group: const ServerGroup(id: 'g', name: 'Работа'),
        ),
        PrivacyCategory.names,
      );
    });

    test('a name a subscription brings is a category of its own', () {
      expect(
        serverNamePrivacy(_server(name: 'Нидерланды'), group: _subscription),
        PrivacyCategory.subscriptionServerNames,
      );
    });
  });

  group('what the name of a group is', () {
    test('a group made here is a group name', () {
      expect(
        groupNamePrivacy(const ServerGroup(id: 'g', name: 'Работа')),
        PrivacyCategory.groupNames,
      );
    });

    test('a group a subscription keeps is a subscription name', () {
      expect(
        groupNamePrivacy(
          const ServerGroup(
            id: 'g',
            name: 'Provider',
            source: SubscriptionSource(url: 'https://sub.test/abc'),
          ),
        ),
        PrivacyCategory.subscriptionNames,
      );
    });
  });

  group('what one entrance of a server is called', () {
    late AppLocalizations l10n;

    setUp(() async {
      l10n = await AppLocalizations.delegate.load(const Locale('en'));
    });

    ContainerConfig entrance(String name) => ContainerConfig(
      containerName: name,
      protocolConfig: const AwgProtocolConfig(server: {}, client: {}),
    );

    Server withEntrances(List<String> names) => Server(
      id: 'stored',
      name: 'Server',
      hostName: '203.0.113.10',
      containers: [for (final name in names) entrance(name)],
      defaultContainerName: names.firstOrNull,
    );

    test('one door is called by its protocol and nothing else', () {
      final server = withEntrances(['amnezia-awg2']);

      expect(
        entranceLabel(server, server.containers.first, l10n),
        l10n.serverProtocolAwg,
      );
    });

    test('two doors are told apart by their role', () {
      final server = withEntrances(['amnezia-awg2', 'verqis-awg-alt']);

      expect(
        entranceLabel(server, server.containers.first, l10n),
        '${l10n.serverProtocolAwg} · ${l10n.serverEntrancePrimary}',
      );
      expect(
        entranceLabel(server, server.containers.last, l10n),
        '${l10n.serverProtocolAwg} · ${l10n.serverEntranceSpare}',
      );
    });

    test('neither is called by its docker name', () {
      final server = withEntrances(['amnezia-awg2', 'verqis-awg-alt']);

      for (final container in server.containers) {
        expect(
          entranceLabel(server, container, l10n),
          isNot(contains('amnezia-')),
        );
      }
    });

    test('a protocol with only one door of its own keeps its plain name', () {
      final server = Server(
        id: 'stored',
        name: 'Server',
        hostName: '203.0.113.10',
        containers: [
          entrance('amnezia-awg2'),
          entrance('verqis-awg-alt'),
          const ContainerConfig(
            containerName: 'amnezia-xray',
            protocolConfig: XrayProtocolConfig(
              server: {},
              client: {},
              protocolName: 'xray',
            ),
          ),
        ],
        defaultContainerName: 'amnezia-awg2',
      );

      expect(
        entranceLabel(server, server.containers.last, l10n),
        l10n.serverProtocolXray,
      );
    });
  });

  group('what a page about one entrance is headed by', () {
    late AppLocalizations l10n;

    setUp(() async {
      l10n = await AppLocalizations.delegate.load(const Locale('en'));
    });

    String? under(String name, List<ContainerConfig> containers) =>
        entranceSubtitle(
          Server(
            id: 'stored',
            name: 'Server',
            hostName: '203.0.113.10',
            containers: containers,
            defaultContainerName: containers.first.containerName,
          ),
          containers.firstWhere((container) => container.containerName == name),
          l10n,
        );

    const awg = AwgProtocolConfig(server: {}, client: {});
    const main = ContainerConfig(
      containerName: 'amnezia-awg2',
      protocolConfig: awg,
    );
    const xray = ContainerConfig(
      containerName: 'amnezia-xray',
      protocolConfig: XrayProtocolConfig(
        server: {},
        client: {},
        protocolName: 'xray',
      ),
    );

    test('nothing, where the server has no other', () {
      expect(under('amnezia-awg2', const [main]), isNull);
    });

    test('its engine, and the role where two run the same one', () {
      const two = [main, xray];
      expect(under('amnezia-awg2', two), l10n.serverProtocolAwg);
      expect(under('amnezia-xray', two), l10n.serverProtocolXray);

      const three = [
        main,
        ContainerConfig(containerName: 'verqis-awg-alt', protocolConfig: awg),
        xray,
      ];
      expect(
        under('verqis-awg-alt', three),
        '${l10n.serverProtocolAwg} · ${l10n.serverEntranceSpare}',
      );
      expect(under('amnezia-xray', three), l10n.serverProtocolXray);
    });
  });

  group('what the protocol of a server is called', () {
    late AppLocalizations l10n;

    setUp(() async {
      l10n = await AppLocalizations.delegate.load(const Locale('en'));
    });

    ContainerConfig awg(Map<String, Object?> server) => ContainerConfig(
      containerName: 'amnezia-awg2',
      protocolConfig: AwgProtocolConfig(server: server, client: const {}),
    );

    test('AmneziaWG names its version where there is room', () {
      final container = awg({ConfigKeys.transportPacketJunkSize: '32'});

      expect(
        protocolLabel(container, l10n, full: true),
        l10n.serverProtocolVersioned(l10n.serverProtocolAwg, '2'),
      );
      expect(protocolLabel(container, l10n), l10n.serverProtocolAwg);
    });

    test('the tag is a word, the version left to the detail', () {
      final container = awg({ConfigKeys.transportPacketJunkSize: '32'});
      final server = Server(
        id: 'stored',
        name: 'Server',
        hostName: '203.0.113.10',
        containers: [container],
        defaultContainerName: 'amnezia-awg2',
      );

      expect(protocolTag(container, l10n), l10n.serverProtocolAwgTag);
      final detail = protocolDetail(server, container, l10n);
      expect(
        detail.title,
        l10n.serverProtocolVersioned(l10n.serverProtocolAwg, '2'),
      );
      expect(detail.lines, isEmpty);
    });

    test('a balancer adds its other servers to the tag and the detail', () {
      final native = jsonEncode({
        'outbounds': [
          {
            'protocol': 'vless',
            'streamSettings': {'network': 'raw', 'security': 'reality'},
          },
          {'protocol': 'vless'},
          {'protocol': 'trojan'},
        ],
        'routing': {
          'balancers': [
            {'tag': 'auto'},
          ],
        },
      });
      final container = ContainerConfig(
        containerName: 'amnezia-xray',
        protocolConfig: XrayProtocolConfig(
          server: const {},
          client: const {},
          protocolName: 'xray',
          clientConfig: XrayClientConfig(nativeConfig: native),
        ),
      );
      final server = Server(
        id: 'stored',
        name: 'Server',
        hostName: '203.0.113.10',
        containers: [container],
        defaultContainerName: 'amnezia-xray',
      );

      expect(
        protocolTag(container, l10n),
        l10n.serverProtocolTagMore('VLESS', 2),
      );
      final detail = protocolDetail(server, container, l10n);
      expect(detail.title, 'VLESS · TCP · REALITY');
      expect(detail.lines, [l10n.serverProtocolBalanced(3)]);
    });

    test('a set with no obfuscation keeps the plain name', () {
      expect(
        protocolLabel(awg({ConfigKeys.protocolVersion: '2'}), l10n, full: true),
        l10n.serverProtocolAwg,
      );
    });
  });
}
