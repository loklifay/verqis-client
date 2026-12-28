@Timeout(Duration(minutes: 5))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/install/wireguard_configurator.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/data/ssh/script_vars.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';

import '../server_script_sandbox.dart';
import '../ssh/fake_ssh_session.dart';

/// An AmneziaWG set from before 3.1, with one special junk packet.
const Map<String, Object?> _awgServer = <String, Object?>{
  'port': '55424',
  'subnet_address': '10.8.1.0',
  'subnet_cidr': '24',
  'Jc': '4',
  'Jmin': '10',
  'Jmax': '50',
  'S1': '20',
  'S2': '30',
  'H1': '1',
  'H2': '2',
  'H3': '3',
  'H4': '4',
  'I1': '<b 0x0102>',
};

const Map<String, Object?> _wireGuardServer = <String, Object?>{
  'port': '51820',
  'subnet_address': '10.8.1.0',
  'subnet_cidr': '24',
};

/// `awg` and `wg` with fixed keys, the public key names the private one.
const String _keys = r'''
case "$1" in
  genkey) echo cHJpdmF0ZQ== ;;
  pubkey) read -r key; echo "public-of-$key" ;;
  genpsk) echo cHJlc2hhcmVk ;;
esac''';

/// `awg-quick` and `wg-quick` that raise the interface their file names, or
/// print what `refuse` holds and fail. The interface gets the MTU in `mtu`.
const String _quick = r'''
echo "$*" >> "$SANDBOX/quick.calls"
interface=$(basename "$2" .conf)
case "$1" in
  up)
    if [ -f "$SANDBOX/refuse" ]; then cat "$SANDBOX/refuse"; exit 1; fi
    echo "[#] ip link add $interface type amneziawg"
    touch "$SANDBOX/up-$interface"
    mkdir -p "$SANDBOX/sys/class/net/$interface"
    if [ -f "$SANDBOX/mtu" ]; then cp "$SANDBOX/mtu" "$SANDBOX/sys/class/net/$interface/mtu"; fi ;;
  down) rm -f "$SANDBOX/up-$interface" ;;
esac''';

/// `iptables` that keeps its rules, one `<table> <chain> <rule>` per line.
const String _iptables = r'''
table=filter
if [ "$1" = -t ]; then table=$2; shift 2; fi
action=$1
shift
case $action in
  -C) grep -qxF -- "$table $*" "$SANDBOX/rules" 2> /dev/null ;;
  -A) echo "$table $*" >> "$SANDBOX/rules" ;;
esac''';

typedef _Family = ({
  DockerContainer container,
  String directory,
  String interface,
  String binary,
});

const List<_Family> _families = [
  (
    container: DockerContainer.awg2,
    directory: 'opt/amnezia/awg',
    interface: 'awg0',
    binary: 'awg',
  ),
  (
    container: DockerContainer.awg,
    directory: 'opt/amnezia/awg',
    interface: 'wg0',
    binary: 'wg',
  ),
  (
    container: DockerContainer.wireGuard,
    directory: 'opt/amnezia/wireguard',
    interface: 'wg0',
    binary: 'wg',
  ),
  (
    container: DockerContainer.awgAlt,
    directory: 'opt/amnezia/awg-alt',
    interface: 'awg1',
    binary: 'awg',
  ),
];

Map<String, String> _varsOf(DockerContainer container) => {
  ...baseVars(hostName: '203.0.113.10', container: container),
  ...protocolVars(
    container,
    AwgProtocolConfig(
      server: container == DockerContainer.wireGuard
          ? _wireGuardServer
          : _awgServer,
      client: const {},
    ),
  ),
};

Future<String> _script(
  ContainerScript script,
  DockerContainer container,
) async =>
    replaceVars(
          await const ScriptRegistry().forContainer(script, container),
          _varsOf(container),
        )
        .replaceAll('/opt/amnezia', 'opt/amnezia')
        .replaceAll('/opt/verqis', 'opt/verqis')
        .replaceAll('/sys/class/net', 'sys/class/net');

