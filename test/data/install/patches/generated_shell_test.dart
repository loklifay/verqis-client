// Past the deadline each scenario's shell is given: the default 30 s cut a
// scenario short whenever a loaded machine slowed the shell's start.
@Timeout(Duration(minutes: 5))
@TestOn('vm')
library;

import 'package:verqis_client/data/install/patches/access_limits_patch.dart';
import 'package:verqis_client/data/install/patches/ipv6_patch.dart';
import 'package:verqis_client/data/install/patches/isolation_patch.dart';
import 'package:verqis_client/data/install/patches/key_expiry_patch.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/access_limit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../posix_shell.dart';
import 'shell_patch_harness.dart';

/// Runs the generated shell in a sandbox rooted at a directory. `awg`,
/// `awg-quick` and `tc` are stubs each scenario writes.
void main() {
  final String? shell = posixShell();

  group('the shell the patches generate', () {
    final exercise = shellSandbox(shell);

    test('the volume sweep counts, resets and stops an access', () async {
      final files = await filesOf(
        const AccessLimitsPatch(),
        encodeAccessLimits({
          _peerKey: (
            limit: const AccessLimit(quotaBytes: 1000),
            addresses: ['10.8.1.2'],
          ),
        }),
      );

      await exercise(_sweepScenario, {
        'sweep.sh': rooted(files[AccessLimitsPatch.sweepPath]!),
      });
    }, skip: shellSkip(shell));

    test('the volume sweep counts an ephemeral peer under its owner', () async {
      final files = await filesOf(
        const AccessLimitsPatch(),
        encodeAccessLimits({
          _peerKey: (
            limit: const AccessLimit(quotaBytes: 1000000),
            addresses: ['10.8.1.2'],
          ),
        }),
      );

      await exercise(_foldedSweepScenario, {
        'sweep.sh': rooted(files[AccessLimitsPatch.sweepPath]!),
      });
    }, skip: shellSkip(shell));

    test('the volume sweep stops every access exhausted in one tick', () async {
      final files = await filesOf(
        const AccessLimitsPatch(),
        encodeAccessLimits({
          for (final (key, address) in [
            (_peerKey, '10.8.1.2'),
            (_otherKey, '10.8.1.3'),
          ])
            key: (
              limit: const AccessLimit(quotaBytes: 1000),
              addresses: [address],
            ),
        }),
      );

      await exercise(_bothExhaustedScenario, {
        'sweep.sh': rooted(files[AccessLimitsPatch.sweepPath]!),
      });
    }, skip: shellSkip(shell));

    test('the deadline sweep takes one peer and leaves the other', () async {
      final files = await filesOf(
        const KeyExpiryPatch(),
        encodeKeyExpiry({_peerKey: DateTime.utc(2020)}),
      );

      await exercise(_expiryScenario, {'sweep.sh': rooted(files['hook']!)});
    }, skip: shellSkip(shell));

    test('a sweep keeps what a client wrote while it waited', () async {
      final files = await filesOf(
        const KeyExpiryPatch(),
        encodeKeyExpiry({_peerKey: DateTime.utc(2020)}),
      );

      await exercise(_waitingSweepScenario, {
        'sweep.sh': rooted(files['hook']!),
      });
    }, skip: shellSkip(shell));

    test('the shaping lays a class and a filter per family', () async {
      final files = await filesOf(
        const AccessLimitsPatch(),
        encodeAccessLimits({
          _peerKey: (
            limit: const AccessLimit(rateKbits: 20000),
            addresses: ['10.8.1.2', 'fd42::2'],
          ),
        }),
      );

      await exercise(_rateScenario, {
        'rate.sh': rooted(files[AccessLimitsPatch.ratePath]!),
      });
    }, skip: shellSkip(shell));

    test('the isolation cuts both families whatever hook runs first', () async {
      Future<String> isolating(List<String> addresses) async => (await filesOf(
        const IsolationPatch(),
        encodeIsolatedAddresses(addresses),
      ))['hook']!;
      final ipv6 = await filesOf(const Ipv6Patch(), {
        Ipv6Patch.prefixKey: 'fd42:1:2',
      });

      await exercise(_isolationScenario, {
        'both.sh': await isolating(['10.8.1.2', 'fd42:1:2::a08:102']),
        'first.sh': await isolating(['10.8.1.2']),
        'ipv6.sh': ipv6['hook']!,
      });
    }, skip: shellSkip(shell));

    test('the XRay sweep counts by mark and holds rather than drops', () async {
      final files = await filesOf(
        const AccessLimitsPatch(),
        encodeAccessLimits({
          _xrayClient: (
            limit: const AccessLimit(quotaBytes: 1000),
            addresses: [],
          ),
        }),
        docker: DockerContainer.xray,
      );

      await exercise(_markedSweepScenario, {
        'sweep.sh': rooted(files[AccessLimitsPatch.sweepPath]!),
      });
    }, skip: shellSkip(shell));

    test('the XRay rules count and shape by the mark of a client', () async {
      final files = await filesOf(
        const AccessLimitsPatch(),
        encodeAccessLimits({
          _xrayClient: (
            limit: const AccessLimit(rateKbits: 8000),
            addresses: [],
          ),
        }),
        docker: DockerContainer.xray,
      );

      await exercise(_markedRateScenario, {
        'rate.sh': rooted(files[AccessLimitsPatch.ratePath]!),
      });
    }, skip: shellSkip(shell));
  });
}

