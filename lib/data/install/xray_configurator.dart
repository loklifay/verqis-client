import 'dart:convert';
import 'dart:math';

import '../../core/errors.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../config/protocol_codec.dart';
import '../config/xray_settings.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';
import 'detached_host_script.dart';
import 'xray_core_version.dart';
import 'xray_own_site.dart';
import 'xray_post_quantum.dart';
import 'xray_server_apply.dart';
import 'xray_site_check.dart';

/// Issues one client for an installed XRay container. The script only makes
/// the keys, `server.json` is written here. XDRIVE goes to another device's
/// access only with [includeXdrive], as it carries the owner's Drive grant.
Future<ProtocolConfig> issueXrayClientConfig({
  required SshSession session,
  required DockerContainer container,
  required String hostName,
  required ProtocolConfig serverConfig,
  bool rewriteServerConfig = false,
  bool includeXdrive = false,
}) async {
  final paths = xrayContainerPaths;
  await requireXrayCoreFor(session, container, serverConfig.server);

  final onServer = await _readServerConfig(session, container);
  final settings = onServer == null && !rewriteServerConfig
      ? await withAnsweringSite(
          session,
          container,
          withoutXrayOwnSite(serverConfig.server),
        )
      : serverConfig.server;
  final existing = rewriteServerConfig ? null : onServer;
  final own = rewriteServerConfig || onServer == null;
  if (own || includeXdrive) {
    await requireGoogleDriveFrames(session, container, settings);
  }

  final clientId = switch ((onServer, rewriteServerConfig)) {
    (null, _) => await _key(session, container, paths.uuid),
    (final document?, false) => _appendClient(document, settings),
    (final document?, true) =>
      _firstClientId(document) ?? await _key(session, container, paths.uuid),
  };

  final security = xraySecurityOf(settings);
  final needsReality = security == 'reality';
  final tlsPin = await _tlsPin(session, container, settings);

  final publicKey = needsReality
      ? await _key(session, container, paths.publicKey)
      : '';
  final shortId = needsReality
      ? await _key(session, container, paths.shortId)
      : '';
  final postQuantum = await xrayPostQuantumKeys(
    session,
    container,
    settings,
    onServer: onServer,
    withXdrive: xrayXdriveOn(settings),
  );

  final masqueIpv6 =
      xrayMasqueOn(settings) && await _goesOutOverIpv6(session, container);

  final document =
      existing ??
      _buildServerConfig(
        settings,
        clientId: clientId,
        privateKey: needsReality
            ? await _key(session, container, paths.privateKey)
            : '',
        shortId: shortId,
        postQuantum: postQuantum,
        masqueIpv6: masqueIpv6,
        keepClients: rewriteServerConfig && onServer != null
            ? _clientsOf(onServer)
            : null,
        earlierNames: _realityNamesOf(onServer),
      );

  _settleFlows(document, settings, ownId: clientId);

  final client = _buildClientConfig(
    settings,
    hostName: hostName,
    clientId: clientId,
    publicKey: publicKey,
    shortId: shortId,
    postQuantum: postQuantum,
    flow: xrayFlowOf(settings),
    tlsPin: tlsPin,
  );
  final ownSite = xrayOwnSiteOf(settings);
  if (existing == null && ownSite != null) {
    await prepareXrayOwnSite(
      session,
      container,
      domain: ownSite,
      hostName: hostName,
    );
    await stageRealityProbe(
      session,
      container,
      server: document,
      client: client,
    );
  } else if (existing == null && needsReality) {
    await checkRealitySite(
      session,
      container,
      server: document,
      client: client,
    );
  }
  await applyXrayServerConfig(
    session,
    container,
    '${jsonEncode(document)}\n',
    pacing: ownSite == null ? const DetachedPacing() : _ownSitePacing,
    site: switch (ownSite) {
      _ when existing != null => null,
      final domain? => ServeOwnSite(domain),
      null => const DropOwnSite(),
    },
  );

  final nativeConfig = jsonEncode(client);

  return _clientHalf(
    settings: own ? settings : _withoutXdriveSecrets(settings),
    nativeConfig: nativeConfig,
    entrances: {
      if (_masqueConfig(
            settings,
            hostName: hostName,
            clientId: clientId,
            tlsPin: tlsPin,
          )
          case final String masque)
        XrayEntrance.masque: masque,
      if (own || includeXdrive)
        if (_xdriveConfig(
              settings,
              hostName: hostName,
              clientId: clientId,
              encryption: postQuantum.xdriveEncryption,
            )
            case final String xdrive)
          XrayEntrance.xdrive: xdrive,
    },
    // This device's own access, rewritten. An issued one starts without it.
    first: rewriteServerConfig
        ? switch (serverConfig) {
            XrayProtocolConfig(:final clientConfig?) => clientConfig.first,
            _ => XrayEntrance.main,
          }
        : XrayEntrance.main,
    clientId: clientId,
    container: container,
  );
}