final RegExp _emptyValue = RegExp(r'^\s*#?\s*\S+\s*=\s*$', multiLine: true);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('configuring', () {
    Future<ScriptSandbox> configured(_Family family, {int runs = 1}) async {
      final sandbox = ScriptSandbox.create()..stub(family.binary, _keys);
      final script = await _script(
        ContainerScript.configureContainer,
        family.container,
      );
      for (var run = 0; run < runs; run++) {
        await sandbox.runFile(script, interpreter: 'bash');
      }
      return sandbox;
    }

    for (final family in _families) {
      final name = family.container.wireName;

      test('$name writes its keys and ${family.interface}.conf', () async {
        final sandbox = await configured(family);
        final directory = family.directory;

        expect(
          sandbox.read('$directory/wireguard_server_private_key.key'),
          'cHJpdmF0ZQ==\n',
        );
        expect(
          sandbox.read('$directory/wireguard_server_public_key.key'),
          'public-of-cHJpdmF0ZQ==\n',
        );
        expect(sandbox.read('$directory/wireguard_psk.key'), 'cHJlc2hhcmVk\n');
        final config = sandbox.read('$directory/${family.interface}.conf');
        expect(config, startsWith('[Interface]\nPrivateKey = cHJpdmF0ZQ==\n'));
        expect(config, contains('Address = 10.8.1.0/24\n'));
        expect(config, contains(RegExp(r'ListenPort = (55424|51820)\n')));
        expect(_emptyValue.hasMatch(config), isFalse, reason: config);
      }, skip: sandboxSkip);

      test('$name made again keeps its keys and its peers', () async {
        final sandbox = await configured(family);
        final config = '${family.directory}/${family.interface}.conf';
        final withPeer =
            '${sandbox.read(config)}\n[Peer]\nPublicKey = cGVlcg==\n'
            'AllowedIPs = 10.8.1.1/32\n';
        sandbox.write(config, withPeer);
        final keys = sandbox.read(
          '${family.directory}/wireguard_server_private_key.key',
        );

        await sandbox.runFile(
          await _script(ContainerScript.configureContainer, family.container),
          interpreter: 'bash',
        );

        expect(sandbox.read(config), withPeer);
        expect(
          sandbox.read('${family.directory}/wireguard_server_private_key.key'),
          keys,
        );
      }, skip: sandboxSkip);
    }

    test('AmneziaWG keeps the special junk as a comment', () async {
      final config = (await configured(_families.first))
          .read('opt/amnezia/awg/awg0.conf');

      expect(config, contains('\n# I1 = <b 0x0102>\n'));
      expect(config, contains('\nJc = 4\n'));
      expect(config, isNot(contains('S3 =')));
      expect(config, isNot(contains('HeaderProtectionKey')));
      expect(config, isNot(contains('# I2')));
    }, skip: sandboxSkip);

    test('the older AmneziaWG writes no parameter it cannot read', () async {
      final config = (await configured(_families[1]))
          .read('opt/amnezia/awg/wg0.conf');

      expect(config, contains('\n# I1 = <b 0x0102>\n'));
      expect(config, isNot(contains('S3 =')));
      expect(config, isNot(contains('S4 =')));
    }, skip: sandboxSkip);

    test('the second entrance leaves the first one\'s files alone', () async {
      final sandbox = await configured(_families.last);

      expect(sandbox.exists('opt/amnezia/awg'), isFalse);
      expect(sandbox.exists('opt/amnezia/awg-alt/awg1.conf'), isTrue);
    }, skip: sandboxSkip);

    test('a key that did not come out is a refusal', () async {
      final sandbox = ScriptSandbox.create()..stub('awg', 'exit 1');

      final run = await sandbox.runFile(
        await _script(ContainerScript.configureContainer, DockerContainer.awg2),
        interpreter: 'bash',
      );

      expect(run.stdout, startsWith('[!] ERROR:'));
      expect(sandbox.exists('opt/amnezia/awg/awg0.conf'), isFalse);
    }, skip: sandboxSkip);
  });

  group('starting', () {
    /// A container whose config exists, `ip link show` sees the interfaces
    /// `quick` raised.
    ScriptSandbox container(_Family family, {String? mtu}) {
      final sandbox = ScriptSandbox.create()
        ..instantSleep()
        ..stub('${family.binary}-quick', _quick)
        ..stub('iptables', _iptables)
        ..stub('ip', r'[ "$1 $2" = "link show" ] && [ -f "$SANDBOX/up-$3" ]')
        ..write(
          '${family.directory}/${family.interface}.conf',
          '[Interface]\n',
        );
      if (mtu != null) sandbox.write('mtu', '$mtu\n');
      return sandbox;
    }

    Future<List<String>> rulesAfter(
      ScriptSandbox sandbox,
      _Family family,
    ) async {
      await sandbox.runFile(
        await _script(ContainerScript.startup, family.container),
        interpreter: 'bash',
      );
      return sandbox.read('rules').trimRight().split('\n');
    }

    for (final family in _families) {
      final name = family.container.wireName;
      final interface = family.interface;

      test('$name raises $interface and opens it to the subnet', () async {
        final sandbox = container(family, mtu: '1420');

        final rules = await rulesAfter(sandbox, family);

        expect(sandbox.calls('quick'), [
          'up ${family.directory}/$interface.conf',
        ]);
        expect(
          rules,
          containsAll([
            'filter INPUT -i $interface -j ACCEPT',
            'filter FORWARD -i $interface -j ACCEPT',
            'filter OUTPUT -o $interface -j ACCEPT',
            'filter FORWARD -i $interface -o eth0 -s 10.8.1.0/24 -j ACCEPT',
            'filter FORWARD -i $interface -o eth1 -s 10.8.1.0/24 -j ACCEPT',
            'filter FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT',
            'nat POSTROUTING -s 10.8.1.0/24 -o eth0 -j MASQUERADE',
            'nat POSTROUTING -s 10.8.1.0/24 -o eth1 -j MASQUERADE',
          ]),
        );
      }, skip: sandboxSkip);

      if (family.container != DockerContainer.wireGuard) {
        test('$name sends no UDP packet for a card to cut up', () async {
          final sandbox = container(family)..recorder('ethtool');

          await rulesAfter(sandbox, family);

          expect(sandbox.calls('ethtool'), [
            '-K eth0 tx-udp-segmentation off',
            '-K eth1 tx-udp-segmentation off',
          ]);
        }, skip: sandboxSkip);
      }

      test('$name clamps the MSS of SYNs to the MTU of $interface', () async {
        final rules = await rulesAfter(container(family, mtu: '1420'), family);

        expect(
          rules,
          contains(
            'mangle FORWARD -i $interface -p tcp --tcp-flags SYN,RST SYN '
            '-m tcpmss --mss 1381:65535 -j TCPMSS --set-mss 1380',
          ),
        );
      }, skip: sandboxSkip);

      test('$name started twice has every rule once', () async {
        final sandbox = container(family, mtu: '1420');
        final first = await rulesAfter(sandbox, family);

        final second = await rulesAfter(sandbox, family);

        expect(second, first);
        expect(sandbox.calls('quick'), [
          'up ${family.directory}/$interface.conf',
          'down ${family.directory}/$interface.conf',
          'up ${family.directory}/$interface.conf',
        ]);
      }, skip: sandboxSkip);
    }

    test('a wider interface clamps to its own MTU', () async {
      final rules = await rulesAfter(
        container(_families.first, mtu: '1500'),
        _families.first,
      );

      expect(
        rules,
        contains(endsWith('--mss 1461:65535 -j TCPMSS --set-mss 1460')),
      );
    }, skip: sandboxSkip);

    test('an MTU that cannot be read is taken as 1420', () async {
      final rules = await rulesAfter(
        container(_families.first),
        _families.first,
      );

      expect(rules, contains(endsWith('--set-mss 1380')));
    }, skip: sandboxSkip);

    test('what refused the tunnel is left in the startup log', () async {
      final sandbox = container(_families.first)
        ..write('refuse', 'Line unrecognized: `Jc=abc\'\n');

      await rulesAfter(sandbox, _families.first);

      expect(sandbox.read('opt/verqis/startup.log'), contains('Jc=abc'));
      expect(sandbox.exists('up-awg0'), isFalse);
    }, skip: sandboxSkip);

    test(
      'without a config nothing is raised and the rules still go in',
      () async {
        final sandbox = container(_families.first);
        sandbox.file('opt/amnezia/awg/awg0.conf').deleteSync();

        final rules = await rulesAfter(sandbox, _families.first);

        expect(sandbox.calls('quick'), isEmpty);
        expect(rules, contains('filter INPUT -i awg0 -j ACCEPT'));
      },
      skip: sandboxSkip,
    );
  });

  group('the client template', () {
    test('opens the special junk and drops what the set lacks', () async {
      final session = FakeSshSession()
        ..containerFiles['/opt/amnezia/awg/wireguard_server_public_key.key'] =
            'c2VydmVy\n'
        ..containerFiles['/opt/amnezia/awg/wireguard_psk.key'] = 'cHNr\n';

      final issued = await issueClientConfig(
        session: session,
        scripts: const ScriptRegistry(),
        container: DockerContainer.awg2,
        hostName: '203.0.113.10',
        serverConfig: const AwgProtocolConfig(server: _awgServer, client: {}),
      );

      final native = issued.client[ConfigKeys.config]! as String;
      expect(native, contains('\nI1 = <b 0x0102>\n'));
      expect(native, startsWith('[Interface]\nAddress = 10.8.1.1/32\n'));
      expect(native, contains('Endpoint = 203.0.113.10:55424\n'));
      expect(native, contains('PersistentKeepalive = 25\n'));
      expect(native, isNot(contains('S3 =')));
      expect(_emptyValue.hasMatch(native), isFalse);
    });
  });
}
