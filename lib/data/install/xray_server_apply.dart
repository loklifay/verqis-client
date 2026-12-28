import 'dart:convert';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/exit_ban.dart';
import '../config/json_read.dart';
import '../config/managed_rules_codec.dart';
import '../config/xray_settings.dart';
import '../ssh/container_runtime.dart';
import '../ssh/script_registry.dart';
import '../ssh/script_vars.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';
import 'container_startup.dart';
import 'xray_own_site.dart';
import 'xray_site_check.dart';
import 'detached_host_script.dart';
import 'dns_configurator.dart';
import 'docker_output.dart';
import 'exit_ban.dart';
import 'patch_host_hooks.dart';
import 'warp_route.dart';
import 'xray_user_marks.dart';

const AppLogger _logger = AppLogger('xray');

const String xrayStagedConfigPath = '/opt/amnezia/xray/server.new.json';

/// Not `server.json.bak`: the key expiry sweep writes that one.
const String xrayPreviousConfigPath = '/opt/amnezia/xray/server.prev.json';

/// Every rewrite of `server.json` goes through here. xray reads the file only
/// at start, so a refused file leaves every access dead. The restart and
/// rollback run on the host apart from [session], which may ride this core.
Future<void> applyXrayServerConfig(
  SshSession session,
  DockerContainer container,
  String serverConfig, {
  DetachedPacing pacing = const DetachedPacing(),
  XrayOwnSiteStep? site,
}) async {
  final name = container.wireName;
  final warp = WarpRoute.decode(
    await session.readTextFromContainer(name, warpPathsOf(container).route),
  );
  final bans = decodeExitBanFile(
    await session.readTextFromContainer(name, exitBanPathOf(container)),
  );
  await session.uploadTextToContainer(
    name,
    // The marks go after the rest: their outbounds copy the freedom one and follow the Tor one.
    _rewritten(serverConfig, [
      _admitMasqueUsers,
      _admitXdriveClients,
      _allowAmneziaDns,
      _refuseMasquePrivate,
      _routeOnion,
      _markUsers,
      (document) => _routeWarp(document, warp),
      (document) => _routeBans(document, bans),
    ]),
    xrayStagedConfigPath,
  );

  final swapped = await session.runScriptInContainer(name, xraySwapScript);
  switch (_marker(swapped.output, 'xray_apply')) {
    case 'swapped':
      break;
    case 'invalid':
      _logger.warning('xray refused the new server config');
      throw const ServerFailure(ServerFailureReason.xrayConfigRejected);
    default:
      throw const ServerFailure(ServerFailureReason.containerMissing);
  }

  final restarted = await runDetachedOnHost(
    session,
    job: 'xray-restart-$name',
    script: xrayRestartScript(name, site: site),
    pacing: pacing,
  );
  final said = _marker(restarted, 'own_site');
  switch (_marker(restarted, 'xray_restart')) {
    case 'served':
      return;
    case 'rolled_back' when site is ServeOwnSite && said != null:
      throw xrayOwnSiteFailure(said);
    case 'rolled_back':
      throw const ServerFailure(ServerFailureReason.xrayConfigRolledBack);
    default:
      throw const ServerFailure(ServerFailureReason.xrayNotServing);
  }
}

/// Run as root on the host: the old config comes back when the new one leaves
/// no core behind, or no certificate for the owner's site it names.
String xrayRestartScript(String container, {XrayOwnSiteStep? site}) {
  final exec = 'docker exec $container bash -c';
  final serving = quoteForShell(xrayServingScript);
  final restore = quoteForShell(
    [if (site != null) xrayOwnSiteRestoreScript, xrayRestoreScript].join(),
  );
  final swap = site == null
      ? ''
      : '$exec ${quoteForShell(xrayOwnSiteSwapScript(site))} > /dev/null 2>&1\n';
  return '''
serving() {
  $exec $serving 2> /dev/null | grep -qx xray_serving=1
}
${site is ServeOwnSite ? _ownSiteStands(container, site.domain) : 'stands() { serving; }'}
${swap}docker restart $container > /dev/null 2>&1
if stands; then echo xray_restart=served; exit 0; fi
if ! $exec $restore 2> /dev/null | grep -qx xray_restore=done; then
  echo xray_restart=not_serving
  exit 0
fi
docker restart $container > /dev/null 2>&1
if serving; then echo xray_restart=rolled_back; else echo xray_restart=not_serving; fi
''';
}

