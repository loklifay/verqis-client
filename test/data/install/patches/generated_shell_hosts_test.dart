// Past the deadline each scenario's shell is given: the default 30 s cut a
// scenario short whenever a loaded machine slowed the shell's start.
@Timeout(Duration(minutes: 5))
@TestOn('vm')
library;

import 'package:verqis_client/data/install/patch_host_hooks.dart';
import 'package:verqis_client/data/config/multihop_codec.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/chain_stay.dart';
import 'package:verqis_client/data/install/patches/multihop_patch.dart';
import 'package:verqis_client/data/install/patches/outbound_address_patch.dart';
import 'package:verqis_client/data/install/patches/tor_onion_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/multihop.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../posix_shell.dart';
import '../../ssh/fake_ssh_session.dart';
import 'shell_patch_harness.dart';

void main() {
  final String? shell = posixShell();

  group('the shell the patches generate', () {
    final exercise = shellSandbox(shell);

    test('the outgoing address is pinned ahead of what Docker laid', () async {
      final session = FakeSshSession()
        ..answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
      final applied = await const OutboundAddressPatch().apply(
        ServerPatchContext(
          session: session,
          container: const ContainerConfig(
            containerName: 'amnezia-awg2',
            protocolConfig: OpaqueProtocolConfig(
              server: {},
              client: {},
              protocolName: 'awg',
            ),
          ),
          docker: DockerContainer.awg2,
          settings: const {OutboundAddressPatch.addressKey: '203.0.113.11'},
        ),
      );

      await exercise(_outboundScenario, {'outbound.sh': applied.hostHook});
    }, skip: shellSkip(shell));

    test('the agent runs a hook deaf to its caller\'s stdin', () async {
      await exercise(_agentRunScenario, {
        'agent.sh': PatchHostHooks.agentScriptText,
      });
    }, skip: shellSkip(shell));

    // Shell arithmetic reads `08` and `09` as octal.
    test('the agent finds when a schedule was last due', () async {
      await exercise(_agentDueScenario, {
        'agent.sh': PatchHostHooks.agentScriptText,
      });
    }, skip: shellSkip(shell));

    test(
      'the chain raises a hop, sizes it and marks who goes through',
      () async {
        final first = await filesOf(
          const MultihopPatch(),
          encodeMultihop(
            _chain(const []).going(
              const ['10.8.1.2', '10.8.1.5'],
              stay: ChainStay(
                subnets: const ['192.0.2.0/24'],
                packedRanges: packRanges(const ['192.0.2.0/24', '2.72.0.0/13']),
              ),
            ),
          ),
          containerFiles: {
            containerPathsOf(DockerContainer.awg2).config:
                '[Peer]\nPublicKey = one\n'
                'AllowedIPs = 10.8.1.2/32, fd42:1:2::a08:102/128\n\n'
                '#[Peer]\n#PublicKey = paused\n'
                '#AllowedIPs = 10.8.1.5/32, fd42:1:2::a08:105/128\n\n'
                '[Peer]\nPublicKey = direct\n'
                'AllowedIPs = 10.8.1.7/32, fd42:1:2::a08:107/128\n',
          },
        );
        final second = await filesOf(
          const MultihopPatch(),
          encodeMultihop(_chain(const ['10.8.1.9'])),
        );

        await exercise(_multihopScenario, {
          'hook.sh': rooted(first['hook']!),
          'hook2.sh': rooted(second['hook']!),
        });
      },
      skip: shellSkip(shell),
    );

    test('Tor binds the tunnel address and replaces itself', () async {
      final files = await filesOf(const TorOnionPatch(), const {});
      await exercise(_torScenario, {'hook.sh': rooted(files['hook']!)});
    }, skip: shellSkip(shell));

    test('Tor for XRay listens on loopback and catches nothing', () async {
      final files = await filesOf(
        const TorOnionPatch(),
        const {},
        docker: DockerContainer.xray,
      );
      await exercise(_torXrayScenario, {'hook.sh': rooted(files['hook']!)});
    }, skip: shellSkip(shell));
  });
}

