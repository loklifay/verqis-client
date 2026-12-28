import 'dart:convert';
import 'dart:isolate';

import 'package:meta/meta.dart';
import 'package:qr/qr.dart';

import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../config/awg_compact_key.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../config/qr_chunks.dart';
import '../config/qt_compression.dart';
import '../config/server_codec.dart';
import '../config/vpn_link.dart';
import '../config/xray_link_format.dart';
import '../config/xray_settings.dart';
import '../install/dns_configurator.dart';
import '../ssh/private_key.dart';

/// `native` is the protocol's own file, usable without this app. `link` is the
/// XRay server as a `vless://` or sibling link, `masque` the XRay document of
/// the MASQUE entrance beside it.
enum ShareFormat { amnezia, native, link, masque }

@immutable
final class SharePayload {
  const SharePayload({
    required this.text,
    required this.fileName,
    required this.qrCodes,
    this.lost = const [],
    this.whole,
  });

  final String text;
  final String fileName;

  /// Empty when the config cannot be shown as a code at all.
  final List<String> qrCodes;

  /// What the format could not carry, by its place in the native document.
  final List<String> lost;

  /// The key with all it holds, where [text] leaves some of it out.
  final ({String text, List<String> qrCodes})? whole;

  /// A file has no length to save on.
  String get fileText => whole?.text ?? text;

  bool get isSeries => qrCodes.length > 1;
}

/// [accessName] joins the server's name, so keys to one server differ. The key
/// names AmneziaDNS where this device asks it, as the original's does. The
/// Drive grant leaves only with the XDRIVE entrance and [includeXdrive].
Server connectionServer(
  Server server,
  List<ContainerConfig> containers, {
  required TrafficPolicy policy,
  String accessName = '',
  bool includeXdrive = false,
}) => Server(
  id: server.id,
  name: accessName.isEmpty ? server.name : '${server.name} · $accessName',
  hostName: server.hostName,
  icon: server.icon,
  containers: [
    for (final container in containers)
      _withoutGrant(container, keepEntrance: includeXdrive),
  ],
  defaultContainerName: containers.first.containerName,
  dns1: usesAmneziaDns(server, policy) ? AmneziaDns.address : server.dns1,
  dns2: server.dns2,
  raw: server.raw,
);

ContainerConfig _withoutGrant(
  ContainerConfig container, {
  required bool keepEntrance,
}) {
  final config = container.protocolConfig;
  if (config is! XrayProtocolConfig) return container;
  final client = config.clientConfig;
  final dropped =
      !keepEntrance && client?.documentOf(XrayEntrance.xdrive) != null;
  return container.copyWith(
    protocolConfig: XrayProtocolConfig(
      server: {
        for (final entry in config.server.entries)
          if (!XraySettingKeys.xdriveSecrets.contains(entry.key))
            entry.key: entry.value,
      },
      client: dropped
          ? {
              for (final entry in config.client.entries)
                if (entry.key != ConfigKeys.xdriveConfig &&
                    entry.key != ConfigKeys.firstEntrance)
                  entry.key: entry.value,
            }
          : config.client,
      protocolName: config.protocolName,
      clientConfig: dropped && client != null
          ? XrayClientConfig(
              nativeConfig: client.nativeConfig,
              localPort: client.localPort,
              clientId: client.clientId,
              entrances: {
                for (final entry in client.entrances.entries)
                  if (entry.key != XrayEntrance.xdrive) entry.key: entry.value,
              },
            )
          : client,
    ),
  );
}

/// No client halves: the receiving side issues its own. Port of
/// `ExportController::generateFullAccessConfig`.
Server fullAccessServer(Server server) => Server(
  id: server.id,
  name: server.name,
  hostName: server.hostName,
  icon: server.icon,
  containers: [
    for (final container in server.containers)
      ContainerConfig(
        containerName: container.containerName,
        protocolConfig: _withoutClient(container.protocolConfig),
      ),
  ],
  defaultContainerName: server.defaultContainerName,
  credentials: server.credentials,
  dns1: server.dns1,
  dns2: server.dns2,
  accessKey: server.accessKey,
  raw: server.raw,
);

/// Unchanged without a passphrase, a key, or when the key is already
/// encrypted. On another isolate: bcrypt at 24 rounds takes about a second.
Future<Server> serverWithClosedKey(Server server, String passphrase) async {
  final credentials = server.credentials;
  if (passphrase.isEmpty || credentials == null) return server;

  final secret = credentials.secretData;
  if (!isPrivateKey(secret) || isEncryptedPrivateKey(secret)) return server;

  return server.copyWith(
    credentials: credentials.copyWith(
      secretData: await Isolate.run(
        () => passphraseProtectedKey(secret, passphrase),
      ),
    ),
  );
}

/// [SharePayload.text] and its codes are the compact key, the whole one stays
/// beside them where it differs.
SharePayload amneziaPayload(Server server, {bool includeCredentials = false}) {
  final document = withLegacyXray(
    encodeServer(server, includeCredentials: includeCredentials),
  );
  final full = jsonEncode(document);
  final short = jsonEncode(compactKeyDocument(document));
  final compact = _amneziaForm(short);
  return SharePayload(
    text: compact.text,
    fileName: '${_fileStem(server.name)}.vpn',
    qrCodes: compact.qrCodes,
    whole: short == full ? null : _amneziaForm(full),
  );
}

({String text, List<String> qrCodes}) _amneziaForm(String document) {
  final compressed = qCompress(utf8.encode(document));
  return (text: vpnLinkOf(compressed), qrCodes: encodeQrChunks(compressed));
}