/// The core is up, the site has its certificate and REALITY gets a handshake
/// out of it. The previous config is dropped only then.
String _ownSiteStands(String container, String domain) {
  final exec = 'docker exec $container bash -c';
  return '''
stands() {
  $exec 'sleep 1; pidof xray' > /dev/null 2>&1 || return 1
  site=\$($exec ${quoteForShell(xrayOwnSiteReadyScript(domain))} 2> /dev/null | grep -o 'own_site=.*')
  case "\$site" in
    own_site=present) ;;
    own_site=issued) docker restart $container > /dev/null 2>&1 ;;
    *) echo "\$site"; return 1 ;;
  esac
  case "\$($exec ${quoteForShell(realityProbeScript)} 2> /dev/null)" in
    *reality_probe=short*) echo own_site=short; return 1 ;;
    *reality_probe=refused*) echo own_site=refused; return 1 ;;
  esac
  serving
}
''';
}

/// [serverConfig] after each of [changes] in turn, each answering whether it
/// changed the document. The text itself when it is not a JSON object or
/// nothing changed.
String _rewritten(
  String serverConfig,
  List<bool Function(Map<String, Object?> document)> changes,
) {
  final document = decodeJsonObject(serverConfig);
  if (document == null) return serverConfig;
  var changed = false;
  for (final change in changes) {
    if (change(document)) changed = true;
  }
  return changed ? '${jsonEncode(document)}\n' : serverConfig;
}

/// Marked while the container restarts anyway, so the access limits patch
/// finds every access routed by its mark.
String withUserMarks(String serverConfig) =>
    _rewritten(serverConfig, const [_markUsers]);

bool _markUsers(Map<String, Object?> document) {
  final inbound = readObjectList(document, 'inbounds').firstOrNull;
  final clients = inbound == null
      ? null
      : readObject(inbound, 'settings')['clients'];
  final marked = clients is List<Object?> && markXrayUsers(clients);
  final routed = routeXrayUserMarks(document);
  return marked || routed;
}

/// Whether every access already rides its mark, so no restart is owed to it.
bool xrayRoutesUserMarks(String serverConfig) =>
    withUserMarks(serverConfig) == serverConfig;

/// The core blackholes private destinations reached from a VLESS inbound, and
/// AmneziaDNS answers on one: names and the rule set for devices. Any write
/// heals a server installed before this, an older rule of ours included.
String withAmneziaDnsAllowed(String serverConfig) =>
    _rewritten(serverConfig, const [_allowAmneziaDns]);

bool _allowAmneziaDns(Map<String, Object?> document) =>
    _rewriteFinalRules(document, (rules) {
      if (rules.any(_isAmneziaDnsRule)) return null;
      return [
        _amneziaDnsRule,
        for (final rule in rules)
          if (!_allowsAmneziaDns(rule)) rule,
      ];
    });

/// Replaces the final rules of every freedom outbound by what [rewrite] makes
/// of them, null leaving them be. Returns whether any changed.
bool _rewriteFinalRules(
  Map<String, Object?> document,
  List<Object?>? Function(List<Map<String, Object?>> rules) rewrite,
) {
  var changed = false;
  for (final outbound in readObjectList(document, 'outbounds')) {
    if (outbound['protocol'] != 'freedom') continue;
    final settings = switch (outbound['settings']) {
      final Map<String, Object?> present => present,
      _ => outbound['settings'] = <String, Object?>{},
    };
    final rules = rewrite(readObjectList(settings, 'finalRules'));
    if (rules == null) continue;
    settings['finalRules'] = rules;
    changed = true;
  }
  return changed;
}

/// A MASQUE inbound admits exactly the VLESS clients, each by the name the
/// mark rules route and its id as the password, so issuing and revoking need
/// not know it is there.
String withMasqueUsers(String serverConfig) =>
    _rewritten(serverConfig, const [_admitMasqueUsers]);