/// A chain whose exit runs a 3.1 set: one signature packet and its packet cost.
MultihopLink _chain(List<String> addresses) => MultihopLink(
  exitServerId: 'exit',
  exitContainer: 'amnezia-awg2',
  exitClientId: _peerKey,
  address: '10.9.0.7',
  config: '[Interface]\nTable = off\nPrivateKey = key\n',
  signatures: const {'i1': '<b 0xf1e2d3>'},
  packetCost: 150,
  addresses: addresses,
);

const String _peerKey = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';

/// `nsenter` and `flock` stubs that do nothing but run what they were given,
/// and a clock stopped at 08:09:07.
const String _agentStubs = r'''
set -e
mkdir -p bin
fail() { echo "$1" >&2; exit 1; }

cat > bin/nsenter <<'STUB'
#!/bin/sh
while [ "$1" != "--" ]; do shift; done
shift
exec "$@"
STUB

cat > bin/flock <<'STUB'
#!/bin/sh
shift
exec "$@"
STUB

cat > bin/date <<'STUB'
#!/bin/sh
echo '1700000000 08 09 07'
STUB

chmod +x bin/nsenter bin/flock bin/date
PATH="$PWD/bin:$PATH"
export PATH
''';

const String _agentRunScenario =
    _agentStubs +
    r'''
cat > hook.sh <<'HOOK'
cat > read.txt
echo ran > ran.txt
HOOK

echo 'the next event' | sh agent.sh run hook.sh

[ -f ran.txt ] || fail 'the hook did not run'
[ -s read.txt ] && fail 'the hook read the stdin of its caller'
exit 0
''';

const String _agentDueScenario =
    _agentStubs +
    r'''
due() { sh agent.sh due "$1"; }

echo 'every 5' > five.schedule
[ "$(due five.schedule)" = 1699999800 ] || fail "every 5: $(due five.schedule)"

echo 'daily 4' > four.schedule
[ "$(due four.schedule)" = 1699985053 ] || fail "daily 4: $(due four.schedule)"

echo 'daily 9' > nine.schedule
[ "$(due nine.schedule)" = 1699916653 ] || fail "daily 9: $(due nine.schedule)"

echo 'weekly 1' > junk.schedule
due junk.schedule && fail 'a schedule nobody writes was read'
exit 0
''';

const String _outboundScenario = r'''
set -e
mkdir -p bin
fail() { echo "$1" >&2; exit 1; }

cat > bin/docker <<'STUB'
#!/bin/sh
echo 172.29.0.7 172.30.0.9
STUB

cat > bin/ip <<'STUB'
#!/bin/sh
echo 'default via 203.0.113.1 dev eth0 proto static'
STUB

cat > bin/iptables <<'STUB'
#!/bin/sh
case "$*" in
  *"-L POSTROUTING"*) cat "$RULES" ;;
  *"-I POSTROUTING"*) echo "$*" >> "$RULES" ;;
  *"-D"*) sed -i '1d' "$RULES" ;;
esac
echo "iptables $*" >> "$IPTLOG"
STUB

chmod +x bin/docker bin/ip bin/iptables
PATH="$PWD/bin:$PATH"
export PATH
IPTLOG="$PWD/iptables.log"
RULES="$PWD/rules"
export IPTLOG RULES
: > "$IPTLOG"
: > "$RULES"

sh outbound.sh

grep -q -- '-s 172.29.0.7' "$IPTLOG" || fail 'the container address was not read'
grep -q -- '-s 172.30.0.9' "$IPTLOG" || fail 'a second network was left out'
grep -q -- '-o eth0' "$IPTLOG" || fail 'the uplink was not read'
grep -q -- '-t nat -I POSTROUTING' "$IPTLOG" || fail 'the rule was appended'
grep -q -- '--to-source 203.0.113.11' "$IPTLOG" || fail 'no address to leave with'

: > "$IPTLOG"
sh outbound.sh
[ "$(grep -c -- '-I POSTROUTING' "$IPTLOG")" = 2 ] || fail 'the rules were laid twice'
grep -q -- '-D' "$IPTLOG" || fail 'the previous rule was not taken away first'
''';