/// A certificate may take a minute and a half to come, and a refused one two
/// more restarts to put everything back.
const DetachedPacing _ownSitePacing = DetachedPacing(
  bound: Duration(minutes: 5),
);

List<String> _realityNamesOf(Map<String, Object?>? document) {
  final inbound = document == null
      ? null
      : readObjectList(document, 'inbounds').firstOrNull;
  if (inbound == null) return const <String>[];
  return readStringList(
    readObject(readObject(inbound, 'streamSettings'), 'realitySettings'),
    'serverNames',
  );
}

Future<bool> _goesOutOverIpv6(
  SshSession session,
  DockerContainer container,
) async {
  final route = await session.run(
    'sudo docker exec ${container.wireName} ip -6 route show default',
  );
  return route.stdout.trim().isNotEmpty;
}

Map<String, Object?> _withoutXdriveSecrets(Map<String, Object?> settings) => {
  for (final entry in settings.entries)
    if (!XraySettingKeys.xdriveSecrets.contains(entry.key))
      entry.key: entry.value,
};

String? _xdriveConfig(
  Map<String, Object?> settings, {
  required String hostName,
  required String clientId,
  required String? encryption,
}) => switch ((xrayXdriveGrant(settings), encryption)) {
  (final grant?, final String encryption) when xrayXdriveOn(settings) =>
    jsonEncode(
      _buildXdriveClientConfig(
        hostName: hostName,
        clientId: clientId,
        encryption: encryption,
        grant: grant,
      ),
    ),
  _ => null,
};

String? _masqueConfig(
  Map<String, Object?> settings, {
  required String hostName,
  required String clientId,
  required String? tlsPin,
}) => xrayMasqueOn(settings) && tlsPin != null
    ? jsonEncode(
        _buildMasqueClientConfig(
          settings,
          hostName: hostName,
          clientId: clientId,
          tlsPin: tlsPin,
        ),
      )
    : null;

/// Rebuilds the client half of an existing access without touching the server.
Future<ProtocolConfig> xrayClientConfigFor({
  required SshSession session,
  required DockerContainer container,
  required String hostName,
  required ProtocolConfig serverConfig,
  required String clientId,
}) async {
  final settings = serverConfig.server;
  final paths = xrayContainerPaths;
  await requireXrayCoreFor(session, container, settings);
  final needsReality = xraySecurityOf(settings) == 'reality';
  final onServer = await _readServerConfig(session, container);
  final entry = _clientEntry(onServer, clientId);
  final tlsPin = await _tlsPin(session, container, settings);

  final nativeConfig = jsonEncode(
    _buildClientConfig(
      settings,
      hostName: hostName,
      clientId: clientId,
      publicKey: needsReality
          ? await _key(session, container, paths.publicKey)
          : '',
      shortId: needsReality
          ? await _key(session, container, paths.shortId)
          : '',
      postQuantum: await xrayPostQuantumKeys(
        session,
        container,
        settings,
        onServer: onServer,
      ),
      flow: entry == null
          ? xrayFlowOf(settings)
          : xrayClientFlow(settings, readString(entry, 'flow') ?? ''),
      tlsPin: tlsPin,
    ),
  );

  return _clientHalf(
    settings: settings,
    nativeConfig: nativeConfig,
    entrances: {
      if (_masqueConfig(
            settings,
            hostName: hostName,
            clientId: clientId,
            tlsPin: tlsPin,
          )
          case final String masque)
        XrayEntrance.masque: masque,
    },
    clientId: clientId,
    container: container,
  );
}

