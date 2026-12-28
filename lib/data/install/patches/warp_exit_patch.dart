import '../../../core/errors.dart';
import '../../../domain/protocol/protocol_config.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server.dart';
import '../../../domain/server/server_patch.dart';
import '../../../domain/traffic/checked_service.dart';
import '../../ssh/ssh_session.dart';
import '../container_daemon.dart';
import '../container_paths.dart';
import '../dns_configurator.dart';
import '../iptables_rules.dart';
import '../server_patch.dart';
import '../side_interface.dart';
import '../warp_route.dart';
import '../xray_server_apply.dart';

/// Sends the chosen services out of the server through Cloudflare WARP. XRay
/// reaches WARP with its own WireGuard outbound, a `dnsmasq` puts the addresses
/// of the chosen names in a set routed to WARP.
final class WarpExitPatch implements ServerPatch, LiveStatusPatch {
  const WarpExitPatch();

  static const String servicesKey = 'services';

  /// The client's API as wgcf speaks it. Cloudflare publishes no other.
  static const String registrationUrl =
      'https://api.cloudflareclient.com/v0a5641/reg';

  static const String tag = 'verqis-warp';

  /// Apart from the chain's table and its uplink mark.
  static const SideInterface side = SideInterface(
    name: warpInterface,
    table: 51823,
    mark: '0x51823',
  );

  static const int dnsPort = 9054;
  static const String addressSet = 'verqis-warp4';
  static const String addressSet6 = 'verqis-warp6';

  /// Seconds an address stays past the last lookup that put it there: a CDN's
  /// addresses move on, and each lookup by `dnsmasq` starts the day again.
  static const int addressLifetime = 86400;

  /// Seconds of gathered addresses a crash may lose. A stop saves them all.
  static const int savePeriod = 300;

  /// Beside the route, so a restart brings back what the old namespace held.
  static const String savedAddresses = 'addresses.ipset';

  /// What WARP's own clients use. With the encapsulation it fits a 1500 uplink.
  static const int mtu = 1280;

  @override
  ServerPatchId get id => ServerPatchId.warpExit;

  @override
  PatchControl get control => PatchControl.withScreen;

