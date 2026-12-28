import '../../domain/server/port_forwarding.dart';
import '../ssh/ssh_session.dart';
import 'legacy_names.dart';

/// Every tag in one place, otherwise one patch reads another's rule as foreign.
const String forwardingRuleTag = 'verqis-forward';
const String portRangeRuleTag = 'verqis-portrange';
final List<String> ownRuleTags = [
  for (final label in const [forwardingRuleTag, portRangeRuleTag]) ...{
    label,
    legacyRuleLabelOf(label),
  },
];

enum PortPublisher {
  docker,

  /// Our `iptables` rules and `inet netavark` run in an unset order, which is
  /// fatal for a translation both would make.
  netavark,

  unknown,
}

Future<PortPublisher> portPublisherOn(SshSession session) async {
  final answer = (await session.run(portPublisherProbe)).stdout;
  if (answer.contains('publisher=docker')) return PortPublisher.docker;
  if (answer.contains('publisher=netavark')) return PortPublisher.netavark;
  return PortPublisher.unknown;
}

const String portPublisherProbe =
    'sudo iptables -t nat -S DOCKER > /dev/null 2>&1 && echo publisher=docker '
    '|| { sudo nft list table inet netavark > /dev/null 2>&1 '
    '&& echo publisher=netavark || echo publisher=unknown; }';

const String preroutingRules =
    'sudo iptables -t nat -S PREROUTING 2>/dev/null || true';

/// Deletes tagged rules by line number: replaying `-S` output fails silently
/// on the quoted comment. A tag is matched literally, as it holds addresses.
/// Every tag after the chain is dropped.
const String dropTaggedHelper = r'''
drop_tagged() {
  _table=$1
  _chain=$2
  shift 2
  for _tag in "$@"; do
    attempt=0
    while [ "$attempt" -lt 64 ]; do
      line=$(iptables -t "$_table" -L "$_chain" --line-numbers -n 2>/dev/null \
        | awk -v tag="$_tag" 'index($0, tag) { print $1; exit }')
      [ -n "$line" ] || break
      iptables -t "$_table" -D "$_chain" "$line" 2>/dev/null || break
      attempt=$((attempt + 1))
    done
  done
}
''';

/// [dropTaggedHelper] for the second family, as `drop_tagged6`.
final String dropTagged6Helper = dropTaggedHelper
    .replaceFirst('drop_tagged()', 'drop_tagged6()')
    .replaceAll('iptables -t', 'ip6tables -t');

/// A `drop_tagged` call for the rules of [label] for [container], those an
/// older client tagged included. [suffix] narrows it to one rule,
/// [secondFamily] calls `drop_tagged6`.
String dropTaggedRules(
  String table,
  String chain,
  String label,
  String container, {
  String suffix = '',
  bool secondFamily = false,
}) {
  final tags = [
    for (final tag in ruleTagsOf(label, container)) "'$tag$suffix'",
  ];
  final helper = secondFamily ? 'drop_tagged6' : 'drop_tagged';
  return '$helper $table $chain ${tags.join(' ')}';
}

/// A name as a DNS query carries it, every label after its length and the
/// root last, so that a match ends where the name does: `\x05onion\x00`.
String dnsNameHex(String name) {
  final buffer = StringBuffer();
  for (final label in name.split('.')) {
    if (label.isEmpty) continue;
    buffer.write(label.length.toRadixString(16).padLeft(2, '0'));
    for (final unit in label.toLowerCase().codeUnits) {
      buffer.write(unit.toRadixString(16).padLeft(2, '0'));
    }
  }
  return '${buffer}00';
}

/// Sends a UDP lookup of a name ending in [nameHex], asked through
/// [tunnelInterface] of whatever resolver, to [port] on the address it came
/// in on. A query over TCP is not caught, as a SYN carries no name yet.
String dnsNameRedirect({
  required String tunnelInterface,
  required String nameHex,
  required int port,
  required String comment,
  String binary = 'iptables',
}) =>
    '''
$binary -t nat -A PREROUTING -i $tunnelInterface -p udp --dport 53 \\
  -m string --algo bm --icase --hex-string '|$nameHex|' \\
  -m comment --comment "$comment" -j REDIRECT --to-ports $port''';