const String _peerKey = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';
const String _otherKey = 'QwErTy1UiOpAsDfGhJkLzXcVbNm0987654321QwErT=';
const String _xrayClient = '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31';

/// Everything the stubs and the tunnel config have in common, so that a
/// scenario is only what it is about.
const String _preamble = r'''
set -e
mkdir -p bin opt/amnezia/awg opt/verqis/access-limits opt/verqis/key-expiry

cat > bin/awg <<'STUB'
#!/bin/sh
# awg show <interface> transfer, and a log of everything else.
case "$3" in
  transfer) cat "$COUNTERS" ;;
  *) echo "awg $*" >> "$AWGLOG" ;;
esac
STUB

cat > bin/awg-quick <<'STUB'
#!/bin/sh
# awg-quick strip <config>
grep -v '^#' "$2"
STUB

cat > bin/tc <<'STUB'
#!/bin/sh
echo "tc $*" >> "$TCLOG"
STUB

chmod +x bin/awg bin/awg-quick bin/tc
PATH="$PWD/bin:$PATH"
export PATH
AWGLOG="$PWD/awg.log"
TCLOG="$PWD/tc.log"
export AWGLOG TCLOG
: > "$AWGLOG"
: > "$TCLOG"

cat > opt/amnezia/awg/awg0.conf <<CONF
[Interface]
PrivateKey = server
ListenPort = 51820

[Peer]
PublicKey = KEY_ONE
PresharedKey = psk
AllowedIPs = 10.8.1.2/32

[Peer]
PublicKey = KEY_TWO
AllowedIPs = 10.8.1.3/32
CONF

config=opt/amnezia/awg/awg0.conf

fail() {
  echo "FAIL: $1"
  exit 1
}
''';