bool _admitMasqueUsers(Map<String, Object?> document) => _admitVlessClients(
  document,
  admits: (inbound) => inbound['protocol'] == 'masque',
  field: 'users',
  entry: (id, email) => {'email': email, 'pass': id},
);

/// An XDRIVE inbound admits exactly the VLESS clients, under the name the mark
/// rules route and without a flow, which XDRIVE refuses.
bool _admitXdriveClients(Map<String, Object?> document) => _admitVlessClients(
  document,
  admits: (inbound) =>
      readString(readObject(inbound, 'streamSettings'), 'network') == 'xdrive',
  field: 'clients',
  entry: (id, email) => {'id': id, 'email': email},
);

/// Writes the clients of the first, VLESS, inbound as [entry] makes them into
/// [field] of every later inbound that [admits]. Returns whether any changed.
bool _admitVlessClients(
  Map<String, Object?> document, {
  required bool Function(Map<String, Object?> inbound) admits,
  required String field,
  required Map<String, Object?> Function(String id, String email) entry,
}) {
  final inbounds = readObjectList(document, 'inbounds');
  final admitting = inbounds.skip(1).where(admits);
  if (admitting.isEmpty) return false;
  final clients = <Object?>[
    for (final client in readObjectList(
      readObject(inbounds.first, 'settings'),
      'clients',
    ))
      if (readString(client, 'id') case final String id)
        entry(id, readString(client, 'email') ?? id),
  ];
  var changed = false;
  for (final inbound in admitting) {
    final settings = Map<String, Object?>.of(readObject(inbound, 'settings'));
    if (jsonEncode(settings[field]) == jsonEncode(clients)) continue;
    settings[field] = clients;
    inbound['settings'] = settings;
    changed = true;
  }
  return changed;
}

/// A core older than v26.11.9 refuses private destinations to VLESS by itself
/// but not to MASQUE, whose clients would reach the Docker networks and the
/// machine. The rule goes after the AmneziaDNS one, which stays reachable.
String withMasquePrivateRefused(String serverConfig) =>
    _rewritten(serverConfig, const [_refuseMasquePrivate]);

bool _refuseMasquePrivate(Map<String, Object?> document) {
  final masque = readObjectList(
    document,
    'inbounds',
  ).any((inbound) => inbound['protocol'] == 'masque');
  if (!masque) return false;
  return _rewriteFinalRules(
    document,
    (rules) => rules.any(_isPrivateRule) ? null : [...rules, _privateRule],
  );
}

/// What `geodata.GetPrivateIPMatcher` of the core covers, spelled out: the
/// server carries no `geoip.dat`.
const Map<String, Object?> _privateRule = <String, Object?>{
  'action': 'block',
  'network': 'tcp,udp',
  'ip': <String>[
    '0.0.0.0/8',
    '10.0.0.0/8',
    '100.64.0.0/10',
    '127.0.0.0/8',
    '169.254.0.0/16',
    '172.16.0.0/12',
    '192.0.0.0/24',
    '192.168.0.0/16',
    '198.18.0.0/15',
    '224.0.0.0/4',
    '240.0.0.0/4',
    '::/128',
    '::1/128',
    'fc00::/7',
    'fe80::/10',
    'ff00::/8',
  ],
};

bool _isPrivateRule(Map<String, Object?> rule) =>
    rule['action'] == 'block' &&
    readStringList(rule, 'ip').contains('10.0.0.0/8');