/// The chain: an interface that appears late, a measured size, a replaced set.
const String _multihopScenario = r'''
set -e
mkdir -p bin rules state opt/amnezia/awg/multihop

cat > bin/ip <<'STUB'
#!/bin/sh
family=4
case "$1" in
  -6) family=6; shift ;;
  -4) shift ;;
esac
echo "ip -$family $*" >> "$IPLOG"
rules="$RULES/iprule.$family"
: >> "$rules"
case "$*" in
  "-force -batch -") sed 's/^/batch /' >> "$IPLOG" ;;
  "route show default") echo "default via 10.0.0.1 dev eth0 proto static" ;;
  "link show eth0") echo "2: eth0: <BROADCAST,UP> mtu 1500 qdisc noqueue state UP" ;;
  "link show hop0")
    [ -f "$STATE/hop0" ] || exit 1
    echo "3: hop0: <POINTOPOINT,UP> mtu 1420 qdisc noqueue state UNKNOWN" ;;
  "rule add "*) printf '%s\n' "$*" >> "$rules" ;;
  "rule del "*)
    [ -s "$rules" ] || exit 1
    sed '1d' "$rules" > "$rules.tmp" && mv "$rules.tmp" "$rules" ;;
esac
exit 0
STUB

cat > bin/iptables <<'STUB'
#!/bin/sh
table=$2
op=$3
chain=$4
shift 4
file="$RULES/$table.$chain"
[ "${0##*/}" = iptables ] || file="$file.6"
: >> "$file"
case "$op" in
  -A) printf '%s\n' "$*" >> "$file" ;;
  -L)
    n=0
    while IFS= read -r line; do
      n=$((n + 1))
      printf '%s %s\n' "$n" "$line"
    done < "$file" ;;
  -D) sed "$1d" "$file" > "$file.tmp" && mv "$file.tmp" "$file" ;;
esac
exit 0
STUB

cat > bin/awg <<'STUB'
#!/bin/sh
echo "awg $*" >> "$AWGLOG"
exit 0
STUB

cat > bin/awg-quick <<'STUB'
#!/bin/sh
echo "awg-quick $*" >> "$AWGLOG"
case "$1" in
  up) : > "$STATE/hop0" ;;
  strip) grep -v '^#' "$2" ;;
esac
exit 0
STUB

cat > bin/sysctl <<'STUB'
#!/bin/sh
echo "sysctl $*" >> "$SYSLOG"
# A machine answers `-n` with the value, and the value on a container of this
# image is 2: the hook reads it before it decides whether to lower anything.
[ "$1" = -n ] && echo 2
exit 0
STUB

cp bin/iptables bin/ip6tables
chmod +x bin/ip bin/iptables bin/ip6tables bin/awg bin/awg-quick bin/sysctl
PATH="$PWD/bin:$PATH"
IPLOG="$PWD/ip.log"
AWGLOG="$PWD/awg.log"
SYSLOG="$PWD/sysctl.log"
RULES="$PWD/rules"
STATE="$PWD/state"
export PATH IPLOG AWGLOG SYSLOG RULES STATE
: > "$IPLOG"
: > "$AWGLOG"
: > "$SYSLOG"

cat > opt/amnezia/awg/multihop/hop0.conf <<'CONF'
[Interface]
Table = off
PrivateKey = key

[Peer]
PublicKey = exit
Endpoint = 198.51.100.7:51820
AllowedIPs = 0.0.0.0/0, ::/0
CONF

printf "awg set hop0 i1 '<b 0xf1e2d3>'\n" > opt/amnezia/awg/multihop/junk

fail() {
  echo "FAIL: $1"
  exit 1
}

marks() {
  grep -c -- '-j MARK --set-mark 0x51821' "$RULES/mangle.PREROUTING" || true
}

marks6() {
  grep -c -- '-j MARK --set-mark 0x51821' "$RULES/mangle.PREROUTING.6" || true
}

sh hook.sh

grep -q 'awg-quick up' "$AWGLOG" || fail 'the interface was never raised'
if grep -q 'awg syncconf' "$AWGLOG"; then
  fail 'an interface that was not there was resynchronised'
fi
grep -q "awg set hop0 i1" "$AWGLOG" \
  || fail 'the signature packets never reached the interface'

grep -q 'link set dev hop0 mtu 1350' "$IPLOG" \
  || fail "the size was not measured off the link: $(grep 'link set' "$IPLOG")"
grep -q 'route replace default dev hop0 table 51821' "$IPLOG" \
  || fail 'the chain has no default route of its own'
grep -q 'ip -6 route replace unreachable default table 51821' "$IPLOG" \
  || fail 'the second family is not refused'
grep -q 'rule add fwmark 0x51821 lookup main suppress_prefixlength 0' "$IPLOG" \
  || fail 'what the entry has of its own was not kept local'
grep -q 'sysctl -w net.ipv4.conf.hop0.rp_filter=0' "$SYSLOG" \
  || fail 'return traffic would be dropped by reverse path filtering'
grep -q 'sysctl -w net.ipv4.conf.all.rp_filter=0' "$SYSLOG" \
  || fail 'the value in force is the larger of the two: all has to come down'

grep -q 'batch route replace throw 192.0.2.0/24 table 51821' "$IPLOG" \
  && grep -q 'batch route replace throw 2.72.0.0/13 table 51821' "$IPLOG" \
  || fail 'what leaves from the entry still goes on to the exit'

[ "$(marks)" = 2 ] || fail "two addresses, $(marks) rules"
[ "$(marks6)" = 2 ] || fail "two IPv6 addresses, $(marks6) rules"
for address in fd42:1:2::a08:102 fd42:1:2::a08:105; do
  grep -q -- "-s $address " "$RULES/mangle.PREROUTING.6" \
    || fail "$address leaves from the entry"
done
if grep -q CONNMARK "$RULES/mangle.PREROUTING.6"; then
  fail 'a connection of the second family is let back out'
fi
grep -q 'SNAT --to-source 10.9.0.7' "$RULES/nat.POSTROUTING" \
  || fail 'the source of what leaves for the exit is not rewritten'
[ "$(wc -l < "$RULES/iprule.4")" = 2 ] || fail 'the first family has no pair of rules'
[ "$(wc -l < "$RULES/iprule.6")" = 2 ] || fail 'the second family has no pair of rules'

# A restart of the container: the stock entrypoint runs again and so does this.
: > "$AWGLOG"
sh hook.sh
grep -q 'awg syncconf' "$AWGLOG" \
  || fail 'an interface already up was taken down instead of resynchronised'
if grep -q 'awg-quick up' "$AWGLOG"; then
  fail 'the interface was raised on top of itself'
fi
[ "$(marks)" = 2 ] || fail "a restart doubled the rules: $(marks)"
[ "$(marks6)" = 2 ] || fail "a restart doubled the IPv6 rules: $(marks6)"
[ "$(wc -l < "$RULES/iprule.4")" = 2 ] || fail 'a restart doubled the routing rules'

# The set of marked accesses changes: the old rules go, the new ones come.
: > "$IPLOG"
sh hook2.sh
grep -q 'route flush table 51821 type throw' "$IPLOG" \
  || fail 'the ranges that left from the entry were left behind'
if grep -q 'batch ' "$IPLOG"; then
  fail 'a chain with nothing to keep laid ranges'
fi
[ "$(marks)" = 1 ] || fail "the old rules were left behind: $(marks)"
grep -q -- '-s 10.8.1.9 ' "$RULES/mangle.PREROUTING" \
  || fail 'the address that was added is not marked'
if grep -q -- '-s 10.8.1.2 ' "$RULES/mangle.PREROUTING"; then
  fail 'the address that was taken out is still marked'
fi
[ "$(marks6)" = 0 ] || fail "the old IPv6 rules were left behind: $(marks6)"
[ "$(wc -l < "$RULES/iprule.4")" = 2 ] || fail 'the routing rules grew with the set'

# The machine running this may have an ip6tables of its own, under sbin.
PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep -v sbin | paste -sd: -)
rm bin/ip6tables
sh hook.sh || fail 'an image without ip6tables refused the hook'
[ "$(marks)" = 2 ] || fail "without ip6tables, $(marks) rules"
''';