/// The volume half: counters that climb and restart, silence, ceiling, period.
final String _sweepScenario =
    '''
${_preamble.replaceAll('KEY_ONE', _peerKey).replaceAll('KEY_TWO', _otherKey)}
key='$_peerKey'
other='$_otherKey'
dir=opt/verqis/access-limits
COUNTERS="\$PWD/counters"
export COUNTERS

# No trailing newline on purpose: `while read` returns false on a line without
# one, and a sweep that skipped it would count nothing at all.
printf '%s 1000 month 0 10.8.1.2' "\$key" > "\$dir/limits"

counters() {
  printf '%s\\t%s\\t%s\\n' "\$key" "\$1" "\$2" > "\$COUNTERS"
  printf '%s\\t0\\t0\\n' "\$other" >> "\$COUNTERS"
}

state() {
  awk -v k="\$key" '\$1 == k { print \$2 " " \$3 " " \$6 }' "\$dir/state"
}

counters 100 50
sh sweep.sh
[ "\$(state)" = "150 150 0" ] || fail "a first tick counts what is there: \$(state)"

counters 200 100
sh sweep.sh
[ "\$(state)" = "300 300 0" ] || fail "a second tick counts the difference: \$(state)"

counters 10 5
sh sweep.sh
[ "\$(state)" = "315 15 0" ] || fail "a restarted interface adds it whole: \$(state)"

COUNTERS=/dev/null sh sweep.sh
[ "\$(state)" = "315 15 0" ] || fail "silence is not a reset: \$(state)"

mkdir -p noclock
printf '#!/bin/sh\\nexit 1\\n' > noclock/date
chmod +x noclock/date
counters 20 5
PATH="\$PWD/noclock:\$PATH" sh sweep.sh
[ "\$(state)" = "315 15 0" ] || fail "a clock that cannot be read changes nothing: \$(state)"

counters 700 5
sh sweep.sh
grep -q "^#PublicKey = \$key" "\$config" || fail 'the exhausted peer is still let in'
grep -q "^PublicKey = \$other" "\$config" || fail 'the other peer was touched'
grep -q 'syncconf' "\$AWGLOG" || fail 'the interface was not resynchronised'
[ "\$(awk -v k="\$key" '\$1 == k { print (\$6 > 0) }' "\$dir/state")" = 1 ] \\
  || fail 'the access was not marked exhausted'

before=\$(md5sum < "\$config")
counters 700 5
sh sweep.sh
[ "\$(md5sum < "\$config")" = "\$before" ] || fail 'the config was edited twice'

awk -v k="\$key" '{ if (\$1 == k) \$4 = "202501"; print }' "\$dir/state" \\
  > "\$dir/rolled"
mv "\$dir/rolled" "\$dir/state"
counters 700 5
sh sweep.sh
[ "\$(awk -v k="\$key" '\$1 == k { print \$2 }' "\$dir/state")" = 0 ] \\
  || fail 'a new period did not start the count again'
grep -q "^#PublicKey = \$key" "\$config" \\
  || fail 'a new period let the access back in by itself'

sed -e 's/^#//' "\$config" > "\$config.back"
mv "\$config.back" "\$config"
printf '%s 100000 month 0 10.8.1.2\\n' "\$key" > "\$dir/limits"
counters 700 5
sh sweep.sh
[ "\$(awk -v k="\$key" '\$1 == k { print \$6 }' "\$dir/state")" = 0 ] \\
  || fail 'the mark stayed after the access was let back in'

[ -s "\$dir/swept" ] || fail 'the sweep left no stamp'
''';

/// A session on a post-quantum key runs on an ephemeral peer the quota must see.
final String _foldedSweepScenario =
    '''
${_preamble.replaceAll('KEY_ONE', _peerKey).replaceAll('KEY_TWO', _otherKey)}
key='$_peerKey'
ephemeral='EPHEMERALKEY0000000000000000000000000000000='
dir=opt/verqis/access-limits
ledger=opt/verqis/pqpsk.ledger
COUNTERS="\$PWD/counters"
export COUNTERS

printf '%s 1000000 month 0 10.8.1.2\\n' "\$key" > "\$dir/limits"

state() {
  awk -v k="\$key" '\$1 == k { print \$2 " " \$3 }' "\$dir/state"
}

printf 'ephemeral %s %s\\n' "\$ephemeral" "\$key" > "\$ledger"
printf '%s\\t10\\t10\\n%s\\t100\\t50\\n' "\$key" "\$ephemeral" > "\$COUNTERS"
sh sweep.sh
[ "\$(state)" = "170 170" ] || fail "the ephemeral peer counts under its owner: \$(state)"

printf 'retired %s 90 45\\n' "\$key" > "\$ledger"
printf '%s\\t10\\t10\\n' "\$key" > "\$COUNTERS"
sh sweep.sh
[ "\$(state)" = "170 155" ] || fail "a peer gone with its last moment is not a restart: \$(state)"

printf '%s\\t20\\t20\\n' "\$key" > "\$COUNTERS"
sh sweep.sh
[ "\$(state)" = "190 175" ] || fail "counting goes on from there: \$(state)"
''';

