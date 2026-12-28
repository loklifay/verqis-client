// Past the deadline each scenario's shell is given: the default 30 s cut a
// scenario short whenever a loaded machine slowed the shell's start.
@Timeout(Duration(minutes: 5))
@TestOn('vm')
library;

import 'package:verqis_client/data/install/patches/warp_exit_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/install/warp_route.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/checked_service.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../posix_shell.dart';
import '../../ssh/fake_ssh_session.dart';
import 'shell_patch_harness.dart';

void main() {
  final String? shell = posixShell();

  group('the shell the patches generate', () {
    final exercise = shellSandbox(shell);

    for (final docker in [DockerContainer.xray, DockerContainer.awg2]) {
      test(
        'WARP is registered once, with the key made on ${docker.wireName}',
        () async {
          await exercise(_warpRegistrationScenario, {
            'register.sh': rooted(WarpExitPatch.registrationScriptFor(docker)),
          });
        },
        skip: shellSkip(shell),
      );
    }

    test('WARP on AmneziaWG catches names and comes back alike', () async {
      final paths = warpPathsOf(DockerContainer.awg2);
      final session = FakeSshSession()
        ..answer('warp_tools=', stdout: 'warp_tools=ready\n')
        ..answer('awg genkey', stdout: 'warp_reg=done\n')
        ..containerFiles[paths.account] =
            '{"config":{"client_id":"YWJj","peers":[{"public_key":"peer",'
            '"endpoint":{"v4":"162.159.192.7:0","ports":[2408]}}],'
            '"interface":{"addresses":{"v4":"172.16.0.2"}}}}'
        ..containerFiles[paths.privateKey] = 'secret\n';
      final applied = await const WarpExitPatch().apply(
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
          settings: WarpExitPatch.encodeServices(const {
            CheckedService.chatGpt,
          }),
        ),
      );

      await exercise(_warpTunnelScenario, {
        'hook.sh': rooted(applied.containerHook),
        'teardown.sh': rooted(
          WarpExitPatch.tunnelTeardown('amnezia-awg2', DockerContainer.awg2),
        ),
        'stop.sh': rooted(applied.containerStopHook),
        'opt/amnezia/awg/warp/dnsmasq.conf':
            session.containerFiles['${paths.directory}/dnsmasq.conf']!,
        'opt/amnezia/awg/warp/warp0.conf':
            session.containerFiles['${paths.directory}/warp0.conf']!,
      });
    }, skip: shellSkip(shell));
  });
}

/// `xray wg` and the WARP API are stubs, the answer is whatever curl wrote.
const String _warpRegistrationScenario = r'''
set -e
mkdir -p bin

cat > bin/xray <<'STUB'
#!/bin/sh
[ "$1" = wg ] || exit 1
echo 'PrivateKey: cHJpdmF0ZS1rZXk='
echo 'Password (PublicKey): cHVibGljLWtleQ=='
echo 'Hash32: aGFzaA'
STUB

cat > bin/curl <<'STUB'
#!/bin/sh
out=''
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out=$2; shift ;;
    --data) printf '%s' "$2" > body ;;
  esac
  shift
done
code=${CODE:-200}
[ "$code" = 200 ] && echo '{"id":"t.device"}' > "$out"
printf '%s' "$code"
STUB

cat > bin/awg <<'STUB'
#!/bin/sh
case "$1" in
  genkey) echo 'cHJpdmF0ZS1rZXk=' ;;
  pubkey) read -r key; [ "$key" = 'cHJpdmF0ZS1rZXk=' ] && echo 'cHVibGljLWtleQ==' ;;
  *) exit 1 ;;
esac
STUB

chmod +x bin/xray bin/curl bin/awg
PATH="$PWD/bin:$PATH"
export PATH

fail() {
  echo "FAIL: $1"
  exit 1
}

dir=$(sed -n 's/^dir=//p' register.sh)

CODE=429 sh register.sh > out
grep -qx 'warp_reg=refused:429' out || fail "a refusal was not told: $(cat out)"
[ -e "$dir/account.json" ] && fail 'a refusal left an account'
[ -e "$dir/private.key" ] && fail 'a refusal left a key'
[ -e "$dir/account.new" ] && fail 'a refusal left its answer'

sh register.sh > out
grep -qx 'warp_reg=done' out || fail "a registration was not told: $(cat out)"
[ "$(cat "$dir/private.key")" = 'cHJpdmF0ZS1rZXk=' ] \
  || fail 'the private key was not kept'
grep -q '"id":"t.device"' "$dir/account.json" || fail 'the answer was not kept'
grep -q '"key":"cHVibGljLWtleQ=="' body || fail "the public key was not sent: $(cat body)"
grep -q 'cHJpdmF0ZS1rZXk' body && fail 'the private key was sent'
grep -q '"tos":"20[0-9-]*T[0-9:.]*Z"' body || fail "no terms time: $(cat body)"
grep -q '"tunnel_type":"wireguard"' body || fail 'not a WireGuard device'

rm body
sh register.sh > out
grep -qx 'warp_reg=kept' out || fail "a second run registered again: $(cat out)"
[ -e body ] && fail 'a second run asked the API'
exit 0
''';