/// Run twice, as a container restart does: the second run stops the first Tor.
const String _torScenario = r'''
set -e
mkdir -p bin
fail() { echo "$1" >&2; exit 1; }

cat > bin/ip <<'STUB'
#!/bin/sh
echo '5: awg0    inet 10.8.1.1/24 scope global awg0'
STUB

cat > bin/iptables <<'STUB'
#!/bin/sh
echo "iptables $*" >> "$IPTLOG"
STUB

cat > bin/id <<'STUB'
#!/bin/sh
exit 0
STUB

cat > bin/chown <<'STUB'
#!/bin/sh
exit 0
STUB

cat > bin/tor <<'STUB'
#!/bin/sh
pidfile=$(sed -n 's/^PidFile //p' "$2")
sleep 30 &
echo $! > "$pidfile"
STUB

chmod +x bin/ip bin/iptables bin/id bin/chown bin/tor
PATH="$PWD/bin:$PATH"
export PATH
IPTLOG="$PWD/iptables.log"
export IPTLOG
: > "$IPTLOG"
dir=opt/verqis/tor-onion

sh hook.sh
grep -q '^DNSPort 10.8.1.1:9053 ' "$dir/torrc" || fail 'DNS is not on the tunnel address'
grep -q '^TransPort 10.8.1.1:9040$' "$dir/torrc" || fail 'TCP is not on the tunnel address'
grep -q "^DataDirectory $dir/data$" "$dir/torrc" || fail 'the data directory moved'
grep -q '^AutomapHostsOnResolve 1$' "$dir/torrc" || fail 'names are not mapped on resolve'
grep -q '^AutomapHostsSuffixes .onion$' "$dir/torrc" || fail 'not only .onion is mapped'
grep -q '^VirtualAddrNetworkIPv4 100.127.0.0/16$' "$dir/torrc" || fail 'the virtual network moved'
grep -q '^SocksPort 0$' "$dir/torrc" || fail 'a SOCKS port was left open'
first=$(cat "$dir/tor.pid")
kill -0 "$first" || fail 'Tor did not start'
[ "$(grep -c -- '-A PREROUTING' "$IPTLOG")" = 2 ] || fail 'not two rules'
grep -q -- '-i awg0 -p udp --dport 53 .*--to-ports 9053' "$IPTLOG" || fail 'the lookups do not reach the DNS port'
grep -q -- '-i awg0 -p tcp -d 100.127.0.0/16 .*--to-ports 9040' "$IPTLOG" || fail 'the connections do not reach the transparent port'

: > "$IPTLOG"
sh hook.sh
second=$(cat "$dir/tor.pid")
kill "$second"
[ "$second" != "$first" ] || fail 'Tor was not started again'
if kill -0 "$first" 2>/dev/null; then fail 'the old Tor kept running'; fi
[ "$(grep -c '^User tor' "$dir/torrc")" = 1 ] || fail 'the config grew'
[ "$(grep -c -- '-A PREROUTING' "$IPTLOG")" = 2 ] || fail 'the rules were laid twice'
''';

