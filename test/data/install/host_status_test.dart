import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/install/awg_source_image.dart';
import 'package:verqis_client/data/install/host_status.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';

import '../ssh/fake_ssh_session.dart';

/// Real output of a machine, `sudo` lecture included.
const String _machine = '''
host vpn-1
os Ubuntu 24.04.1 LTS
kernel 6.8.0-45-generic
uptime 486213.44
load 0.08 0.12 0.09
cpu 2
memory 2061389824 1503248384
disk 25226960896 19388776448
container amnezia-awg\trunning\tUp 5 days
container amnezia-dns\texited\tExited (0) 2 hours ago
log amnezia-awg none
log amnezia-dns json-file
port tcp 0.0.0.0:22 users:(("sshd",pid=812,fd=3))
port tcp 127.0.0.1:5432 users:(("postgres",pid=901,fd=7))
port udp [::]:51820 users:(("awg-quick",pid=1201,fd=9))
firewall ufw Status: active
interface eth0 91234567 10234567
interface docker0 12 34
''';

/// What [freeBsdHostStatusCommand] printed on FreeBSD 14.5.
const String _freeBsd = '''
host verqis-fbsd
os FreeBSD 14.5-RELEASE-p3
kernel 14.5-RELEASE-p2
uptime 773
load  0.30 0.24 0.12
cpu 4
memory 2111279104 1919905792
disk 11440074752 7522246656
container amnezia-awg2\trunning\tawg0 up
port tcp6 *:22 sshd
port tcp4 *:22 sshd
port udp6 *:514 syslogd
port udp4 *:514 syslogd
port udp6 *:51820 ?
port udp4 *:51820 ?
firewall pf Enabled
interface vtnet0 23416 26350
interface awg0 0 0
''';