/// Published ports hold for the container's life, so a UDP port comes or goes
/// only with a new container. The data volume and the image stay. The container
/// is made again on the host apart from [session], which may ride the core.
Future<void> republishXrayIfNeeded({
  required SshSession session,
  required DockerContainer container,
  required String hostName,
  required Map<String, Object?> settings,
  ScriptRegistry scripts = const ScriptRegistry(),
  DetachedPacing pacing = const DetachedPacing(),
}) async {
  final name = container.wireName;
  final published = await session.run('sudo docker port $name');
  final udp = {
    for (final match in RegExp(
      r'^(\d+)/udp',
      multiLine: true,
    ).allMatches(published.stdout))
      ?int.tryParse(match.group(1) ?? ''),
  };
  final wanted = xrayUdpPublished(settings);
  if (udp.length == wanted.length && udp.containsAll(wanted)) return;

  _logger.info('the published UDP ports changed; the container is made again');
  final vars = {
    ...baseVars(hostName: hostName, container: container),
    ...xrayVars(settings),
  };
  final job = 'xray-republish-$name';
  final startup = '$detachedDirectory/$job.start';
  await writeHostFile(
    session,
    startup,
    replaceVars(
      await scripts.forContainer(ContainerScript.startup, container),
      vars,
    ),
    mode: '0600',
  );
  final output = await runDetachedOnHost(
    session,
    job: job,
    script: _republishScript(
      container: name,
      runContainer: replaceVars(
        await scripts.forContainer(ContainerScript.runContainer, container),
        vars,
      ),
      startup: startup,
    ),
    pacing: pacing,
  );
  final lines = output.split('\n');
  final marker = lines.indexWhere((line) => line.trim() == _startupMarker);
  final started = marker < 0 ? lines : lines.take(marker);
  if (containerRunFailure(started.join('\n')) case final AppFailure failure) {
    throw failure;
  }
  if (marker >= 0 && containerUploadMissed(lines.skip(marker).join('\n'))) {
    throw const ServerFailure(ServerFailureReason.containerMissing);
  }
}

const String _startupMarker = 'xray_republish=startup';

/// Run as root on the host. [runContainer] is the original's script, one
/// command a line, each on a channel of its own.
String _republishScript({
  required String container,
  required String runContainer,
  required String startup,
}) {
  final upload = const DockerRuntime().uploadCommand(
    container: container,
    stagedPath: startup,
    remotePath: containerStartupPath,
    append: false,
  );
  final run = runContainer.endsWith('\n') ? runContainer : '$runContainer\n';
  return '''
docker stop $container > /dev/null 2>&1; docker rm -f $container > /dev/null 2>&1
${run}echo
echo $_startupMarker
$upload
${containerStartupCommand(container)} > /dev/null 2>&1
''';
}

/// The outbound `.onion` leaves by: the Tor the patch runs in the container.
const String xrayOnionOutboundTag = 'verqis-tor';
const int xrayOnionSocksPort = 9050;

/// The tag older clients gave it. A write replaces it with the current one.
const String _legacyOnionOutboundTag = 'amnezia-tor';

/// Every write routes `.onion` to Tor, patched or not. The rule goes first,
/// ahead of the per-access mark rules. The outbound goes last, as the first
/// one is the default.
String withOnionRouted(String serverConfig) =>
    _rewritten(serverConfig, const [_routeOnion]);

bool _routeOnion(Map<String, Object?> document) {
  final outbounds = readObjectList(document, 'outbounds');
  final routing = readObject(document, 'routing');
  final rules = readObjectList(routing, 'rules');
  final hasOutbound = outbounds.any(
    (outbound) => outbound['tag'] == xrayOnionOutboundTag,
  );
  final hasLegacy =
      outbounds.any(_isLegacyOnionOutbound) ||
      rules.any((rule) => rule['outboundTag'] == _legacyOnionOutboundTag);
  if (hasOutbound &&
      !hasLegacy &&
      rules.isNotEmpty &&
      _isOnionRule(rules.first)) {
    return false;
  }

  document['outbounds'] = <Object?>[
    for (final outbound in outbounds)
      if (!_isLegacyOnionOutbound(outbound)) outbound,
    if (!hasOutbound) _onionOutbound,
  ];
  document['routing'] = <String, Object?>{
    ...routing,
    'rules': <Object?>[
      _onionRule,
      for (final rule in rules)
        if (!_isOnionRule(rule)) rule,
    ],
  };
  return true;
}

const Map<String, Object?> _onionOutbound = <String, Object?>{
  'tag': xrayOnionOutboundTag,
  'protocol': 'socks',
  'settings': <String, Object?>{
    'address': '127.0.0.1',
    'port': xrayOnionSocksPort,
  },
};

const Map<String, Object?> _onionRule = <String, Object?>{
  'domain': <String>['domain:onion'],
  'outboundTag': xrayOnionOutboundTag,
};