XrayProtocolConfig _clientHalf({
  required Map<String, Object?> settings,
  required String nativeConfig,
  required Map<XrayEntrance, String> entrances,
  required String clientId,
  required DockerContainer container,
  XrayEntrance first = XrayEntrance.main,
}) => XrayProtocolConfig(
  server: settings,
  client: <String, Object?>{
    ConfigKeys.config: nativeConfig,
    ConfigKeys.localPort: XrayDefaults.localProxyPort,
    ConfigKeys.clientId: clientId,
    for (final MapEntry(key: entrance, value: document) in entrances.entries)
      if (xrayEntranceKey(entrance) case final String key) key: document,
    if (first != XrayEntrance.main && entrances.containsKey(first))
      ConfigKeys.firstEntrance: first.name,
  },
  protocolName: container.protocol.wireName,
  clientConfig: XrayClientConfig(
    nativeConfig: nativeConfig,
    localPort: XrayDefaults.localProxyPort,
    clientId: clientId,
    entrances: entrances,
    first: entrances.containsKey(first) ? first : XrayEntrance.main,
  ),
);

Map<String, Object?> _buildServerConfig(
  Map<String, Object?> settings, {
  required String clientId,
  required String privateKey,
  required String shortId,
  required XrayPostQuantumKeys postQuantum,
  bool masqueIpv6 = false,
  List<Object?>? keepClients,
  List<String> earlierNames = const <String>[],
}) {
  final stream = buildXrayStreamSettings(settings, side: XraySide.server);
  if (stream['tlsSettings'] case final Map<String, Object?> tls) {
    tls['certificates'] = <Object?>[
      <String, Object?>{
        'certificateFile': xrayContainerPaths.tlsCertificate,
        'keyFile': xrayContainerPaths.tlsKey,
      },
    ];
  }
  if (xraySecurityOf(settings) == 'reality') {
    stream['realitySettings'] = xrayServerReality(
      settings,
      privateKey: privateKey,
      shortId: shortId,
      mldsa65Seed: postQuantum.mldsa65Seed,
      earlierNames: earlierNames,
    );
  }

  return <String, Object?>{
    'log': <String, Object?>{'loglevel': 'error'},
    'inbounds': <Object?>[
      <String, Object?>{
        'port': xrayMainPortOf(settings),
        'protocol': 'vless',
        'settings': <String, Object?>{
          'clients': keepClients ?? <Object?>[_client(settings, clientId)],
          'decryption': postQuantum.vlessDecryption ?? 'none',
        },
        'streamSettings': stream,
      },
      if (xrayMasqueOn(settings)) xrayMasqueInbound(settings, ipv6: masqueIpv6),
      if ((xrayXdriveGrant(settings), postQuantum.xdriveDecryption)
          case (final grant?, final String decryption)
          when xrayXdriveOn(settings))
        xrayXdriveInbound(grant: grant, decryption: decryption),
    ],
    'outbounds': <Object?>[
      <String, Object?>{'protocol': 'freedom'},
    ],
  };
}

const String _masqueInboundTag = 'masque-in';

/// The server's own address in the pool clients are given addresses from,
/// clear of AmneziaWG's `10.8.x`, Docker's `172.x` and AmneziaDNS.
const String _masquePool = '10.244.0.1/16';

/// A unique local prefix: the container's own IPv6 goes out by NAT, as IPv4.
const String _masquePoolV6 = 'fd24:4ac0:6d71::1/64';