  /// The tunnel containers are those of the chain: `amneziawg-go` images, whose
  /// `awg-quick` raises a second interface.
  @override
  Set<DockerContainer> get containers => const {
    DockerContainer.xray,
    DockerContainer.awg2,
    DockerContainer.awgAlt,
  };

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) =>
      context.tunnelInterface.isEmpty
      ? _xrayPrecheck(context)
      : _tunnelPrecheck(context);

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final services = servicesOf(context.settings);
    if (services.isEmpty) {
      throw const ConfigFailure(ConfigFailureReason.missing);
    }
    final session = context.session;
    final container = context.containerName;
    final paths = warpPathsOf(context.docker);

    final registered = await session.runScriptInContainer(
      container,
      registrationScriptFor(context.docker),
    );
    final status = _marker(registered.output, 'warp_reg');
    if (status != 'done' && status != 'kept') {
      throw PatchFailure(
        PatchFailureReason.warpUnregistered,
        detail: status?.split(':').last ?? '',
      );
    }

    final route = warpRouteOfAccount(
      await session.readTextFromContainer(container, paths.account),
      await session.readTextFromContainer(container, paths.privateKey),
      services: services,
    );
    if (route == null) {
      await _forgetAccount(context);
      throw const PatchFailure(PatchFailureReason.warpUnregistered);
    }
    await session.uploadTextToContainer(container, route.encode(), paths.route);

    if (context.tunnelInterface.isNotEmpty) {
      return _layTunnel(context, route);
    }
    await session.run(
      'sudo docker exec -i $container chmod 600 ${paths.route}',
    );
    final config = await _xrayConfig(context);
    if (config.trim().isNotEmpty && withWarpRouted(config, route) != config) {
      await applyXrayServerConfig(session, context.docker, config);
    }
    return PatchApplication(settings: encodeServices(services));
  }

  /// The account goes with the route: turning WARP on again registers anew.
  @override
  Future<void> remove(ServerPatchContext context) async {
    if (context.tunnelInterface.isNotEmpty) {
      await context.session.runScriptInContainer(
        context.containerName,
        tunnelTeardown(context.containerName, context.docker),
      );
      return;
    }
    await _forgetAccount(context);
    final config = await _xrayConfig(context);
    if (config.trim().isNotEmpty && withWarpRouted(config, null) != config) {
      await applyXrayServerConfig(context.session, context.docker, config);
    }
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final route = warpPathsOf(context.docker).route;
    final tunnel = context.tunnelInterface.isNotEmpty;
    final answer = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '${quoteForShell('''
[ -s $route ] && echo warp_route=1 || echo warp_route=0
${tunnel ? '''
ip link show $warpInterface > /dev/null 2>&1 && echo warp_link=up
iptables -t mangle -S PREROUTING 2>/dev/null''' : ''}
''')} 2>/dev/null',
    );
    final output = answer.stdout;
    if (!output.contains('warp_route=')) return ServerPatchState.unknown;
    if (!output.contains('warp_route=1')) return ServerPatchState.absent;
    final laid = tunnel
        ? output.contains('warp_link=up') &&
              hasTaggedRule(output, tag, context.containerName)
        : isWarpRouted(await _xrayConfig(context));
    return laid ? ServerPatchState.applied : ServerPatchState.absent;
  }

  @override
  Future<PatchLiveStatus?> liveStatus(ServerPatchContext context) async {
    final answer = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '${quoteForShell('''
curl -s -m 10 ${warpCurlRouteOf(context.docker)} \\
  https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null
echo warp_trace=read
${context.tunnelInterface.isEmpty ? '' : _addressCount}
''')} 2>/dev/null',
    );
    if (!answer.stdout.contains('warp_trace=read')) return null;
    return warpTraceOf(answer.stdout);
  }

  static Set<CheckedService> servicesOf(Map<String, Object?> settings) =>
      switch (settings[servicesKey]) {
        final List<Object?> names => decodeWarpServices(names.whereType()),
        _ => const {},
      };

  /// The names whose lookups the server catches, each with every name under
  /// it. A device must ask them in plain DNS through the tunnel.
  static List<String> namesOf(Map<String, Object?> settings) =>
      warpNamesOf(servicesOf(settings));

  /// What a session with [container] asks in plain DNS through the tunnel:
  /// the exit of a tunnel container sees a name only in a plain query, while
  /// XRay carries the name to the server's core itself.
  static List<String> plainDnsNamesOf(ContainerConfig container) =>
      container.protocolConfig is XrayProtocolConfig
      ? const []
      : namesOf(container.settingsOfPatch(ServerPatchId.warpExit));

  static Map<String, Object?> encodeServices(Set<CheckedService> services) => {
    servicesKey: [
      for (final service in CheckedService.values)
        if (services.contains(service)) service.name,
    ],
  };

  Future<PatchPrecheck> _xrayPrecheck(ServerPatchContext context) async {
    final answer = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '${quoteForShell(_xrayToolsProbe)} 2>/dev/null',
    );
    if (!answer.stdout.contains('warp_tools=1')) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.containerUnreachable,
      );
    }
    final routed = WarpRoute.decode(
      await context.session.readTextFromContainer(
        context.containerName,
        warpPathsOf(context.docker).route,
      ),
    );
    final wanted = servicesOf(context.settings);
    return PatchPrecheck.ready(
      notices:
          routed?.services.length == wanted.length &&
              (routed?.services.containsAll(wanted) ?? false)
          ? const {}
          : const {PatchNotice.containerRestart},
    );
  }

  Future<PatchPrecheck> _tunnelPrecheck(ServerPatchContext context) async {
    if (context.container.hasPatch(ServerPatchId.multihop)) {
      return const PatchPrecheck.blocked(PatchFailureReason.warpBesideChain);
    }
    var tools = await _tunnelTools(context);
    if (tools == 'missing' && context.applying) {
      await context.session.run(
        'sudo docker exec -i ${context.containerName} sh -c '
        '"$_installTools" 2>/dev/null',
      );
      tools = await _tunnelTools(context);
    }
    if (tools == null) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.containerUnreachable,
      );
    }
    return tools == 'ready' || (tools == 'missing' && !context.applying)
        ? const PatchPrecheck.ready()
        : const PatchPrecheck.blocked(PatchFailureReason.warpUnavailable);
  }

  /// Null when the container did not answer.
  Future<String?> _tunnelTools(ServerPatchContext context) async {
    final answer = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '${quoteForShell(_tunnelToolsProbe)} 2>/dev/null',
    );
    return _marker(answer.stdout, 'warp_tools');
  }

  Future<PatchApplication> _layTunnel(
    ServerPatchContext context,
    WarpRoute route,
  ) async {
    final session = context.session;
    final container = context.containerName;
    final directory = warpPathsOf(context.docker).directory;
    await session.uploadTextToContainer(
      container,
      interfaceConfigOf(route),
      '$directory/$warpInterface.conf',
    );
    await session.uploadTextToContainer(
      container,
      dnsmasqConfigOf(route.services),
      '$directory/dnsmasq.conf',
    );
    await session.run(
      'sudo docker exec -i $container chmod 600 '
      '${warpPathsOf(context.docker).route} '
      '$directory/$warpInterface.conf $directory/dnsmasq.conf',
    );
    return PatchApplication(
      settings: encodeServices(route.services),
      containerHook: tunnelHook(
        container,
        context.tunnelInterface,
        context.docker,
        route,
      ),
      containerStopHook: tunnelStopHook(context.docker),
    );
  }

  Future<String> _xrayConfig(ServerPatchContext context) => context.session
      .readTextFromContainer(context.containerName, xrayContainerPaths.config);

  static const String _xrayToolsProbe = '''
command -v xray > /dev/null 2>&1 && command -v curl > /dev/null 2>&1 \\
  && echo warp_tools=1 || echo warp_tools=0
''';

  static const String _addressCount =
      '''
{ ipset list -t $addressSet; ipset list -t $addressSet6; } 2>/dev/null \\
  | awk -F': ' '/^Number of entries/ { count += \$2; seen = 1 }
    END { if (seen) print "warp_addresses=" count }'
''';

  /// An empty pair keeps the last save: a stop before the hook restored the
  /// sets would wipe it.
  static const String _saveSets =
      '''
save_sets() {
  { ipset save $addressSet; ipset save $addressSet6; } 2>/dev/null \\
    | grep '^add ' > "\$dir/$savedAddresses.new" \\
    && mv "\$dir/$savedAddresses.new" "\$dir/$savedAddresses" \\
    || rm -f "\$dir/$savedAddresses.new"
}''';

  static const String _installTools =
      'apk add --no-cache curl dnsmasq ipset > /dev/null 2>&1';

  /// `missing` is what an install may mend, `refused` is the kernel's.
  static const String _tunnelToolsProbe =
      '''
if ! command -v awg-quick > /dev/null 2>&1 || ! ip rule list > /dev/null 2>&1; then
  echo warp_tools=none
  exit 0
fi
for tool in curl dnsmasq ipset; do
  command -v \$tool > /dev/null 2>&1 || { echo warp_tools=missing; exit 0; }
done
ipset create verqis-warp-test hash:ip -exist 2>/dev/null
iptables -t nat -N verqis-warp-test 2>/dev/null
if iptables -t nat -A verqis-warp-test -p udp --dport 53 -m string --algo bm \\
    --icase --hex-string '|00|' -j REDIRECT --to-ports $dnsPort 2>/dev/null \\
  && iptables -t nat -A verqis-warp-test -m set --match-set verqis-warp-test dst \\
    -j RETURN 2>/dev/null; then
  echo warp_tools=ready
else
  echo warp_tools=refused
fi
iptables -t nat -F verqis-warp-test 2>/dev/null
iptables -t nat -X verqis-warp-test 2>/dev/null
ipset destroy verqis-warp-test 2>/dev/null
exit 0
''';

  /// Keeps an account already there, so a write again changes no address.
  /// The key pair is made in the container and the private half never leaves
  /// it but for the route.
  static String registrationScriptFor(DockerContainer container) =>
      '''
dir=${warpPathsOf(container).directory}
mkdir -p "\$dir" && chmod 700 "\$dir"
if [ -s "\$dir/account.json" ] && [ -s "\$dir/private.key" ]; then
  echo warp_reg=kept
  exit 0
fi
${container == DockerContainer.xray ? _xrayKeyPair : _awgKeyPair}
if [ -z "\$private" ] || [ -z "\$public" ]; then
  echo warp_reg=nokey
  exit 0
fi
tos=\$(date -u +%Y-%m-%dT%H:%M:%S.000Z)
body=\$(printf '{"key":"%s","install_id":"","fcm_token":"","tos":"%s","model":"PC","serial_number":"","os_version":"16.0.0","key_type":"curve25519","tunnel_type":"wireguard","locale":"en_US"}' "\$public" "\$tos")
code=\$(curl -s -m 20 -o "\$dir/account.new" -w '%{http_code}' -X POST \\
  -H 'Content-Type: application/json; charset=UTF-8' \\
  -H 'User-Agent: 1.1.1.1/6.38.9-5641 (Android 16.0.0)' \\
  -H 'CF-Client-Version: a-6.38.9-5641' \\
  --data "\$body" $registrationUrl 2>/dev/null)
case "\$code" in
  2??)
    umask 077
    printf '%s\\n' "\$private" > "\$dir/private.key"
    mv "\$dir/account.new" "\$dir/account.json"
    echo warp_reg=done
    ;;
  *)
    rm -f "\$dir/account.new"
    echo "warp_reg=refused:\$code"
    ;;