/// The second access is asked about the config the first one's shut-out left.
final String _bothExhaustedScenario =
    '''
${_preamble.replaceAll('KEY_ONE', _peerKey).replaceAll('KEY_TWO', _otherKey)}
key='$_peerKey'
other='$_otherKey'
dir=opt/verqis/access-limits
COUNTERS="\$PWD/counters"
export COUNTERS

printf '%s 1000 month 0 10.8.1.2\\n%s 1000 month 0 10.8.1.3\\n' "\$key" "\$other" \\
  > "\$dir/limits"
printf '%s\\t900\\t200\\n%s\\t2000\\t0\\n' "\$key" "\$other" > "\$COUNTERS"
sh sweep.sh

grep -q "^#PublicKey = \$key" "\$config" || fail 'the first peer is still let in'
grep -q "^#PublicKey = \$other" "\$config" || fail 'the second peer is still let in'
[ "\$(grep -c syncconf "\$AWGLOG")" = 1 ] \\
  || fail 'the interface was not resynchronised exactly once'
[ ! -e "\$dir/live" ] || fail 'the sweep left its reading of the config behind'
''';

/// `flock` stands for the wait: a client revokes the other peer before the
/// sweep's edit, and the interface is given what stands after its own wait.
final String _waitingSweepScenario =
    '''
${_preamble.replaceAll('KEY_ONE', _peerKey).replaceAll('KEY_TWO', _otherKey)}
key='$_peerKey'
other='$_otherKey'
dir=opt/verqis/key-expiry
LATE=opt/amnezia/awg/late
export config other LATE

cat > bin/flock <<'STUB'
#!/bin/sh
if [ -e "\$LATE" ]; then
  echo '# after the wait' >> "\$config"
else
  grep -v "\$other" "\$config" > "\$config.client"
  mv "\$config.client" "\$config"
  : > "\$LATE"
fi
STUB
cat > bin/awg <<'STUB'
#!/bin/sh
cp "\$3" synced
STUB
cat > bin/awg-quick <<'STUB'
#!/bin/sh
cat "\$2"
STUB
chmod +x bin/flock bin/awg bin/awg-quick

printf '%s %s\\n' 1577836800 "\$key" > "\$dir/schedule"
sh sweep.sh

grep -q "^#PublicKey = \$key" "\$config" || fail 'the expired peer is still let in'
grep -q "\$other" "\$config" && fail 'the revoked peer came back'
grep -q 'after the wait' synced || fail 'the interface was given an older reading'
exit 0
''';

/// One line and no trailing newline, which `while read` skips.
final String _expiryScenario =
    '''
${_preamble.replaceAll('KEY_ONE', _peerKey).replaceAll('KEY_TWO', _otherKey)}
key='$_peerKey'
other='$_otherKey'
dir=opt/verqis/key-expiry
COUNTERS=/dev/null
export COUNTERS

printf '%s %s' 1577836800 "\$key" > "\$dir/schedule"
sh sweep.sh

grep -q "^#PublicKey = \$key" "\$config" || fail 'the expired peer is still let in'
grep -q "^PublicKey = \$other" "\$config" || fail 'a live peer was taken away'
grep -q 'syncconf' "\$AWGLOG" || fail 'the interface was not resynchronised'
[ -s "\$dir/swept" ] || fail 'the sweep left no stamp'

before=\$(md5sum < "\$config")
: > "\$AWGLOG"
sh sweep.sh
[ "\$(md5sum < "\$config")" = "\$before" ] || fail 'the second run edited the file again'
grep -q 'syncconf' "\$AWGLOG" && fail 'the second run resynchronised the interface'

printf '%s %s\\n' 4102444800 "\$other" > "\$dir/schedule"
sh sweep.sh
grep -q "^PublicKey = \$other" "\$config" || fail 'a deadline still to come was acted on'
''';