/// Its users are the VLESS clients, mirrored by [withMasqueUsers] on every
/// write. The certificate is the one TLS would use, made if missing.
/// [ipv6] only where the container has a way out over IPv6.
Map<String, Object?> xrayMasqueInbound(
  Map<String, Object?> settings, {
  bool ipv6 = false,
}) => <String, Object?>{
  'tag': _masqueInboundTag,
  'port': xrayMasquePortOf(settings),
  'protocol': 'masque',
  'settings': <String, Object?>{
    'users': <Object?>[],
    'address': <String>[_masquePool, if (ipv6) _masquePoolV6],
  },
  'streamSettings': <String, Object?>{
    'network': 'masque',
    'security': 'tls',
    'tlsSettings': <String, Object?>{
      'alpn': <String>['h3'],
      'certificates': <Object?>[
        <String, Object?>{
          'certificateFile': xrayContainerPaths.tlsCertificate,
          'keyFile': xrayContainerPaths.tlsKey,
        },
      ],
    },
  },
};

const String _xdriveInboundTag = 'xdrive-in';

/// The transport listens on nothing: both ends poll the folder, so the port
/// only has to be one, as the core asks of XDRIVE.
const int _xdrivePort = 8444;

Map<String, Object?> _xdriveStream(XrayXdriveGrant grant) => <String, Object?>{
  'network': 'xdrive',
  'xdriveSettings': switch (grant) {
    XrayGoogleDriveGrant() => <String, Object?>{
      'service': XrayXdriveStorages.googleDrive,
      'secrets': <String>[
        grant.clientId,
        grant.clientSecret,
        grant.refreshToken,
      ],
      'remoteFolder': grant.folder,
    },
    XrayS3Grant() => <String, Object?>{
      'service': XrayXdriveStorages.s3,
      'secrets': <String>[grant.accessKey, grant.secretKey],
      'remoteFolder': grant.folder,
      's3': <String, Object?>{
        'endpoint': grant.endpoint,
        if (grant.region.isNotEmpty) 'region': grant.region,
        'bucket': grant.bucket,
        'pathStyle': grant.pathStyle,
      },
    },
  },
};

/// VLESS with its clients mirrored by [withXdriveClients] on every write. The
/// core refuses XDRIVE without VLESS Encryption and with a flow.
Map<String, Object?> xrayXdriveInbound({
  required XrayXdriveGrant grant,
  required String decryption,
}) => <String, Object?>{
  'tag': _xdriveInboundTag,
  'port': _xdrivePort,
  'protocol': 'vless',
  'settings': <String, Object?>{
    'clients': <Object?>[],
    'decryption': decryption,
  },
  'streamSettings': _xdriveStream(grant),
};

/// No Mux: the core turns it on for an XDRIVE client itself, 128 connections to
/// a session, since one session per file exchange would be one poll per
/// connection.
Map<String, Object?> _buildXdriveClientConfig({
  required String hostName,
  required String clientId,
  required String encryption,
  required XrayXdriveGrant grant,
}) => _clientDocument(<String, Object?>{
  'protocol': 'vless',
  'settings': <String, Object?>{
    'address': hostName,
    'port': _xdrivePort,
    'id': clientId,
    'encryption': encryption,
  },
  'streamSettings': _xdriveStream(grant),
});

/// The access's id is its name and its password, as the id alone admits it
/// to VLESS: one secret, revoked and limited once for both entrances.
Map<String, Object?> _buildMasqueClientConfig(
  Map<String, Object?> settings, {
  required String hostName,
  required String clientId,
  required String tlsPin,
}) => _clientDocument(<String, Object?>{
  'protocol': 'masque',
  'settings': <String, Object?>{
    'address': hostName,
    'port': xrayMasquePortOf(settings),
  },
  'streamSettings': <String, Object?>{
    'network': 'masque',
    'security': 'tls',
    'tlsSettings': <String, Object?>{
      'serverName': _certificateName(settings),
      'alpn': <String>['h3'],
      'pinnedPeerCertSha256': tlsPin,
    },
    'masqueSettings': <String, Object?>{'user': clientId, 'pass': clientId},
  },
});