esac
''';

  static const String _xrayKeyPair = r'''
keys=$(xray wg 2>/dev/null)
private=$(printf '%s\n' "$keys" | awk -F': ' '/^PrivateKey/ { print $2; exit }')
public=$(printf '%s\n' "$keys" | awk -F': ' '/PublicKey/ { print $2; exit }')''';

  static const String _awgKeyPair = r'''
private=$(awg genkey 2>/dev/null)
public=$(printf '%s\n' "$private" | awg pubkey 2>/dev/null)''';

  /// Plain WireGuard, as WARP speaks no obfuscation. The reserved bytes of the
  /// device id are left out, as `awg` has no field for them. The hook adds the
  /// IPv6 address, as a container without IPv6 would fail `up` on it.
  static String interfaceConfigOf(WarpRoute route) {
    final first = route.addresses.where((address) => !address.contains(':'));
    return '''
[Interface]
PrivateKey = ${route.secretKey}
${first.isEmpty ? '' : 'Address = ${first.join(', ')}\n'}MTU = $mtu
Table = off

[Peer]
PublicKey = ${route.peerPublicKey}
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = ${route.endpoint}
PersistentKeepalive = 25
''';
  }

  /// No cache: an answer from it would put nothing in the set.
  static String dnsmasqConfigOf(Set<CheckedService> services) =>
      '''