/// Both stubs keep `FORWARD` in a file and refuse an address of the other
/// family, as the real ones do.
const String _isolationScenario = r'''
set -e
mkdir -p bin chains

cat > bin/iptables <<'STUB'
#!/bin/sh
own=${0##*/}
rules="$CHAINS/$own"
table=filter
if [ "$1" = -t ]; then table=$2; shift 2; fi
verb=$1
chain=$2
shift 2
if [ "$table/$chain" != filter/FORWARD ]; then
  [ "$verb" != -C ]
  exit
fi
[ "$verb" != -I ] || shift
for word in "$@"; do
  case "$own:$word" in
    iptables:fd*|ip6tables:10.*) exit 2 ;;
  esac
done
case "$verb" in
  -I) { echo "$*"; cat "$rules"; } > "$rules.new"; mv "$rules.new" "$rules" ;;
  -A) echo "$*" >> "$rules" ;;
  -C) grep -qxF -e "$*" "$rules" ;;
  -D) sed -i "$1d" "$rules" ;;
  -L) awk '{ print NR, $0 }' "$rules" ;;
esac
STUB
cp bin/iptables bin/ip6tables
printf '#!/bin/sh\nexit 0\n' > bin/ip
cp bin/ip bin/sysctl
chmod +x bin/*

PATH="$PWD/bin:$PATH"
CHAINS="$PWD/chains"
export PATH CHAINS

fail() {
  echo "FAIL: $1"
  exit 1
}

stock() {
  echo '-i awg0 -j ACCEPT' > chains/iptables
  : > chains/ip6tables
}

# The two directions stand above whatever lets the whole tunnel through.
cut_off() {
  sed '/^-i awg0 -j ACCEPT$/q' "chains/$1" > above
  grep -qx -e "-i awg0 -o awg0 -s $2 .*-j DROP" above || fail "$3: from $2"
  grep -qx -e "-i awg0 -o awg0 -d $2 .*-j DROP" above || fail "$3: to $2"
  [ "$(grep -c -e '-j DROP' "chains/$1")" = 2 ] || fail "$3: rules of $1 piled up"
}

stock
sh both.sh
sh ipv6.sh
cut_off iptables 10.8.1.2 'before the IPv6 hook'
cut_off ip6tables fd42:1:2::a08:102 'before the IPv6 hook'

stock
sh ipv6.sh
sh both.sh
sh both.sh
cut_off iptables 10.8.1.2 'after the IPv6 hook'
cut_off ip6tables fd42:1:2::a08:102 'after the IPv6 hook'

# The access lost its second address.
sh first.sh
cut_off iptables 10.8.1.2 'one family left'
grep -q -e '-j DROP' chains/ip6tables && fail 'a rule of the lost address stayed'

# The machine running this may have an ip6tables of its own, under sbin.
PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep -v sbin | paste -sd: -)
stock
rm bin/ip6tables
sh both.sh || fail 'an image without ip6tables refused the hook'
cut_off iptables 10.8.1.2 'without ip6tables'
''';