/// No tunnel interface: SOCKS for the XRay outbound, and no rules at all.
const String _torXrayScenario = r'''
set -e
mkdir -p bin
fail() { echo "$1" >&2; exit 1; }

cat > bin/iptables <<'STUB'
#!/bin/sh
echo "iptables $*" >> "$IPTLOG"
STUB

cat > bin/id <<'STUB'
#!/bin/sh
exit 1
STUB

cat > bin/tor <<'STUB'
#!/bin/sh
pidfile=$(sed -n 's/^PidFile //p' "$2")
sleep 30 &
echo $! > "$pidfile"
STUB

chmod +x bin/iptables bin/id bin/tor
PATH="$PWD/bin:$PATH"
export PATH
IPTLOG="$PWD/iptables.log"
export IPTLOG
: > "$IPTLOG"
dir=opt/verqis/tor-onion

sh hook.sh
grep -q '^SocksPort 127.0.0.1:9050$' "$dir/torrc" || fail 'no SOCKS on loopback'
grep -q 'DNSPort\|TransPort' "$dir/torrc" && fail 'transparent ports without a tunnel'
grep -q "^Log notice file $dir/notice.log$" "$dir/torrc" || fail 'no log to read the bootstrap from'
grep -q '^User tor' "$dir/torrc" && fail 'a user that does not exist'
[ -f "$dir/notice.log" ] || fail 'the log was not started afresh'
kill "$(cat "$dir/tor.pid")" || fail 'Tor did not start'
[ -s "$IPTLOG" ] && fail 'rules were laid without a tunnel'
exit 0
''';