port=$dnsPort
bind-interfaces
no-hosts
cache-size=0
ipset=/${warpNamesOf(services).join('/')}/$addressSet,$addressSet6
''';

  /// Re-run at every container start. The sets are emptied only for a new
  /// choice, as a device keeps the addresses it looked up. Sets made before
  /// entries expired are made anew, as `ipset` changes no set's kind in place.
  static String tunnelHook(
    String container,
    String tunnel,
    DockerContainer docker,
    WarpRoute route,
  ) {
    final directory = warpPathsOf(docker).directory;
    final tagged = '$tag:$container:';
    final second = route.addresses
        .where((address) => address.contains(':'))
        .firstOrNull;
    final names = warpNamesOf(route.services);
    String rules(String binary, String set, int mss) =>
        '''
$binary -t mangle -A PREROUTING -i $tunnel -m conntrack --ctstate NEW \\
  -m set --match-set $set dst -m comment --comment "$tagged" \\
  -j CONNMARK --set-mark ${side.mark}
$binary -t mangle -A PREROUTING -i $tunnel -m connmark --mark ${side.mark} \\
  -m comment --comment "$tagged" -j MARK --set-mark ${side.mark}
$binary -t mangle -A FORWARD -o $warpInterface -p tcp --tcp-flags SYN,RST SYN \\
  -m tcpmss --mss ${mss + 1}:65535 -m comment --comment "$tagged" \\
  -j TCPMSS --set-mss $mss