/// Null when there is no native form, e.g. an admin config with no client half.
SharePayload? nativePayload(Server server, ContainerConfig container) {
  final text = nativeConfigOf(container.protocolConfig);
  if (text == null) return null;
  final protocol = container.container?.protocol;
  return SharePayload(
    text: text,
    fileName: '${_fileStem(server.name)}${_nativeExtension(protocol)}',
    qrCodes: _plainQrCodes(text),
  );
}

/// Null where the protocol has no link, see [xrayShareLinkOf].
SharePayload? linkPayload(Server server, ContainerConfig container) {
  final link = xrayShareLinkOf(container, name: server.name);
  if (link == null) return null;
  return SharePayload(
    text: link.link,
    fileName: '${_fileStem(server.name)}.txt',
    qrCodes: _plainQrCodes(link.link),
    lost: link.lost,
  );
}

/// The XRay server of [container] as a link, or null for any other protocol
/// and for a server without a scheme, such as MASQUE.
XrayShareLink? xrayShareLinkOf(ContainerConfig container, {String? name}) =>
    switch (container.protocolConfig) {
      XrayProtocolConfig(:final clientConfig?) => formatXrayLink(
        clientConfig.nativeConfig,
        name: name,
      ),
      _ => null,
    };

/// The link of [server]'s XRay entrance: the default container's where it has
/// one, else the first that gives a link.
XrayShareLink? serverXrayLink(Server server) {
  final containers = [
    ...server.containers.where(
      (container) => container.containerName == server.defaultContainerName,
    ),
    ...server.containers.where(
      (container) => container.containerName != server.defaultContainerName,
    ),
  ];
  for (final container in containers) {
    if (xrayShareLinkOf(container, name: server.name) case final link?) {
      return link;
    }
  }
  return null;
}

/// Null without a MASQUE document, which only an access issued past the
/// entrance has.
SharePayload? masquePayload(Server server, ContainerConfig container) {
  final text = switch (container.protocolConfig) {
    XrayProtocolConfig(:final clientConfig) => clientConfig?.documentOf(
      XrayEntrance.masque,
    ),
    _ => null,
  };
  if (text == null) return null;
  return SharePayload(
    text: text,
    fileName: '${_fileStem(server.name)}.masque.json',
    qrCodes: _plainQrCodes(text),
  );
}

/// The text itself when one code holds it, so the protocol's own app reads it,
/// otherwise a series, which only this app and the original assemble.
List<String> _plainQrCodes(String text) {
  try {
    QrCode(
      payload: QrPayload.fromString(text),
      errorCorrectLevel: QrErrorCorrectLevel.low,
    );
    return [text];
  } on InputTooLongException {
    return encodeQrChunks(utf8.encode(text));
  }
}

/// The server runs a MASQUE entrance an access is issued past.
bool offersMasque(ContainerConfig container) =>
    switch (container.protocolConfig) {
      XrayProtocolConfig(:final server) =>
        readBool(server, ConfigKeys.isThirdPartyConfig) != true &&
            xrayMasqueOn(server),
      _ => false,
    };

/// The server runs an XDRIVE entrance an access can be issued past.
bool offersXdrive(ContainerConfig container) =>
    offeredXdriveGrant(container) != null;

/// What a receiver of the XDRIVE entrance would hold the keys to.
XrayXdriveGrant? offeredXdriveGrant(ContainerConfig container) =>
    switch (container.protocolConfig) {
      XrayProtocolConfig(:final server)
          when readBool(server, ConfigKeys.isThirdPartyConfig) != true &&
              xrayXdriveOn(server) =>
        xrayXdriveGrant(server),
      _ => null,
    };

String? nativeConfigOf(ProtocolConfig config) => switch (config) {
  XrayProtocolConfig(:final clientConfig) => clientConfig?.nativeConfig,
  AwgProtocolConfig() ||
  WireGuardProtocolConfig() ||
  OpaqueProtocolConfig() => readString(config.client, ConfigKeys.config),
  Ikev2ProtocolConfig() || LocalProtocolConfig() => null,
};

ProtocolConfig _withoutClient(ProtocolConfig config) => switch (config) {
  AwgProtocolConfig() => AwgProtocolConfig(
    server: config.server,
    client: const {},
  ),
  WireGuardProtocolConfig() => WireGuardProtocolConfig(
    server: config.server,
    client: const {},
  ),
  XrayProtocolConfig(:final protocolName) => XrayProtocolConfig(
    server: config.server,
    client: const {},
    protocolName: protocolName,
  ),
  Ikev2ProtocolConfig() => Ikev2ProtocolConfig(
    server: config.server,
    client: const {},
  ),
  OpaqueProtocolConfig(:final protocolName) => OpaqueProtocolConfig(
    server: config.server,
    client: const {},
    protocolName: protocolName,
  ),
  LocalProtocolConfig() => const LocalProtocolConfig(),
};

String _nativeExtension(VpnProtocol? protocol) => switch (protocol) {
  VpnProtocol.awg || VpnProtocol.wireGuard => '.conf',
  VpnProtocol.xray || VpnProtocol.ssXray => '.json',
  VpnProtocol.openVpn => '.ovpn',
  VpnProtocol.ikev2 || VpnProtocol.local || null => '.txt',
};

/// A blacklist, since `\w` is ASCII-only and would empty a Cyrillic name.
final RegExp _unsafeInFileName = RegExp(r'[<>:"/\\|?*\x00-\x1f]+');

String _fileStem(String name) {
  final stem = name.replaceAll(_unsafeInFileName, '_').trim();
  return stem.isEmpty ? 'verqis' : stem;
}