/// The shaping half. A stub `tc` has no kernel, so only the commands are checked.
final String _rateScenario =
    '''
${_preamble.replaceAll('KEY_ONE', _peerKey).replaceAll('KEY_TWO', _otherKey)}
key='$_peerKey'
dir=opt/verqis/access-limits

printf '%s 0 month 20000 10.8.1.2 fd42::2' "\$key" > "\$dir/limits"
sh rate.sh

grep -q 'qdisc add dev awg0 root handle 1: htb' "\$TCLOG" || fail 'no root qdisc'
grep -q 'match ip dst 10.8.1.2/32' "\$TCLOG" || fail 'no filter for IPv4'
grep -q 'match ip6 dst fd42::2/128' "\$TCLOG" || fail 'no filter for IPv6'
grep -q 'parent ffff:' "\$TCLOG" || fail 'nothing holds the upstream back'
grep -q 'police rate 20000kbit' "\$TCLOG" || fail 'the upstream is not policed'
grep -q 'parent 1:1 classid 1:10 htb rate 20000kbit ceil 20000kbit' "\$TCLOG" \\
  || fail 'the access may borrow past its own speed'
grep -q 'parent 1: classid 1:1 htb rate 10gbit ceil 10gbit' "\$TCLOG" \\
  || fail 'no ceiling class without a ceiling'
grep -q 'parent 1:1 classid 1:2 htb rate 10gbit ceil 10gbit' "\$TCLOG" \\
  || fail 'no default class without a ceiling'
grep -q 'qdisc add dev awg0 root handle 1: htb default 2' "\$TCLOG" \\
  || fail 'what no filter names is not sent to the default class'

# Running it again rebuilds the same tree rather than adding to it.
: > "\$TCLOG"
sh rate.sh
[ "\$(grep -c 'classid 1:10' "\$TCLOG")" = 1 ] || fail 'the class was added twice'

# A ceiling on the container is the parent of every other class, and one
# policer upstream that every filter names.
: > "\$TCLOG"
printf '100000\\n' > "\$dir/ceiling"
sh rate.sh
grep -q 'classid 1:1 htb rate 100000kbit ceil 100000kbit' "\$TCLOG" || fail 'no ceiling class'
grep -q 'parent 1:1 classid 1:2 htb rate 100000kbit ceil 100000kbit' "\$TCLOG" \\
  || fail 'the default class may pass the ceiling'
grep -q 'parent 1:1 classid 1:10' "\$TCLOG" || fail 'the access hangs off the root'
grep -q 'parent 1:1 classid 1:2 ' "\$TCLOG" || fail 'no default class under the ceiling'
grep -q 'tc actions add action police rate 100000kbit' "\$TCLOG" \\
  || fail 'the shared policer was never created'
grep -q 'conform-exceed pipe action police index 1' "\$TCLOG" \\
  || fail 'the access does not chain into the shared policer'

# An access with no speed of its own is still held to the ceiling.
: > "\$TCLOG"
printf '%s 0 month 0 10.8.1.9\\n' "\$key" > "\$dir/limits"
sh rate.sh
grep -q 'match u32 0 0 action police index 1' "\$TCLOG" \\
  || fail 'nothing catches what no filter named'

# A ceiling alone, with no limits file at all, still builds the tree.
: > "\$TCLOG"
rm -f "\$dir/limits"
sh rate.sh
grep -q 'classid 1:1 htb rate 100000kbit' "\$TCLOG" || fail 'a ceiling alone built nothing'

# The machine running this may have a tc of its own, under sbin.
PATH=\$(printf '%s' "\$PATH" | tr ':' '\\n' | grep -v sbin | paste -sd: -)

# A container without tc and without a way to fetch it changes nothing rather
# than failing the start.
: > "\$TCLOG"
rm -f bin/tc
sh rate.sh || fail 'a container without tc refused to come up'
[ ! -s "\$TCLOG" ] || fail 'something was laid down without tc'

# A container made again comes back off the image, without the package: the
# hook is what puts it back, and then lays the classes down as usual.
BIN="\$PWD/bin"
APKLOG="\$PWD/apk.log"
export BIN APKLOG
: > "\$APKLOG"
cat > bin/apk <<'STUB'
#!/bin/sh
echo "apk \$*" >> "\$APKLOG"
cat > "\$BIN/tc" <<'TC'
#!/bin/sh
echo "tc \$*" >> "\$TCLOG"
TC
chmod +x "\$BIN/tc"
STUB
chmod +x bin/apk

sh rate.sh
grep -q 'add --no-cache iproute2' "\$APKLOG" || fail 'tc was never fetched'
grep -q 'classid 1:1 htb rate 100000kbit' "\$TCLOG" \\
  || fail 'nothing was laid down once tc was there'

# A container that only counts never asks for the package: the volume half
# needs no tc at all, and a fetch at every start would be a fetch for nothing.
: > "\$APKLOG"
: > "\$TCLOG"
rm -f bin/tc
printf '0\\n' > "\$dir/ceiling"
printf '%s 500 month 0 10.8.1.2\\n' "\$key" > "\$dir/limits"
sh rate.sh
[ ! -s "\$APKLOG" ] || fail 'a container that only counts asked for tc'
[ ! -s "\$TCLOG" ] || fail 'something was laid down without tc'
''';

