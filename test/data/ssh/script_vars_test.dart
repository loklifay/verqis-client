import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/data/ssh/script_vars.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

const Map<String, Object?> _awgServer = <String, Object?>{
  'port': '55424',
  'transport_proto': 'udp',
  'subnet_address': '10.8.1.0',
  'subnet_cidr': '24',
  'Jc': '5',
  'Jmin': '10',
  'Jmax': '50',
  'S1': '77',
  'S2': '120',
  'S3': '30',
  'S4': '12',
  'H1': '1',
  'H2': '2',
  'H3': '3',
  'H4': '4',
  'HeaderProtectionKey': 'aGVhZGVy',
  'ContentPaddingAddition': '10-100',
  'RekeyAfterTime': '100-120',
  'RekeyTimeout': '3-7',
  'RejectAfterTime': '150-180',
  'KeepaliveTimeout': '5-15',
  'MaxHandshakeAttempts': '15-20',
  'RandomTrailers': 'on',
  'DisableCookies': 'on',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('base variables', () {
    test('name the container and its folder on the host', () {
      final vars = baseVars(
        hostName: '203.0.113.10',
        container: DockerContainer.awg2,
      );

      expect(vars[r'$REMOTE_HOST'], '203.0.113.10');
      expect(vars[r'$SERVER_IP_ADDRESS'], '203.0.113.10');
      expect(vars[r'$CONTAINER_NAME'], 'amnezia-awg2');
      expect(vars[r'$DOCKERFILE_FOLDER'], '/opt/amnezia/amnezia-awg2');
    });

    test('fall back to the DNS of the original', () {
      final vars = baseVars(
        hostName: 'example.test',
        container: DockerContainer.wireGuard,
      );

      expect(vars[r'$PRIMARY_SERVER_DNS'], '8.8.8.8');
      expect(vars[r'$SECONDARY_SERVER_DNS'], '8.8.4.4');
    });
  });

  group('protocol variables', () {
    test('WireGuard needs three of them', () {
      final vars = wireGuardVars(const {'port': '51820'});

      expect(vars.keys, [
        r'$WIREGUARD_SUBNET_IP',
        r'$WIREGUARD_SUBNET_CIDR',
        r'$WIREGUARD_SERVER_PORT',
      ]);
      expect(vars[r'$WIREGUARD_SUBNET_IP'], '10.8.1.0');
      expect(vars[r'$WIREGUARD_SERVER_PORT'], '51820');
    });

    test('AmneziaWG needs every obfuscation parameter', () {
      final vars = awgVars(_awgServer);

      expect(vars[r'$AWG_SERVER_PORT'], '55424');
      expect(vars[r'$AWG_SUBNET_IP'], '10.8.1.0');
      expect(vars[r'$WIREGUARD_SUBNET_CIDR'], '24');
      expect(vars[r'$JUNK_PACKET_COUNT'], '5');
      expect(vars[r'$COOKIE_REPLY_PACKET_JUNK_SIZE'], '30');
      expect(vars[r'$TRANSPORT_PACKET_JUNK_SIZE'], '12');
      expect(vars[r'$HEADER_PROTECTION_KEY'], 'aGVhZGVy');
      expect(vars[r'$MAX_HANDSHAKE_ATTEMPTS'], '15-20');
      expect(vars[r'$DISABLE_COOKIES'], 'on');
    });

    test('a toggle turned off is written as nothing at all', () {
      // The original empties the variable instead of writing «off» since 5.0.1.5.
      final vars = awgVars(<String, Object?>{
        ..._awgServer,
        'RandomTrailers': 'off',
        'DisableCookies': 'ON',
      });

      expect(vars[r'$RANDOM_TRAILERS'], '');
      expect(vars[r'$DISABLE_COOKIES'], 'ON');
    });

    test('a parameter the server does not use stays empty', () {
      final vars = awgVars(const {'port': '55424', 'Jc': '3'});

      expect(vars[r'$SPECIAL_JUNK_1'], '');
      expect(vars[r'$HEADER_PROTECTION_KEY'], '');
    });

    test('keepalive is a range on 3.1 and a number before it', () {
      expect(
        awgVars(_awgServer)[r'$PERSISTENT_KEEPALIVE'],
        ProtocolDefaults.awgPersistentKeepAlive,
      );
      expect(
        awgVars(const {'Jc': '3', 'S1': '20'})[r'$PERSISTENT_KEEPALIVE'],
        ProtocolDefaults.persistentKeepAlive,
      );
    });

    test('a switched-on toggle alone raises the version', () {
      expect(isAwg3(const {'RandomTrailers': 'on'}), isTrue);
      expect(isAwg3(const {'RandomTrailers': 'off'}), isFalse);
      expect(isAwg3(const {'RekeyTimeout': '3-7'}), isTrue);
    });
  });

  group('substitution', () {
    test('leaves the shell variables of the script alone', () {
      const script =
          r'CUR_USER=$(whoami); sudo mkdir -p $DOCKERFILE_FOLDER;'
          r' sudo chown $CUR_USER $DOCKERFILE_FOLDER';

      final result = replaceVars(script, const {
        r'$DOCKERFILE_FOLDER': '/opt/amnezia/amnezia-awg2',
      });

      expect(result, contains(r'$CUR_USER'));
      expect(result, isNot(contains(r'$DOCKERFILE_FOLDER')));
    });

    test('an unknown variable is left where it was', () {
      expect(replaceVars(r'$PRIMARY_DNS', const {}), r'$PRIMARY_DNS');
    });

    test(
      'the client template keeps the DNS placeholders for the next pass',
      () async {
        const registry = ScriptRegistry();
        final template = await registry.forContainer(
          ContainerScript.clientTemplate,
          DockerContainer.awg2,
        );

        final filled = replaceVars(template, {
          ...baseVars(
            hostName: '203.0.113.10',
            container: DockerContainer.awg2,
          ),
          ...awgVars(_awgServer),
        });

        expect(filled, contains(r'DNS = $PRIMARY_DNS, $SECONDARY_DNS'));
        expect(filled, contains('Endpoint = 203.0.113.10:55424'));
        expect(filled, contains('Jc = 5'));
        expect(filled, contains('S3 = 30'));
        expect(filled, contains(r'PrivateKey = $WIREGUARD_CLIENT_PRIVATE_KEY'));
      },
    );

    test('the container script keeps the keys it generates itself', () async {
      const registry = ScriptRegistry();
      final script = await registry.forContainer(
        ContainerScript.configureContainer,
        DockerContainer.awg2,
      );

      final filled = replaceVars(script, {
        ...baseVars(hostName: 'example.test', container: DockerContainer.awg2),
        ...awgVars(_awgServer),
      });

      expect(filled, contains(r'PrivateKey = $WIREGUARD_SERVER_PRIVATE_KEY'));
      expect(filled, contains('Address = 10.8.1.0/24'));
      expect(filled, contains('ListenPort = 55424'));
    });
  });
}