bool _isOnionRule(Map<String, Object?> rule) =>
    rule['outboundTag'] == xrayOnionOutboundTag ||
    rule['outboundTag'] == _legacyOnionOutboundTag;

bool _isLegacyOnionOutbound(Map<String, Object?> outbound) =>
    outbound['tag'] == _legacyOnionOutboundTag;

/// Whether `.onion` leaves for Tor first, by an older client's route as well.
bool isOnionRouted(String serverConfig) {
  final document = decodeJsonObject(serverConfig);
  if (document == null) return false;
  final rules = readObjectList(readObject(document, 'routing'), 'rules');
  if (rules.isEmpty || !_isOnionRule(rules.first)) return false;
  final tag = rules.first['outboundTag'];
  return readObjectList(
    document,
    'outbounds',
  ).any((outbound) => outbound['tag'] == tag);
}

/// The services of [route] leave by WARP, and without a route nothing of it
/// stays. Each access reaches WARP through a loopback SOCKS hop that carries
/// its mark, so access limits apply. The rules go ahead of the mark rules.
String withWarpRouted(String serverConfig, WarpRoute? route) =>
    _rewritten(serverConfig, [(document) => _routeWarp(document, route)]);

/// Whether the WARP outbound and the inbound its hops reach are in place.
bool isWarpRouted(String serverConfig) {
  final document = decodeJsonObject(serverConfig);
  if (document == null) return false;
  return readObjectList(
        document,
        'outbounds',
      ).any((outbound) => outbound['tag'] == xrayWarpOutboundTag) &&
      readObjectList(document, 'inbounds').any(_isWarpInbound);
}

const String _warpHopPrefix = 'warp-mark-';

bool _routeWarp(Map<String, Object?> document, WarpRoute? route) {
  final before = jsonEncode(document);

  final outbounds = [
    for (final outbound in readObjectList(document, 'outbounds'))
      if (!_isWarpTag(readString(outbound, 'tag'))) outbound,
  ];
  final inbounds = [
    for (final inbound in readObjectList(document, 'inbounds'))
      if (!_isWarpInbound(inbound)) inbound,
  ];
  final routing = readObject(document, 'routing');
  final rules = [
    for (final rule in readObjectList(routing, 'rules'))
      if (!_isWarpTag(readString(rule, 'outboundTag'))) rule,
  ];

  if (route == null) {
    if (!_bansNames(rules)) _stopReadingNames(inbounds);
  } else {
    final marks = _marksOf(inbounds);
    final firstMark = outbounds.indexWhere(
      (outbound) => isXrayUserMarkTag(readString(outbound, 'tag')),
    );
    outbounds.insertAll(firstMark < 0 ? outbounds.length : firstMark, [
      _warpOutbound(route),
      for (final (_, mark) in marks) _warpHop(mark),
    ]);
    _readNames(inbounds);
    inbounds.add(_warpInbound);
    final domains = route.domains;
    final leading = rules
        .takeWhile((rule) => _isOnionRule(rule) || _isBanRule(rule))
        .length;
    rules.insertAll(leading, [
      const <String, Object?>{
        'inboundTag': <String>[xrayWarpInboundTag],
        'outboundTag': xrayWarpOutboundTag,
      },
      for (final (email, mark) in marks)
        <String, Object?>{
          'user': <String>[email],
          'domain': domains,
          'outboundTag': '$_warpHopPrefix$mark',
        },
    ]);
  }

  if (document.containsKey('outbounds')) document['outbounds'] = outbounds;
  if (document.containsKey('inbounds') || route != null) {
    document['inbounds'] = inbounds;
  }
  if (document.containsKey('routing') || rules.isNotEmpty) {
    document['routing'] = <String, Object?>{...routing, 'rules': rules};
  }
  return jsonEncode(document) != before;
}

/// Each access by the name its mark rule routes it by.
List<(String, int)> _marksOf(List<Map<String, Object?>> inbounds) => [
  for (final client in readObjectList(
    readObject(inbounds.firstOrNull ?? const {}, 'settings'),
    'clients',
  ))
    if ((
          client[xrayUserMarkKey],
          readString(client, 'email') ?? readString(client, 'id'),
        )
        case (final int mark, final String email))
      (email, mark),
];