$binary -t mangle -A FORWARD -i $warpInterface -p tcp --tcp-flags SYN,RST SYN \\
  -m tcpmss --mss ${mss + 1}:65535 -m comment --comment "$tagged" \\
  -j TCPMSS --set-mss $mss
$binary -t nat -A POSTROUTING -o $warpInterface -m comment --comment "$tagged" \\
  -j MASQUERADE
${[for (final name in names) dnsNameRedirect(binary: binary, tunnelInterface: tunnel, nameHex: dnsNameHex(name), port: dnsPort, comment: tagged)].join('\n')}''';

    return '''
#!/bin/sh
# Written by the Verqis client: the chosen services leave through WARP.
dir=$directory
[ -s "\$dir/$warpInterface.conf" ] || exit 0
command -v dnsmasq > /dev/null 2>&1 && command -v ipset > /dev/null 2>&1 \\
  || $_installTools || exit 0
gateway=\$(ip -4 -o addr show dev $tunnel | awk '{print \$4}' | cut -d/ -f1 | head -n 1)
[ -n "\$gateway" ] || exit 0

$dropTaggedHelper
$dropTagged6Helper
${side.dropRulesHelper}
${side.raise}
${side.rpFilterExemption(directory)}
second=0
gateway6=\$(ip -6 -o addr show dev $tunnel scope global 2>/dev/null | awk '{print \$4}' | cut -d/ -f1 | head -n 1)
${second == null ? '' : '''
if [ -n "\$gateway6" ] && command -v ip6tables > /dev/null 2>&1 \\
  && ip -6 addr replace $second dev $warpInterface > /dev/null 2>&1; then
  second=1
fi
'''}

drop_rules
ip route replace default dev $warpInterface table ${side.table}
ip rule add fwmark ${side.mark} lookup ${side.table} priority 110
if [ "\$second" = 1 ]; then
  ip -6 route replace default dev $warpInterface table ${side.table}
  ip -6 rule add fwmark ${side.mark} lookup ${side.table} priority 110
fi

${_dropTagged(container, secondFamily: false)}
if command -v ip6tables > /dev/null 2>&1; then
${_dropTagged(container, secondFamily: true)}
fi

make_set() {
  ipset create "\$1" hash:ip \$2 timeout $addressLifetime -exist 2>/dev/null && return 0
  ipset destroy "\$1" 2>/dev/null
  ipset create "\$1" hash:ip \$2 timeout $addressLifetime -exist
}
make_set $addressSet ''
make_set $addressSet6 'family inet6'
if ! cmp -s "\$dir/dnsmasq.conf" "\$dir/.laid"; then
  ipset flush $addressSet
  ipset flush $addressSet6
  rm -f "\$dir/$savedAddresses"
  cp "\$dir/dnsmasq.conf" "\$dir/.laid"
elif [ -s "\$dir/$savedAddresses" ]; then
  ipset restore -exist < "\$dir/$savedAddresses" > /dev/null 2>&1
fi

${rules('iptables', addressSet, mtu - 40)}
if [ "\$second" = 1 ]; then
${rules('ip6tables', addressSet6, mtu - 60)}
fi