/// A container without IPv6 and without ip6tables. AmneziaDNS answers only
/// when `DNS_UP` says so. `dnsmasq` is a sleeper whose pid the hook kills.
const String _warpTunnelScenario = r'''
set -e
mkdir -p bin rules state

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
case "$family $*" in
  "4 -o addr show dev awg0") echo "4: awg0    inet 10.8.1.1/24 scope global awg0" ;;
  "4 route get 172.29.172.254")
    if [ -f "$STATE/dns" ]; then echo "172.29.172.254 dev eth1 src 172.29.172.2"
    else echo "172.29.172.254 via 172.17.0.1 dev eth0 src 172.17.0.2"; fi ;;
  *"link show warp0") [ -f "$STATE/warp0" ] || exit 1 ;;
  *"rule add "*) printf '%s\n' "$*" >> "$rules" ;;
  *"rule del "*)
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
STUB

cat > bin/awg-quick <<'STUB'
#!/bin/sh
echo "awg-quick $*" >> "$AWGLOG"
case "$1" in
  up) : > "$STATE/warp0" ;;
  down) rm -f "$STATE/warp0" ;;
  strip) grep -v '^#' "$2" ;;
esac
STUB

cat > bin/sysctl <<'STUB'
#!/bin/sh
echo "sysctl $*" >> "$SYSLOG"
[ "$1" = -n ] && echo 0
exit 0
STUB

cat > bin/ipset <<'STUB'
#!/bin/sh
echo "ipset $*" >> "$SETLOG"
set_file="$STATE/set.$2"
case "$1" in
  create)
    if [ -f "$set_file" ]; then
      grep -q timeout "$set_file.kind" || exit 1
    else
      echo "$*" > "$set_file.kind"
      : > "$set_file"
    fi ;;
  destroy) rm -f "$set_file" "$set_file.kind" ;;
  flush) : > "$set_file" ;;
  add) echo "$3 timeout 86400" >> "$set_file" ;;
  save)
    [ -f "$set_file" ] || exit 1
    sed "s/^/add $2 /" "$set_file" ;;
  restore)
    while read -r verb name rest; do
      [ "$verb" = add ] && echo "$rest" >> "$STATE/set.$name"
    done ;;
  list) [ -f "$set_file" ] || exit 1 ;;
esac
exit 0
STUB

cat > bin/dnsmasq <<'STUB'
#!/bin/sh
echo "dnsmasq $*" >> "$DNSLOG"
for arg in "$@"; do
  case "$arg" in --pid-file=*) pidfile=${arg#--pid-file=} ;; esac
done
sleep 60 &
echo $! > "$pidfile"
STUB

cat > bin/nslookup <<'STUB'
#!/bin/sh
echo "nslookup $*" >> "$LOOKLOG"
case "$*" in *172.29.172.254*) [ -f "$STATE/dns" ] ;; esac
STUB

cat > bin/apk <<'STUB'
#!/bin/sh
echo "apk $*" >> "$APKLOG"
STUB

chmod +x bin/*
PATH="$PWD/bin:$PATH"
IPLOG="$PWD/ip.log"
AWGLOG="$PWD/awg.log"
SYSLOG="$PWD/sysctl.log"
SETLOG="$PWD/ipset.log"
DNSLOG="$PWD/dnsmasq.log"
LOOKLOG="$PWD/nslookup.log"
APKLOG="$PWD/apk.log"
RULES="$PWD/rules"
STATE="$PWD/state"
export PATH IPLOG AWGLOG SYSLOG SETLOG DNSLOG LOOKLOG APKLOG RULES STATE
: > "$AWGLOG"
: > "$SETLOG"
: > "$DNSLOG"
: > "$APKLOG"

dir=opt/amnezia/awg/warp

fail() {
  [ -f "$dir/dnsmasq.pid" ] && kill "$(cat "$dir/dnsmasq.pid")" 2>/dev/null
  [ -f "$dir/saver.pid" ] && kill "$(cat "$dir/saver.pid")" 2>/dev/null
  echo "FAIL: $1"
  exit 1
}

count() {
  grep -c -- "$2" "$RULES/$1" 2>/dev/null || true
}

# A set an earlier hook made, whose entries never expire.
echo 'create verqis-warp4 hash:ip' > "$STATE/set.verqis-warp4.kind"
echo '10.0.0.9' > "$STATE/set.verqis-warp4"

sh hook.sh
grep -q 'destroy verqis-warp4' "$SETLOG" \
  || fail 'a set whose entries never expire was kept'
grep -q 'timeout 86400' "$STATE/set.verqis-warp4.kind" \
  || fail "the set does not let an address expire: $(cat "$STATE/set.verqis-warp4.kind")"
saver=$(cat "$dir/saver.pid")
kill -0 "$saver" 2>/dev/null || fail 'nothing saves the sets now and then'

# dnsmasq answers a name under a chosen one, and the container stops.
ipset add verqis-warp4 104.18.32.47
sh stop.sh
grep -qx 'add verqis-warp4 104.18.32.47 timeout 86400' "$dir/addresses.ipset" \
  || fail "the stop did not save the sets: $(cat "$dir/addresses.ipset" 2>&1)"

grep -q 'awg-quick up' "$AWGLOG" || fail 'the interface was never raised'
[ -s "$APKLOG" ] && fail 'tools already there were fetched again'
[ "$(count mangle.PREROUTING 'match-set verqis-warp4 dst')" = 1 ] \
  || fail 'the set does not mark new connections'
[ "$(count mangle.PREROUTING 'connmark --mark 0x51823')" = 1 ] \
  || fail 'a marked connection does not keep its way'
[ "$(count nat.PREROUTING 'REDIRECT --to-ports 9054')" = 6 ] \
  || fail "six names of ChatGPT, $(count nat.PREROUTING REDIRECT) caught"
grep -q -- '--hex-string |076368617467707403636f6d00|' "$RULES/nat.PREROUTING" \
  || fail 'chatgpt.com is not caught by its name'
[ "$(count nat.POSTROUTING 'MASQUERADE')" = 1 ] \
  || fail 'what leaves for WARP keeps its tunnel address'
[ "$(count mangle.FORWARD 'set-mss 1240')" = 2 ] \
  || fail 'segments are not sized for WARP both ways'
[ "$(wc -l < "$RULES/iprule.4")" = 1 ] || fail 'the mark leads nowhere'
[ -s "$RULES/iprule.6" ] && fail 'the second family was routed without IPv6'
grep -q 'route replace default dev warp0 table 51823' "$IPLOG" \
  || fail 'WARP has no table of its own'
grep -q 'sysctl -w net.ipv4.conf.warp0.rp_filter=0' "$SYSLOG" \
  || fail 'replies through WARP would meet the reverse path filter'
grep -q 'ipset flush verqis-warp4' "$SETLOG" \
  || fail 'a first choice did not start from empty sets'
grep -q -- '--listen-address=10.8.1.1' "$DNSLOG" \
  || fail "the resolver does not listen where the catch delivers: $(cat "$DNSLOG")"
grep -q -- '--server=' "$DNSLOG" && fail 'a silent AmneziaDNS was made the upstream'
first=$(cat "$dir/dnsmasq.pid")
kill -0 "$first" 2>/dev/null || fail 'the resolver is not running'

# A restart of the container: a new namespace without the sets, the same hook
# again, and AmneziaDNS now answers.
: > "$AWGLOG"
: > "$SETLOG"
: > "$DNSLOG"
: > "$STATE/dns"
rm -f "$STATE"/set.*
sh stop.sh
grep -q 'add verqis-warp4 104.18.32.47' "$dir/addresses.ipset" \
  || fail 'a stop before the sets were back wiped the save'
sh hook.sh
grep -qx '104.18.32.47 timeout 86400' "$STATE/set.verqis-warp4" \
  || fail 'a restart lost an address gathered before it'
kill -0 "$saver" 2>/dev/null && fail 'the old saver was left running'
grep -q 'awg syncconf warp0' "$AWGLOG" \
  || fail 'an interface already up was raised again instead of resynchronised'
kill -0 "$first" 2>/dev/null && fail 'the old resolver was left running'
[ "$(count mangle.PREROUTING 'verqis-warp')" = 2 ] || fail 'a restart doubled the marks'
[ "$(count nat.PREROUTING 'verqis-warp')" = 6 ] || fail 'a restart doubled the catch'
[ "$(wc -l < "$RULES/iprule.4")" = 1 ] || fail 'a restart doubled the routing rule'
grep -q 'ipset flush' "$SETLOG" && fail 'the same choice emptied the sets'
grep -q -- '--no-resolv --server=172.29.172.254' "$DNSLOG" \
  || fail "an answering AmneziaDNS was passed over: $(cat "$DNSLOG")"

# A new choice empties what the old one gathered.
echo 'ipset=/netflix.com/verqis-warp4,verqis-warp6' >> "$dir/dnsmasq.conf"
: > "$SETLOG"
sh hook.sh
grep -q 'ipset flush verqis-warp4' "$SETLOG" || fail 'a new choice kept the old addresses'
[ -e "$dir/addresses.ipset" ] && fail 'a new choice kept the saved addresses'
[ -s "$STATE/set.verqis-warp4" ] && fail 'a new choice restored the old addresses'

saver=$(cat "$dir/saver.pid")
sh teardown.sh
kill -0 "$saver" 2>/dev/null && fail 'the saver outlived the removal'
[ -f "$dir/dnsmasq.pid" ] && fail 'the resolver outlived the removal'
[ -e "$dir" ] && fail 'the account outlived the removal'
[ -f "$STATE/warp0" ] && fail 'the interface outlived the removal'
[ "$(count mangle.PREROUTING 'verqis-warp')" = 0 ] || fail 'marks outlived the removal'
[ "$(count nat.PREROUTING 'verqis-warp')" = 0 ] || fail 'the catch outlived the removal'
[ "$(count nat.POSTROUTING 'verqis-warp')" = 0 ] || fail 'the rewrite outlived the removal'
[ "$(count mangle.FORWARD 'verqis-warp')" = 0 ] || fail 'the sizing outlived the removal'
[ -s "$RULES/iprule.4" ] && fail 'the routing rule outlived the removal'
grep -q 'ipset destroy verqis-warp4' "$SETLOG" || fail 'the sets outlived the removal'
exit 0
''';