Map<String, Object?> _buildClientConfig(
  Map<String, Object?> settings, {
  required String hostName,
  required String clientId,
  required String publicKey,
  required String shortId,
  required XrayPostQuantumKeys postQuantum,
  required String flow,
  required String? tlsPin,
}) {
  final stream = buildXrayStreamSettings(settings, side: XraySide.client);
  if ((stream['tlsSettings'], tlsPin) case (
    final Map<String, Object?> tls,
    final String pin,
  )) {
    tls['pinnedPeerCertSha256'] = pin;
  }
  if (xraySecurityOf(settings) == 'reality') {
    stream['realitySettings'] = xrayClientReality(
      settings,
      publicKey: publicKey,
      shortId: shortId,
      mldsa65Verify: postQuantum.mldsa65Verify,
    );
  }

  return _clientDocument(<String, Object?>{
    'protocol': 'vless',
    'settings': <String, Object?>{
      'address': hostName,
      'port': xrayMainPortOf(settings),
      'id': clientId,
      'encryption': postQuantum.vlessEncryption ?? 'none',
      if (flow.isNotEmpty) 'flow': flow,
    },
    'streamSettings': stream,
  });
}

/// A client's document: [outbound] behind the local SOCKS port the app talks
/// to.
Map<String, Object?> _clientDocument(Map<String, Object?> outbound) =>
    <String, Object?>{
      'log': <String, Object?>{'loglevel': 'error'},
      'inbounds': <Object?>[
        <String, Object?>{
          'listen': XrayDefaults.localListenAddress,
          'port': int.parse(XrayDefaults.localProxyPort),
          'protocol': XrayKeys.socks,
          'settings': <String, Object?>{'udp': true},
        },
      ],
      'outbounds': <Object?>[outbound],
    };

List<Object?>? _clientsOf(Map<String, Object?> document) {
  final inbound = readObjectList(document, XrayKeys.inbounds).firstOrNull;
  if (inbound == null) return null;
  final clients = readObjectList(
    readObject(inbound, XrayKeys.settings),
    'clients',
  );
  return clients.isEmpty ? null : <Object?>[...clients];
}

/// Only this device's entry follows the settings: the others keep the flow
/// their issued configs send.
void _settleFlows(
  Map<String, Object?> document,
  Map<String, Object?> settings, {
  required String ownId,
}) {
  final inbound = readObjectList(document, XrayKeys.inbounds).firstOrNull;
  if (inbound == null) return;
  final clients = readObject(inbound, XrayKeys.settings)['clients'];
  if (clients is! List<Object?>) return;
  for (final client in clients) {
    if (client is! Map<String, Object?>) continue;
    final flow = readString(client, 'id') == ownId
        ? xrayServerFlow(xrayFlowOf(settings))
        : xrayServerFlow(readString(client, 'flow') ?? '');
    if (flow.isEmpty) {
      client.remove('flow');
    } else {
      client['flow'] = flow;
    }
  }
}

Map<String, Object?>? _clientEntry(
  Map<String, Object?>? document,
  String clientId,
) {
  if (document == null) return null;
  for (final client in _clientsOf(document) ?? const <Object?>[]) {
    if (client is Map<String, Object?> &&
        readString(client, 'id') == clientId) {
      return client;
    }
  }
  return null;
}

String? _firstClientId(Map<String, Object?> document) {
  final clients = _clientsOf(document);
  if (clients == null || clients.isEmpty) return null;
  final first = clients.first;
  return first is Map<String, Object?> ? readString(first, 'id') : null;
}

Map<String, Object?> _client(Map<String, Object?> settings, String id) {
  final entry = <String, Object?>{'id': id};
  final flow = xrayServerFlow(xrayFlowOf(settings));
  if (flow.isNotEmpty) entry['flow'] = flow;
  return entry;
}