void main() {
  group('what the machine answered', () {
    final status = hostStatusOf(_machine);

    test('the machine names itself and how long it has been up', () {
      expect(status.hostName, 'vpn-1');
      expect(status.operatingSystem, 'Ubuntu 24.04.1 LTS');
      expect(status.kernel, '6.8.0-45-generic');
      expect(status.uptime, const Duration(seconds: 486213));
      expect(status.load, [0.08, 0.12, 0.09]);
      expect(status.processors, 2);
    });

    test('memory and disk come back in bytes', () {
      expect(status.memoryTotal, 2061389824);
      expect(status.memoryAvailable, 1503248384);
      expect(status.diskTotal, 25226960896);
      expect(status.diskFree, 19388776448);
    });

    test('a container that is down keeps the words that say why', () {
      expect(status.containers, hasLength(2));
      expect(status.containers.first.name, 'amnezia-awg');
      expect(status.containers.first.running, isTrue);
      expect(status.containers.last.running, isFalse);
      expect(status.containers.last.status, 'Exited (0) 2 hours ago');
    });

    test('a container run without a log says so', () {
      expect(status.containers.first.keepsLog, isFalse);
      expect(status.containers.last.keepsLog, isTrue);
    });

    test(
      'a port says what holds it and whether anyone outside could reach it',
      () {
        expect(status.ports, hasLength(3));
        expect(status.ports.first.port, 22);
        expect(status.ports.first.process, 'sshd');
        expect(status.ports.first.public, isTrue);
        expect(status.ports[1].port, 5432);
        expect(status.ports[1].public, isFalse);
      },
    );

    test('an address of the second family keeps its colons', () {
      expect(status.ports.last.port, 51820);
      expect(status.ports.last.address, '[::]');
      expect(status.ports.last.transport, 'udp');
    });

    test('the interfaces come back without the loopback', () {
      expect(status.interfaces.map((each) => each.name), ['eth0', 'docker0']);
      expect(status.interfaces.first.receivedBytes, 91234567);
      expect(status.interfaces.first.sentBytes, 10234567);
    });

    test('the firewall comes back as a state, not in its own words', () {
      expect(status.firewall, HostFirewall.active);
    });
  });

  test('what cannot be read leaves the rest of the screen alone', () {
    const partial = '''
sudo: a password is required
host vpn-2
kernel 6.1.0
''';

    final status = hostStatusOf(partial);

    expect(status.hostName, 'vpn-2');
    expect(status.kernel, '6.1.0');
    expect(status.containers, isEmpty);
    expect(status.ports, isEmpty);
    expect(status.isEmpty, isFalse);
  });

  test('a firewall that would not answer is not a machine without one', () {
    expect(hostStatusOf('firewall ufw').firewall, HostFirewall.unreadable);
    expect(
      hostStatusOf('firewall ufw Status: inactive').firewall,
      HostFirewall.inactive,
    );
    expect(hostStatusOf('host vpn-2').firewall, HostFirewall.absent);
  });

  test('nothing at all is an empty status rather than a failure', () {
    expect(hostStatusOf('').isEmpty, isTrue);
  });

  test('the whole screen is one round trip', () async {
    final session = FakeSshSession()..answer('hostname', stdout: _machine);

    final status = await readHostStatus(session);

    expect(session.commands, hasLength(1));
    expect(status.hostName, 'vpn-1');
  });

  test('a container is logged and restarted through docker', () {
    final container = hostStatusOf(_machine).containers.last;

    expect(container.logCommand, 'sudo docker logs --tail 200 amnezia-dns');
    expect(container.restartCommand, 'sudo docker restart amnezia-dns');
  });

  group('a tunnel container (upstream #3515)', () {
    const output = '''
container amnezia-awg2\trunning\tUp 3 minutes
container amnezia-wireguard\trunning\tUp 5 days
container amnezia-awg\texited\tExited (137) 1 hour ago
log amnezia-awg2 none
log amnezia-wireguard none
log amnezia-awg none
tunnel amnezia-awg2 log
tunnel amnezia-awg2 down awg0
tunnel amnezia-awg down wg0
''';
    final containers = hostStatusOf(output).containers;

    test('that is up without its interface is not healthy', () {
      expect(containers.first.running, isTrue);
      expect(containers.first.downInterface, 'awg0');
      expect(containers.first.healthy, isFalse);
      expect(containers[1].healthy, isTrue);
    });

    test('reads the log its start left inside', () {
      expect(containers.first.keepsLog, isTrue);
      expect(containers.first.logCommand, contains('docker exec amnezia-awg2'));
      expect(containers.first.logCommand, contains('/opt/verqis/startup.log'));
      expect(containers[1].keepsLog, isFalse);
    });

    test('that is stopped is stopped, not down', () {
      expect(containers.last.downInterface, isNull);
    });

    test('is asked about inside every WireGuard family container', () async {
      final session = FakeSshSession()..answer('hostname', stdout: output);

      await readHostStatus(session);

      for (final name in [
        'amnezia-awg2',
        'amnezia-awg',
        'verqis-awg-alt',
        'amnezia-wireguard',
      ]) {
        expect(session.commands.single, contains('docker exec $name sh -c'));
      }
    });
  });

  group('what a container is built of', () {
    const images = '''
container amnezia-xray\trunning\tUp 5 days
container amnezia-awg2\trunning\tUp 5 days
image amnezia-xray\t2026-03-12T10:20:30.123456789Z\talpine 3.15.11\tXray 26.10.31 (Xray, Penetrates Everything.) a4a3dff (go1.27.3 linux/amd64)
image amnezia-awg2\t2026-10-22T08:00:00Z\talpine 3.19.9\t\t<no value>|<no value>|<no value>
''';

    test('names the system, the build and the core', () {
      final xray = hostStatusOf(images).containers.first.image;

      expect(xray?.system, 'alpine 3.15.11');
      expect(xray?.builtAt, DateTime.utc(2026, 3, 12, 10, 20, 30, 123, 456));
      expect(xray?.core, '26.10.31');
      expect(hostStatusOf(images).containers.last.image?.core, isNull);
    });

    test('a container that is not running has nothing to read inside', () {
      expect(hostStatusOf(_machine).containers.last.image, isNull);
    });

    test('a rebuild onto a newer branch of the same system is due', () {
      const old = ContainerImage(
        system: 'alpine 3.15.11',
        rebuiltOn: 'alpine 3.24',
      );
      const current = ContainerImage(
        system: 'alpine 3.24.4',
        rebuiltOn: 'alpine 3.24',
      );
      const pulled = ContainerImage(system: 'alpine 3.19.9');
      const other = ContainerImage(
        system: 'debian 12',
        rebuiltOn: 'alpine 3.24',
      );

      expect(old.outdated, isTrue);
      expect(current.outdated, isFalse);
      expect(pulled.outdated, isFalse);
      expect(other.outdated, isFalse);
    });

    test('the screen learns what a rebuild would build on', () async {
      final session = FakeSshSession()..answer('hostname', stdout: images);

      final status = await readHostStatus(
        session,
        scripts: ScriptRegistry(
          (path) async => path.contains('/xray/')
              ? 'FROM docker.io/library/alpine:3.24\n'
                    'ARG XRAY_RELEASE="v26.11.2"\n'
              : 'FROM docker.io/amneziavpn/amneziawg-go:latest\n',
        ),
      );

      final [xray, awg] = status.containers;
      expect(xray.image?.rebuiltOn, 'alpine 3.24');
      expect(xray.image?.outdated, isTrue);
      expect(xray.image?.rebuiltCore, '26.11.2');
      expect(xray.image?.behind, isTrue);
      // Compiled here from our sources, on the base the compiled stage names.
      expect(awg.image?.rebuiltOn, 'alpine 3.24');
      expect(awg.image?.rebuiltPatch, awgEnginePatchRevision);
      expect(
        awg.image?.behind,
        isTrue,
        reason: 'the original carries no label',
      );
      expect(session.commands, hasLength(1));
    });

    test('the labels of an image built from our sources are read', () {
      final awg = hostStatusOf(
        'container amnezia-awg2\trunning\tUp 1 day\n'
        'image amnezia-awg2\t2026-11-05T08:00:00Z\talpine 3.24.4\t\t'
        'v3.1.20260828|3|1.27.3\n',
      ).containers.single.image;

      expect(awg?.awgEngine, 'v3.1.20260828');
      expect(awg?.awgPatch, 3);
      expect(awg?.go, '1.27.3');
    });

    test('a lag is only one a rebuild is known to close', () {
      const current = ContainerImage(
        system: 'alpine 3.24.4',
        awgPatch: 3,
        rebuiltPatch: 3,
      );
      const earlierPatch = ContainerImage(
        system: 'alpine 3.24.4',
        awgPatch: 2,
        rebuiltPatch: 3,
      );
      const legacy = ContainerImage(system: 'alpine 3.12.0');
      const coreNow = ContainerImage(
        system: 'alpine 3.24.4',
        core: '26.10.31',
        rebuiltCore: '26.10.31',
      );
      const coreAhead = ContainerImage(
        system: 'alpine 3.24.4',
        core: '26.11.2',
        rebuiltCore: '26.10.31',
      );

      expect(current.behind, isFalse);
      expect(earlierPatch.behind, isTrue);
      expect(legacy.behind, isFalse);
      expect(coreNow.behind, isFalse);
      expect(coreAhead.behind, isFalse);
    });

    test('the XRay release is the one the Dockerfile downloads', () {
      expect(xrayReleaseOf('ARG XRAY_RELEASE="v26.10.31"\n'), '26.10.31');
      expect(xrayReleaseOf('FROM docker.io/library/alpine:3.24\n'), isNull);
    });

    test('the system a Dockerfile builds on is its last stage', () {
      expect(
        distributionBaseOf(
          'FROM docker.io/library/golang:1.27.3-alpine3.24 AS build\n'
          'RUN go build\n'
          'FROM docker.io/library/alpine:3.22@sha256:5291\n',
        ),
        'alpine 3.22',
      );
      expect(
        distributionBaseOf('FROM docker.io/library/debian:12-slim\n'),
        'debian 12',
      );
      expect(
        distributionBaseOf('FROM docker.io/amneziavpn/amneziawg-go:latest\n'),
        isNull,
      );
    });
  });

  group('a FreeBSD machine', () {
    final status = hostStatusOf(_freeBsd, runtime: const FreeBsdHostRuntime());

    test('answers the same keys as Linux', () {
      expect(status.operatingSystem, 'FreeBSD 14.5-RELEASE-p3');
      expect(status.uptime, const Duration(seconds: 773));
      expect(status.load, [0.30, 0.24, 0.12]);
      expect(status.processors, 4);
      expect(status.memoryTotal, 2111279104);
      expect(status.diskTotal, 11440074752);
    });

    test('its tunnel is the container, logged and restarted on the host', () {
      final tunnel = status.containers.single;

      expect(tunnel.name, 'amnezia-awg2');
      expect(tunnel.running, isTrue);
      expect(tunnel.logCommand, 'sudo tail -n 200 /opt/verqis/startup.log');
      expect(tunnel.restartCommand, contains('awg-quick up'));
      expect(tunnel.restartCommand, isNot(contains('docker')));
      expect(tunnel.restartCommand, isNot(contains('service amnezia')));
    });

    test('sockstat names the process bare, and a kernel socket by ?', () {
      expect(status.ports.map((port) => (port.port, port.process)), [
        (22, 'sshd'),
        (22, 'sshd'),
        (514, 'syslogd'),
        (514, 'syslogd'),
        (51820, '?'),
        (51820, '?'),
      ]);
      expect(status.ports.first.public, isTrue);
    });

    test('pf is the firewall and the tunnel an interface', () {
      expect(status.firewall, HostFirewall.active);
      expect(
        hostStatusOf('firewall pf Disabled').firewall,
        HostFirewall.inactive,
      );
      expect(status.interfaces.map((each) => each.name), ['vtnet0', 'awg0']);
      expect(status.interfaces.first.receivedBytes, 23416);
    });

    test('is asked its own commands', () async {
      final session = FakeSshSession()
        ..system = HostSystem.freeBsd
        ..answer('hostname', stdout: _freeBsd);

      final read = await readHostStatus(session);

      expect(session.commands.single, freeBsdHostStatusCommand);
      expect(session.commands.single, isNot(contains('docker')));
      expect(read.containers.single.restartCommand, contains('awg-quick'));
    });
  });

  group('a line from the console', () {
    test('is bounded on the machine', () {
      expect(
        consoleCommandOf('ping 1.1.1.1', tag: 'a1'),
        startsWith('timeout '),
      );
      expect(consoleCommandOf('ping 1.1.1.1', tag: 'a1'), contains('120'));
    });

    test('carries an apostrophe through whole', () {
      expect(
        consoleCommandOf("awk '{print \$1}' /etc/hostname", tag: 'a1'),
        contains(r"awk '\''{print $1}'\'' /etc/hostname"),
      );
    });

    test('brings back both streams', () {
      expect(consoleCommandOf('ls /nowhere', tag: 'a1'), endsWith('2>&1'));
    });

    test('is stopped by the mark it carries, and only by it', () {
      final line = consoleCommandOf('ping 1.1.1.1', tag: 'k3x9');

      expect(line, contains("sh -c 'ping 1.1.1.1' sh verqis-console-k3x9 "));
      expect(
        consoleStopCommandOf('k3x9'),
        'pkill -INT -f -- verqis-console-k3x9',
      );
      expect(() => consoleStopCommandOf('.*'), throwsArgumentError);
    });
  });
}
