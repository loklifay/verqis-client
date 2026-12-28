import 'dart:convert';

import '../../core/errors.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../config/json_read.dart';
import '../config/xray_settings.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';

/// REALITY borrows its handshake from the site: with the site gone, or one
/// whose answer it cannot use, no client gets through.
enum _SiteVerdict {
  carries,

  /// The certificate leaves no room for the ML-DSA-65 signature.
  short,
  refused,
  unknown,
}

/// Ports of the probe pair on the loopback, away from what the live core
/// binds.
const int _probeServerPort = 61080;
const int _probeSocksPort = 61081;

/// The pair a second core on the loopback answers with: the first entrance of
/// [server], with REALITY logging its handshake, and the client that would
/// connect to it.
({String server, String client}) realityProbeDocuments({
  required Map<String, Object?> server,
  required Map<String, Object?> client,
}) {
  final probeServer = jsonObjectCopy(server)..['log'] = {'loglevel': 'info'};
  final inbound = readObjectList(probeServer, 'inbounds').firstOrNull;
  if (inbound != null) {
    inbound['listen'] = '127.0.0.1';
    inbound['port'] = _probeServerPort;
    final stream = readObject(inbound, 'streamSettings');
    inbound['streamSettings'] = {
      ...stream,
      'realitySettings': {
        ...readObject(stream, 'realitySettings'),
        'show': true,
      },
    };
    // The live core holds the ports of the others.
    probeServer['inbounds'] = [inbound];
  }

  final probeClient = jsonObjectCopy(client);
  final socks = readObjectList(probeClient, 'inbounds').firstOrNull;
  if (socks != null) socks['port'] = _probeSocksPort;
  final outbound = readObjectList(probeClient, 'outbounds').firstOrNull;
  if (outbound?['settings'] case final Map<String, Object?> target) {
    target['address'] = '127.0.0.1';
    target['port'] = _probeServerPort;
  }
  return (server: jsonEncode(probeServer), client: jsonEncode(probeClient));
}

const String _probeServerPath = '/opt/amnezia/xray/reality-probe-server.json';
const String _probeClientPath = '/opt/amnezia/xray/reality-probe-client.json';

/// Refuses [server] before the live core gets it, when REALITY cannot use its
/// site. Only a handshake tells, so a second core makes one. A probe that did
/// not run says nothing and lets the document through.
Future<void> checkRealitySite(
  SshSession session,
  DockerContainer container, {
  required Map<String, Object?> server,
  required Map<String, Object?> client,
}) async {
  switch (await _probe(session, container, server: server, client: client)) {
    case _SiteVerdict.short:
      throw const ServerFailure(ServerFailureReason.xrayMldsa65SiteTooShort);
    case _SiteVerdict.refused:
      throw const ServerFailure(ServerFailureReason.xrayRealitySiteRefused);
    case _SiteVerdict.carries || _SiteVerdict.unknown:
  }
}

Future<_SiteVerdict> _probe(
  SshSession session,
  DockerContainer container, {
  required Map<String, Object?> server,
  required Map<String, Object?> client,
}) async {
  await stageRealityProbe(session, container, server: server, client: client);
  final answer = await session.runScriptInContainer(
    container.wireName,
    realityProbeScript,
  );
  return _SiteVerdict.values.firstWhere(
    (verdict) => answer.output.contains('reality_probe=${verdict.name}'),
    orElse: () => _SiteVerdict.unknown,
  );
}

/// Puts down what [realityProbeScript] reads and removes.
Future<void> stageRealityProbe(
  SshSession session,
  DockerContainer container, {
  required Map<String, Object?> server,
  required Map<String, Object?> client,
}) async {
  final probe = realityProbeDocuments(server: server, client: client);
  await session.uploadTextToContainer(
    container.wireName,
    probe.server,
    _probeServerPath,
  );
  await session.uploadTextToContainer(
    container.wireName,
    probe.client,
    _probeClientPath,
  );
}

const String realityProbeScript =
    '''
log=/tmp/reality-probe.log
xray run -config $_probeServerPath > "\$log" 2>&1 &
server=\$!
xray run -config $_probeClientPath > /dev/null 2>&1 &
client=\$!
curl -s -o /dev/null -m 8 --retry 5 --retry-connrefused --retry-delay 1 \\
  --socks5-hostname 127.0.0.1:$_probeSocksPort \\
  https://www.gstatic.com/generate_204 &
verdict=
for second in 1 2 3 4 5 6 7 8; do
  sleep 1
  if grep -q 'padding: -' "\$log"; then
    verdict=short
  elif grep -q 'hs.handshake() err: <nil>' "\$log"; then
    verdict=carries
  fi
  [ -n "\$verdict" ] && break
done
if [ -z "\$verdict" ]; then
  verdict=unknown
  grep -q 'REALITY remoteAddr' "\$log" && verdict=refused
fi
kill \$server \$client 2> /dev/null
echo "reality_probe=\$verdict"
rm -f "\$log" $_probeServerPath $_probeClientPath
''';