bool _isWarpTag(String? tag) =>
    tag == xrayWarpOutboundTag || (tag?.startsWith(_warpHopPrefix) ?? false);

bool _isWarpInbound(Map<String, Object?> inbound) =>
    inbound['tag'] == xrayWarpInboundTag;

/// The kernel TUN the core would take with `NET_ADMIN` lays routes in the
/// container. The userspace stack touches nothing.
Map<String, Object?> _warpOutbound(WarpRoute route) => <String, Object?>{
  'tag': xrayWarpOutboundTag,
  'protocol': 'wireguard',
  'settings': <String, Object?>{
    'secretKey': route.secretKey,
    'address': route.addresses,
    'peers': <Object?>[
      <String, Object?>{
        'publicKey': route.peerPublicKey,
        'endpoint': route.endpoint,
      },
    ],
    'reserved': route.reserved,
    'mtu': 1280,
    'noKernelTun': true,
  },
};

Map<String, Object?> _warpHop(int mark) => <String, Object?>{
  'tag': '$_warpHopPrefix$mark',
  'protocol': 'socks',
  'settings': <String, Object?>{
    'address': '127.0.0.1',
    'port': xrayWarpSocksPort,
  },
  'streamSettings': <String, Object?>{
    'sockopt': <String, Object?>{'mark': mark},
  },
};

/// Where the hops arrive, and what the service check asks WARP through.
const Map<String, Object?> _warpInbound = <String, Object?>{
  'tag': xrayWarpInboundTag,
  'listen': '127.0.0.1',
  'port': xrayWarpSocksPort,
  'protocol': 'socks',
  'settings': <String, Object?>{
    'auth': 'noauth',
    'udp': true,
    'ip': '127.0.0.1',
  },
};

/// Devices hand the server addresses: the name is read off the connection for
/// routing alone, and every connection is still dialed as before.
const Map<String, Object?> _nameSniffing = <String, Object?>{
  'enabled': true,
  'destOverride': <String>['http', 'tls', 'quic'],
  'routeOnly': true,
};

void _readNames(List<Map<String, Object?>> inbounds) {
  for (final (index, inbound) in inbounds.indexed) {
    if (index == 0 || inbound['protocol'] == 'vless') {
      inbound.putIfAbsent('sniffing', () => _nameSniffing);
    }
  }
}

/// Sniffing of any other shape is not ours and stays.
void _stopReadingNames(List<Map<String, Object?>> inbounds) {
  for (final inbound in inbounds) {
    if (jsonEncode(inbound['sniffing']) == jsonEncode(_nameSniffing)) {
      inbound.remove('sniffing');
    }
  }
}

const String xrayBanOutboundTag = 'verqis-ban';

/// [bans] go to a blackhole ahead of every other way out but `.onion`. Without
/// any, nothing of them stays.
String withExitBans(String serverConfig, Set<ExitBan> bans) =>
    _rewritten(serverConfig, [(document) => _routeBans(document, bans)]);

bool hasExitBans(String serverConfig) {
  final document = decodeJsonObject(serverConfig);
  return document != null &&
      readObjectList(readObject(document, 'routing'), 'rules').any(_isBanRule);
}