/// Each config gets its own id, so revoking one leaves the others.
String _appendClient(
  Map<String, Object?> document,
  Map<String, Object?> settings,
) {
  final inbounds = readObjectList(document, XrayKeys.inbounds);
  if (inbounds.isEmpty) {
    throw const ServerFailure(ServerFailureReason.containerMissing);
  }
  final inbound = inbounds.first;
  final inboundSettings = Map<String, Object?>.of(
    readObject(inbound, XrayKeys.settings),
  );
  final clients = <Object?>[...readObjectList(inboundSettings, 'clients')];

  final id = _newClientId();
  clients.add(_client(settings, id));
  inboundSettings['clients'] = clients;
  inbound[XrayKeys.settings] = inboundSettings;
  document[XrayKeys.inbounds] = <Object?>[inbound, ...inbounds.skip(1)];
  return id;
}

String _newClientId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}

/// The certificate is self-signed and made once, so the client trusts it by
/// its hash. A new one would cut off every access issued under TLS.
Future<String?> _tlsPin(
  SshSession session,
  DockerContainer container,
  Map<String, Object?> settings,
) async {
  if (xraySecurityOf(settings) != 'tls' && !xrayMasqueOn(settings)) {
    return null;
  }
  final answer = await session.runScriptInContainer(
    container.wireName,
    xrayTlsCertificateScript(_certificateName(settings)),
  );
  for (final line in answer.output.split('\n')) {
    final trimmed = line.trim();
    if (!trimmed.startsWith(_pinMarker)) continue;
    final pin = trimmed.substring(_pinMarker.length);
    if (_sha256Hex.hasMatch(pin)) return pin;
  }
  throw const ServerFailure(ServerFailureReason.xrayTlsCertificateFailed);
}

const String _pinMarker = 'xray_tls_pin=';

final RegExp _sha256Hex = RegExp(r'^[0-9a-f]{64}$');

final RegExp _hostName = RegExp(
  r'^[A-Za-z0-9]([A-Za-z0-9.-]{0,251}[A-Za-z0-9])?$',
);

/// Named after the SNI rather than the product, so the certificate a prober
/// gets does not say whose it is. Anything but a host name falls back to the
/// default site, since the name lands in a shell line.
String _certificateName(Map<String, Object?> settings) {
  final sni = xraySetting(settings, XraySettingKeys.sni);
  final name = sni.isEmpty ? xraySetting(settings, XraySettingKeys.site) : sni;
  return _hostName.hasMatch(name) ? name : XrayDefaults.site;
}

/// Written under temporary names first, so a failed run leaves no half of a
/// pair.
String xrayTlsCertificateScript(String name) =>
    '''
cert=${xrayContainerPaths.tlsCertificate}
key=${xrayContainerPaths.tlsKey}
has_file() { [ -f "\$1" ] && [ -n "\$(tr -d '[:space:]' < "\$1" 2>/dev/null)" ]; }
if ! has_file "\$cert" || ! has_file "\$key"; then
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \\
    -days 3650 -subj "/CN=$name" -addext "subjectAltName=DNS:$name" \\
    -keyout "\$key.tmp" -out "\$cert.tmp" > /dev/null 2>&1 \\
    && mv "\$key.tmp" "\$key" && mv "\$cert.tmp" "\$cert"
  rm -f "\$key.tmp" "\$cert.tmp"
fi
pin=\$(openssl x509 -noout -fingerprint -sha256 -in "\$cert" 2>/dev/null \\
  | sed 's/.*=//' | tr -d ':' | tr 'A-F' 'a-f')
echo "$_pinMarker\$pin"
''';

Future<Map<String, Object?>?> _readServerConfig(
  SshSession session,
  DockerContainer container,
) async {
  final text = await session.readTextFromContainer(
    container.wireName,
    xrayContainerPaths.config,
  );
  if (text.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(text);
    return decoded is Map<String, Object?> ? decoded : null;
  } on FormatException {
    return null;
  }
}

Future<String> _key(
  SshSession session,
  DockerContainer container,
  String path,
) async {
  final value = (await session.readTextFromContainer(
    container.wireName,
    path,
  )).replaceAll(RegExp(r'\s'), '');
  if (value.isEmpty) {
    throw const ServerFailure(ServerFailureReason.containerMissing);
  }
  return value;
}