${stopDaemon('dnsmasq.pid')}
upstream=''
case "\$(ip -4 route get ${AmneziaDns.address} 2>/dev/null)" in
  *' via '*) ;;
  *' dev '*)
    nslookup -timeout=2 localhost ${AmneziaDns.address} > /dev/null 2>&1 \\
      && upstream='--no-resolv --server=${AmneziaDns.address}'
    ;;
esac
listen="--listen-address=\$gateway"
[ "\$second" = 1 ] && listen="\$listen --listen-address=\$gateway6"
dnsmasq --conf-file="\$dir/dnsmasq.conf" --pid-file="\$dir/dnsmasq.pid" \\
  \$listen \$upstream
(for name in ${names.join(' ')}; do
  nslookup "\$name" "\$gateway:$dnsPort" > /dev/null 2>&1
done) > /dev/null 2>&1 &

$_saveSets
${stopDaemon('saver.pid')}
(trap 'kill "\$nap" 2>/dev/null; exit 0' TERM
while :; do
  sleep $savePeriod &
  nap=\$!
  wait "\$nap"
  save_sets
done) < /dev/null > /dev/null 2>&1 &
echo \$! > "\$dir/saver.pid"
exit 0
''';
  }

  /// Run by the entrypoint wrapper as the container stops, before its
  /// namespace and the sets in it are gone.
  static String tunnelStopHook(DockerContainer docker) =>
      '''
#!/bin/sh
dir=${warpPathsOf(docker).directory}
[ -d "\$dir" ] || exit 0
$_saveSets
save_sets
exit 0
''';

  static String tunnelTeardown(String container, DockerContainer docker) {
    final directory = warpPathsOf(docker).directory;
    return '''
#!/bin/sh
dir=$directory
${stopDaemon('saver.pid')}
${stopDaemon('dnsmasq.pid')}
$dropTaggedHelper
$dropTagged6Helper
${side.dropRulesHelper}
${side.lowerIn(directory)}drop_rules
ip route flush table ${side.table} > /dev/null 2>&1 || true
ip -6 route flush table ${side.table} > /dev/null 2>&1 || true
${_dropTagged(container, secondFamily: false)}
if command -v ip6tables > /dev/null 2>&1; then
${_dropTagged(container, secondFamily: true)}
fi
ipset destroy $addressSet > /dev/null 2>&1
ipset destroy $addressSet6 > /dev/null 2>&1
${side.rpFilterRestore(directory)}rm -rf "\$dir"
exit 0
''';
  }

  static String _dropTagged(String container, {required bool secondFamily}) => [
    for (final (table, chain) in const [
      ('mangle', 'PREROUTING'),
      ('mangle', 'FORWARD'),
      ('nat', 'PREROUTING'),
      ('nat', 'POSTROUTING'),
    ])
      dropTaggedRules(table, chain, tag, container, secondFamily: secondFamily),
  ].join('\n');

  /// The route first: a removal cut short leaves no exit to an account gone.
  Future<void> _forgetAccount(ServerPatchContext context) {
    final paths = warpPathsOf(context.docker);
    return context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '"rm -f ${paths.route} && rm -f ${paths.account} '
      '&& rm -f ${paths.privateKey} && rm -f ${paths.directory}/account.new '
      '&& rmdir ${paths.directory}" 2>/dev/null',
    );
  }
}

/// `warp=on` is Cloudflare's own word that the request came through WARP.
WarpTrace warpTraceOf(String trace) {
  final warp = _marker(trace, 'warp');
  final region = _marker(trace, 'loc');
  return WarpTrace(
    answered: warp == 'on' || warp == 'plus',
    region: region == null || region.isEmpty ? null : region,
    addresses: int.tryParse(_marker(trace, 'warp_addresses') ?? ''),
  );
}

String? _marker(String output, String name) {
  for (final line in output.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.startsWith('$name=')) return trimmed.substring(name.length + 1);
  }
  return null;
}