/// A deleted jump fails, as it does once gone, or the delete loops never end.
/// One of the three clients was issued before marks existed.
const String _markedPreamble = r'''
set -e
mkdir -p bin opt/amnezia/xray opt/verqis/access-limits

cat > bin/iptables-save <<'STUB'
#!/bin/sh
cat "$COUNTERS"
STUB

cat > bin/iptables <<'STUB'
#!/bin/sh
echo "iptables $*" >> "$IPTLOG"
case "$*" in
  -D*|"-t mangle -D"*) exit 1 ;;
esac
exit 0
STUB

cat > bin/tc <<'STUB'
#!/bin/sh
echo "tc $*" >> "$TCLOG"
STUB

cat > bin/ip <<'STUB'
#!/bin/sh
echo 'default via 172.17.0.1 dev eth0'
STUB

chmod +x bin/iptables-save bin/iptables bin/tc bin/ip
PATH="$PWD/bin:$PATH"
export PATH
IPTLOG="$PWD/iptables.log"
TCLOG="$PWD/tc.log"
export IPTLOG TCLOG
: > "$IPTLOG"
: > "$TCLOG"

one=4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31
two=9d2e7a10-3b4c-4f5e-8a6b-7c8d9e0f1a2b
bare=0f1e2d3c-4b5a-4968-8776-655443322110

cat > opt/amnezia/xray/server.json <<JSON
{
  "inbounds": [
    {
      "protocol": "vless",
      "settings": {
        "clients": [
          {"id": "$one", "flow": "xtls-rprx-vision", "fwmark": 1000000000},
          {"id": "$two", "fwmark": 1000000001},
          {"id": "$bare"}
        ]
      }
    }
  ]
}
JSON

dir=opt/verqis/access-limits

fail() {
  echo "FAIL: $1"
  exit 1
}
''';

/// The volume half of XRay: an access that runs out is held by its mark.
const String _markedSweepScenario =
    _markedPreamble +
    r'''
COUNTERS="$PWD/counters"
export COUNTERS

# No trailing newline on purpose: `while read` returns false on a line without
# one, and a sweep that skipped it would count nothing at all.
printf '%s 1000 month 0' "$one" > "$dir/limits"

counters() {
  {
    echo '*filter'
    echo ':OUTPUT ACCEPT [0:0]'
    echo "[3:$1] -A AMN_LIMITS_OUT -m mark --mark 0x3b9aca00 -m comment --comment $one"
    echo "[2:$2] -A AMN_LIMITS_IN -m connmark --mark 0x3b9aca00 -m comment --comment $one"
    echo "[9:999] -A AMN_LIMITS_OUT -m mark --mark 0x3b9aca01 -m comment --comment $two"
    echo '[0:0] -A AMN_LIMITS_OUT -j AMN_HOLD_OUT'
    echo 'COMMIT'
  } > "$COUNTERS"
}

state() {
  awk -v k="$one" '$1 == k { print $2 " " $3 " " $6 }' "$dir/state"
}

counters 100 50
sh sweep.sh
[ "$(state)" = "150 150 0" ] || fail "a first tick counts both ways: $(state)"

counters 200 100
sh sweep.sh
[ "$(state)" = "300 300 0" ] || fail "a second tick counts the difference: $(state)"

counters 10 5
sh sweep.sh
[ "$(state)" = "315 15 0" ] || fail "rules laid again add it whole: $(state)"

COUNTERS=/dev/null sh sweep.sh
[ "$(state)" = "315 15 0" ] || fail "no rules yet is not a reset: $(state)"

: > "$IPTLOG"
counters 700 5
sh sweep.sh
grep -qF -- '-A AMN_HOLD_OUT -m mark --mark 1000000000 -j DROP' "$IPTLOG" \
  || fail 'the exhausted access is not held on the way out'
grep -qF -- '-A AMN_HOLD_IN -m connmark --mark 1000000000 -j DROP' "$IPTLOG" \
  || fail 'the exhausted access is not held on the way in'
grep -q '1000000001' "$IPTLOG" && fail 'an access with no limit was held'
grep -q "$one" opt/amnezia/xray/server.json \
  || fail 'the client was taken out of the inbound'

awk -v k="$one" '{ if ($1 == k) $4 = "202501"; print }' "$dir/state" \
  > "$dir/rolled"
mv "$dir/rolled" "$dir/state"
: > "$IPTLOG"
counters 700 5
sh sweep.sh
[ "$(awk -v k="$one" '$1 == k { print $2 }' "$dir/state")" = 0 ] \
  || fail 'a new period did not start the count again'
grep -q 'mark 1000000000 -j DROP' "$IPTLOG" \
  || fail 'a new period let the access back in by itself'

echo "$one" > "$dir/release"
printf '%s 100000 month 0\n' "$one" > "$dir/limits"
: > "$IPTLOG"
counters 700 5
sh sweep.sh
[ "$(awk -v k="$one" '$1 == k { print $6 }' "$dir/state")" = 0 ] \
  || fail 'a released access is still marked exhausted'
grep -q 'DROP' "$IPTLOG" && fail 'a released access is still held'
[ -e "$dir/release" ] && fail 'the release was not taken'

[ -s "$dir/swept" ] || fail 'the sweep left no stamp'
''';

