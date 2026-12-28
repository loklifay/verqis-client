import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/protocol_codec.dart';
import 'package:verqis_client/data/config/second_obfuscation.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/obfuscation_handover.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/server/traffic_cover.dart';
import 'package:flutter_test/flutter_test.dart';

const String _conf = '''
[Interface]
Address = 10.8.1.2/32
PrivateKey = private
Jc = 4
Jmin = 40
Jmax = 70

[Peer]
PublicKey = public
AllowedIPs = 0.0.0.0/0
Endpoint = 203.0.113.10:55424
PersistentKeepalive = 25
''';

const Map<String, String> _carried = {
  ConfigKeys.junkPacketCount: '4',
  ConfigKeys.junkPacketMinSize: '40',
  ConfigKeys.junkPacketMaxSize: '70',
};

const Map<String, String> _next = {
  ConfigKeys.junkPacketCount: '9',
  ConfigKeys.junkPacketMinSize: '16',
  ConfigKeys.junkPacketMaxSize: '64',
};

ContainerConfig _container({SecondObfuscation? second}) {
  final client = <String, Object?>{
    ConfigKeys.config: _conf,
    ConfigKeys.hostName: '203.0.113.10',
    ConfigKeys.port: 55424,
    ConfigKeys.clientIp: '10.8.1.2',
    ConfigKeys.clientPrivKey: 'private',
    ConfigKeys.serverPubKey: 'public',
    ..._carried,
  };
  return ContainerConfig(
    containerName: 'amnezia-awg2',
    protocolConfig: AwgProtocolConfig(
      server: const {ConfigKeys.port: '55424', ..._carried},
      client: client,
      clientConfig: decodeWireGuardClient(client),
    ),
    secondObfuscation: second,
  );
}

void main() {
  group('a container with a new set written', () {
    test('keeps what it holds besides its config', () {
      final container = const ContainerConfig(
        containerName: 'amnezia-awg2',
        protocolConfig: AwgProtocolConfig(server: {'Jc': '4'}, client: {}),
        cover: TrafficCover(mode: CoverMode.quiet),
        tunnelSubnets: ['10.8.0.0/16'],
      ).withPatch(ServerPatchId.bbr);

      final written = containerOnSet(container, {'Jc': '7'});

      expect(written.protocolConfig.server['Jc'], '7');
      expect(written.cover.mode, CoverMode.quiet);
      expect(written.tunnelSubnets, ['10.8.0.0/16']);
      expect(written.hasPatch(ServerPatchId.bbr), isTrue);
    });
  });

  group('a set the server prepared', () {
    test('becomes the second one', () {
      final kept = afterPreparedAnswer(_container(), _next);

      expect(
        kept?.secondObfuscation,
        const SecondObfuscation(settings: _next, prepared: true),
      );
    });

    test('already held changes nothing', () {
      final held = _container(
        second: const SecondObfuscation(settings: _next, prepared: true),
      );

      expect(afterPreparedAnswer(held, _next), isNull);
    });

    test('the config already carries is the switch done', () {
      final switched = _container(
        second: const SecondObfuscation(settings: _next, prepared: false),
      );

      expect(afterPreparedAnswer(switched, _carried), isNull);
    });
  });

  group('a server holding none', () {
    test('takes a prepared second set away', () {
      final held = _container(
        second: const SecondObfuscation(settings: _next, prepared: true),
      );

      expect(afterPreparedAnswer(held, null)?.secondObfuscation, isNull);
    });

    test('keeps the set carried before the switch as the way back', () {
      final switched = _container(
        second: const SecondObfuscation(settings: _next, prepared: false),
      );

      expect(afterPreparedAnswer(switched, null), isNull);
    });
  });

  group('switching to the second set', () {
    test('carries it in both halves and keeps the old one second', () {
      final switched = switchedObfuscation(
        _container(
          second: const SecondObfuscation(settings: _next, prepared: true),
        ),
      );

      final config = switched?.protocolConfig;
      expect(config?.client[ConfigKeys.junkPacketCount], '9');
      expect(config?.client[ConfigKeys.config], contains('Jc = 9'));
      expect(config?.server[ConfigKeys.junkPacketCount], '9');
      expect(
        switched?.secondObfuscation,
        const SecondObfuscation(settings: _carried, prepared: false),
      );
    });

    test('twice is where it started', () {
      final start = _container(
        second: const SecondObfuscation(settings: _next, prepared: true),
      );

      final once = switchedObfuscation(start) ?? fail('no second set');
      final back = switchedObfuscation(once);

      expect(back?.protocolConfig.client[ConfigKeys.junkPacketCount], '4');
      expect(back?.secondObfuscation?.settings, _next);
    });

    test('is nothing without a second set', () {
      expect(switchedObfuscation(_container()), isNull);
    });
  });
}