bool _routeBans(Map<String, Object?> document, Set<ExitBan> bans) {
  final before = jsonEncode(document);
  final outbounds = [
    for (final outbound in readObjectList(document, 'outbounds'))
      if (outbound['tag'] != xrayBanOutboundTag) outbound,
  ];
  final inbounds = readObjectList(document, 'inbounds');
  final routing = readObject(document, 'routing');
  final rules = [
    for (final rule in readObjectList(routing, 'rules'))
      if (!_isBanRule(rule)) rule,
  ];
  final domains = bannedDomainsOf(bans);
  if (bans.isNotEmpty) {
    // Where the WARP and mark steps of the next write leave it in place.
    final later = outbounds.indexWhere((outbound) {
      final tag = readString(outbound, 'tag');
      return _isWarpTag(tag) || isXrayUserMarkTag(tag);
    });
    outbounds.insert(
      later < 0 ? outbounds.length : later,
      const <String, Object?>{
        'tag': xrayBanOutboundTag,
        'protocol': 'blackhole',
      },
    );
    rules.insertAll(rules.isNotEmpty && _isOnionRule(rules.first) ? 1 : 0, [
      if (bans.contains(ExitBan.mail))
        const <String, Object?>{
          'network': 'tcp',
          'port': '$mailExchangePort',
          'outboundTag': xrayBanOutboundTag,
        },
      if (domains.isNotEmpty)
        <String, Object?>{'domain': domains, 'outboundTag': xrayBanOutboundTag},
    ]);
  }
  if (domains.isNotEmpty) {
    _readNames([
      for (final inbound in inbounds)
        if (!_isWarpInbound(inbound)) inbound,
    ]);
  } else if (!inbounds.any(_isWarpInbound)) {
    _stopReadingNames(inbounds);
  }

  if (document.containsKey('outbounds') || bans.isNotEmpty) {
    document['outbounds'] = outbounds;
  }
  if (document.containsKey('routing') || rules.isNotEmpty) {
    document['routing'] = <String, Object?>{...routing, 'rules': rules};
  }
  return jsonEncode(document) != before;
}

bool _isBanRule(Map<String, Object?> rule) =>
    rule['outboundTag'] == xrayBanOutboundTag;

bool _bansNames(List<Map<String, Object?>> rules) =>
    rules.any((rule) => _isBanRule(rule) && rule.containsKey('domain'));

/// False without `server.json`: its first write carries the rule anyway.
Future<bool> xrayBlocksAmneziaDns(
  SshSession session,
  DockerContainer container,
) async {
  final text = await session.readTextFromContainer(
    container.wireName,
    xrayContainerPaths.config,
  );
  return withAmneziaDnsAllowed(text) != text;
}

/// Restarts the container, so only on the owner's word.
Future<void> allowAmneziaDnsOn(
  SshSession session,
  DockerContainer container,
) async {
  final text = await session.readTextFromContainer(
    container.wireName,
    xrayContainerPaths.config,
  );
  if (withAmneziaDnsAllowed(text) == text) return;
  await applyXrayServerConfig(session, container, text);
}

const Map<String, Object?> _amneziaDnsRule = <String, Object?>{
  'action': 'allow',
  'network': 'tcp,udp',
  'port': '53,$managedRulesPort',
  'ip': <String>[AmneziaDns.address],
};

bool _isAmneziaDnsRule(Map<String, Object?> rule) =>
    _allowsAmneziaDns(rule) && rule['port'] == _amneziaDnsRule['port'];

bool _allowsAmneziaDns(Map<String, Object?> rule) =>
    rule['action'] == 'allow' &&
    readStringList(rule, 'ip').contains(AmneziaDns.address);

/// The core that runs is the one tested: the access limits patch swaps it in
/// place.
final String xraySwapScript =
    '''
live=${xrayContainerPaths.config}
staged=$xrayStagedConfigPath
previous=$xrayPreviousConfigPath
[ -s "\$staged" ] || { echo xray_apply=missing; exit 0; }
if ! xray run -test -config "\$staged" > /dev/null 2>&1; then
  rm -f "\$staged"
  echo xray_apply=invalid
  exit 0
fi
if [ -f "\$live" ]; then cp "\$live" "\$previous"; else rm -f "\$previous"; fi
mv "\$staged" "\$live" && echo xray_apply=swapped
''';

/// A core that dies on start goes within the first seconds.
final String xrayServingScript =
    '''
sleep 1
for attempt in 1 2 3 4 5; do
  if pidof xray > /dev/null 2>&1; then
    rm -f $xrayPreviousConfigPath
    echo xray_serving=1
    exit 0
  fi
  sleep 1
done
echo xray_serving=0
''';

final String xrayRestoreScript =
    '''
if [ -f $xrayPreviousConfigPath ]; then
  cp $xrayPreviousConfigPath ${xrayContainerPaths.config} && echo xray_restore=done
else
  echo xray_restore=none
fi
''';

String? _marker(String output, String name) {
  for (final line in output.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.startsWith('$name=')) return trimmed.substring(name.length + 1);
  }
  return null;
}