/// The rules half of XRay: counting by mark, replies marked, `tc` keyed on it.
const String _markedRateScenario =
    _markedPreamble +
    r'''
printf '%s 0 month 8000\n%s 1000 month 0\n%s 0 month 4000' \
  "$one" "$two" "$bare" > "$dir/limits"
sh rate.sh

grep -qF -- '-t mangle -A OUTPUT -m mark ! --mark 0 -j CONNMARK --save-mark' \
  "$IPTLOG" || fail 'the mark is not saved on the connection'
grep -qF -- '-I OUTPUT 1 -j AMN_LIMITS_OUT' "$IPTLOG" \
  || fail 'nothing sends the way out through the counting'
grep -qF -- '-I INPUT 1 -j AMN_LIMITS_IN' "$IPTLOG" \
  || fail 'nothing sends the way in through the counting'
grep -qF -- "-A AMN_LIMITS_OUT -m mark --mark 1000000000 -m comment --comment $one" \
  "$IPTLOG" || fail 'the first access is not counted out'
grep -qF -- "-A AMN_LIMITS_IN -m connmark --mark 1000000001 -m comment --comment $two -m conntrack --ctdir REPLY" \
  "$IPTLOG" || fail 'the second access is not counted in, by its replies alone'
grep -q "$bare" "$IPTLOG" && fail 'a client without a mark got a rule'

grep -q 'qdisc add dev eth0 root handle 1: htb' "$TCLOG" || fail 'no root qdisc'
grep -q 'action connmark continue' "$TCLOG" \
  || fail 'replies reach the filters without their mark'
grep -q 'parent 1: protocol all prio 2 handle 1000000000 fw flowid 1:10' \
  "$TCLOG" || fail 'the way out is not queued by mark'
grep -q 'parent ffff: protocol all prio 2 handle 1000000000 fw action police rate 8000kbit' \
  "$TCLOG" || fail 'the way in is not policed by mark'
grep -q 'handle 1000000001' "$TCLOG" && fail 'an access with no speed was shaped'

# Running it again tears down what the first run laid before laying it again.
: > "$IPTLOG"
: > "$TCLOG"
sh rate.sh
grep -qF -- '-D OUTPUT -j AMN_LIMITS_OUT' "$IPTLOG" || fail 'the old jump stayed'
[ "$(grep -c 'classid 1:10 ' "$TCLOG")" = 1 ] || fail 'the class was added twice'

# A ceiling is one policer on the way in that every access chains into.
: > "$TCLOG"
printf '100000\n' > "$dir/ceiling"
sh rate.sh
grep -q 'classid 1:1 htb rate 100000kbit' "$TCLOG" || fail 'no ceiling class'
grep -q 'conform-exceed pipe action police index 1' "$TCLOG" \
  || fail 'the access does not chain into the shared policer'
grep -q 'prio 9 u32 match u32 0 0 action police index 1' "$TCLOG" \
  || fail 'nothing catches what no filter named'

# A quota alone counts and shapes nothing.
: > "$TCLOG"
: > "$IPTLOG"
rm -f "$dir/ceiling"
printf '%s 1000 month 0\n' "$two" > "$dir/limits"
sh rate.sh
grep -q 'AMN_LIMITS_OUT -m mark --mark 1000000001' "$IPTLOG" \
  || fail 'a quota alone is not counted'
grep -q 'htb' "$TCLOG" && fail 'a quota alone built a tree'
exit 0
''';