/// Whether [rules] hold a rule of [label] for [container] under any tag.
bool hasTaggedRule(
  String rules,
  String label,
  String container, {
  String suffix = '',
}) => ruleTagsOf(label, container).any((tag) => rules.contains('$tag$suffix'));

/// Sets `$address` to the one the published port points at, since the
/// container sits on several networks. Waits, as the hook may run first.
String containerAddressLookup(String container, {int? publishedPort}) {
  const String inspect = r'''docker inspect -f \
    '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' "$container" \
    2>/dev/null | awk '{print $1}' ''';

  final String published =
      '''{ iptables -t nat -S DOCKER 2>/dev/null \\
    | grep -e '-p udp' | grep -e '--dport $publishedPort -j DNAT' \\
    | sed -n 's/.*--to-destination \\([0-9.]*\\):.*/\\1/p'
    nft list table inet netavark 2>/dev/null \\
    | grep -oE 'dnat ip to [0-9.]+:$publishedPort([^0-9]|\$)' \\
    | sed 's/dnat ip to \\([0-9.]*\\):.*/\\1/'; } | head -n 1''';

  return '''
container=$container
attempt=0
while [ "\$attempt" -lt 60 ]; do
  address=\$(${publishedPort == null ? inspect.trim() : published})
  [ -n "\$address" ] && break
  attempt=\$((attempt + 1))
  sleep 1
done
${publishedPort == null ? '' : '''
if [ -z "\$address" ]; then
  address=\$(${inspect.trim()})
fi
'''}[ -n "\$address" ] || exit 0
''';
}

/// Kills the connections a removed rule carried, which outlive it in conntrack.
/// One table walk, otherwise a port band walks it once per port.
const String conntrackFlushHelper = r'''
flush_conntrack() {
  command -v conntrack > /dev/null 2>&1 || return 0
  conntrack -L -p "$1" 2>/dev/null \
    | awk -v from="$2" -v to="$3" '{
        split("", seen);
        for (i = 1; i <= NF; i++) {
          at = index($i, "=");
          if (at == 0) continue;
          key = substr($i, 1, at - 1);
          if (key != "src" && key != "dst" && key != "sport" && key != "dport") continue;
          if (key in seen) continue;
          seen[key] = substr($i, at + 1);
        }
        if (seen["dport"] + 0 >= from && seen["dport"] + 0 <= to)
          print seen["src"], seen["dst"], seen["sport"], seen["dport"];
      }' \
    | while read -r src dst sport dport; do
        conntrack -D -p "$1" --orig-src "$src" --orig-dst "$dst" \
          --orig-port-src "$sport" --orig-port-dst "$dport" > /dev/null 2>&1
      done
}
''';

/// Sets `$uplink`, otherwise a rule would also match traffic from the tunnel.
const String uplinkLookup = r'''
uplink=$(ip route show default | sed -n 's/.* dev \([^ ]*\).*/\1/p' | head -n 1)
[ -n "$uplink" ] || exit 0
''';

PortRange? dportRangeOf(String rule) {
  final match = RegExp(r'--dport\s+(\d+)(?::(\d+))?').firstMatch(rule);
  if (match == null) return null;
  final from = int.parse(match.group(1)!);
  return PortRange(from, int.tryParse(match.group(2) ?? '') ?? from);
}

const String _hostAddressesCommand =
    "ip -4 -o addr show scope global 2>/dev/null || ip -4 addr show 2>/dev/null";

List<String> hostAddressesIn(String output) {
  final addresses = <String>[];
  for (final match in RegExp(
    r'inet\s+(\d+\.\d+\.\d+\.\d+)',
  ).allMatches(output)) {
    final address = match.group(1)!;
    if (address.startsWith('127.') || address.startsWith('169.254.')) continue;
    if (!addresses.contains(address)) addresses.add(address);
  }
  return addresses;
}

Future<List<String>> hostAddresses(SshSession session) async =>
    hostAddressesIn((await session.run(_hostAddressesCommand)).output);