/// [settings] of a new server with the first of the listed sites that answers
/// it. A site or an SNI chosen by hand stays, for [checkRealitySite] to judge.
Future<Map<String, Object?>> withAnsweringSite(
  SshSession session,
  DockerContainer container,
  Map<String, Object?> settings,
) async {
  const sites = XrayDefaults.installSites;
  final own = sites.indexOf(xraySetting(settings, XraySettingKeys.site));
  if (own < 0 ||
      xraySecurityOf(settings) != 'reality' ||
      xraySetting(settings, XraySettingKeys.sni).isNotEmpty) {
    return settings;
  }
  final answered = await _answering(session, container, [
    ...sites.skip(own),
    ...sites.take(own),
  ]);
  return answered == null
      ? settings
      : {...settings, XraySettingKeys.site: answered};
}

/// A name in the public DNS: any other target is a site of the owner's own.
final RegExp _publicName = RegExp(
  r'^[A-Za-z0-9][A-Za-z0-9.-]{0,240}\.[A-Za-z][A-Za-z0-9-]*$',
);

const String _httpsPort = ':443';

/// Any user will do: the pair never leaves the loopback.
const String _probeUser = '00000000-0000-4000-8000-000000000001';

/// The site of the server's REALITY when it cuts every client off. Null too
/// where the machine reaches no other site either, which says nothing of this
/// one. A site that answers costs one request.
Future<String?> deadRealitySite(
  SshSession session,
  DockerContainer container,
) async {
  final document = decodeJsonObject(
    await session.readTextFromContainer(
      container.wireName,
      xrayContainerPaths.config,
    ),
  );
  final inbound = document == null
      ? null
      : readObjectList(document, 'inbounds').firstOrNull;
  if (inbound == null) return null;
  final reality = readObject(
    readObject(inbound, 'streamSettings'),
    'realitySettings',
  );
  final target = readString(reality, 'dest') ?? readString(reality, 'target');
  if (target == null || !target.endsWith(_httpsPort)) return null;
  final site = target.substring(0, target.length - _httpsPort.length);
  if (!_publicName.hasMatch(site)) return null;

  final control = XrayDefaults.installSites.firstWhere(
    (other) => other != site,
  );
  if (await _answering(session, container, [site, control]) != control) {
    return null;
  }

  final publicKey = await session.readTextFromContainer(
    container.wireName,
    xrayContainerPaths.publicKey,
  );
  final verdict = await _probe(
    session,
    container,
    server: {
      'inbounds': [
        {
          'protocol': 'vless',
          'settings': {
            'clients': [
              {'id': _probeUser},
            ],
            'decryption': 'none',
          },
          'streamSettings': {'security': 'reality', 'realitySettings': reality},
        },
      ],
      'outbounds': [
        {'protocol': 'freedom'},
      ],
    },
    client: {
      'inbounds': [
        {'listen': '127.0.0.1', 'protocol': 'socks'},
      ],
      'outbounds': [
        {
          'protocol': 'vless',
          'settings': {'id': _probeUser, 'encryption': 'none'},
          'streamSettings': {
            'security': 'reality',
            'realitySettings': {
              'serverName': readStringList(reality, 'serverNames').firstOrNull,
              'shortId': readStringList(reality, 'shortIds').firstOrNull,
              'publicKey': publicKey.trim(),
              'fingerprint': XrayDefaults.fingerprint,
            },
          },
        },
      ],
    },
  );
  return verdict == _SiteVerdict.refused ? site : null;
}

/// The first of [sites] that answers over TLS 1.3, which REALITY asks for.
Future<String?> _answering(
  SshSession session,
  DockerContainer container,
  List<String> sites,
) async {
  final answer = await session.runScriptInContainer(container.wireName, '''
for site in ${sites.join(' ')}; do
  if curl -s -o /dev/null -m 6 --tlsv1.3 "https://\$site/"; then
    echo "reality_site=\$site"
    break
  fi
done
''');
  return sites
      .where((site) => answer.output.contains('reality_site=$site\n'))
      .firstOrNull;
}
