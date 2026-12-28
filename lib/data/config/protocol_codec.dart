import 'dart:convert';

import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/server.dart';
import 'config_keys.dart';
import 'json_read.dart';
import 'wireguard_conf.dart';
import 'xray_outbound_migration.dart';
import 'xray_udp_masks.dart';

/// The client half is a JSON document serialized into the `last_config`
/// string, the server half is flat.
ProtocolConfig decodeProtocolConfig(
  String protocolName,
  Map<String, Object?> json,
) {
  final server = Map<String, Object?>.of(json)..remove(ConfigKeys.lastConfig);
  final protocol = VpnProtocol.fromWireName(protocolName);
  final stored = _decodeLastConfig(json[ConfigKeys.lastConfig]);
  final client = switch (protocol) {
    VpnProtocol.xray || VpnProtocol.ssXray => currentXrayClient(stored),
    VpnProtocol.awg || VpnProtocol.wireGuard => _dialingRelay(stored),
    _ => stored,
  };

  return switch (protocol) {
    VpnProtocol.awg => AwgProtocolConfig(
      server: server,
      client: client,
      clientConfig: decodeWireGuardClient(client),
    ),
    VpnProtocol.wireGuard => WireGuardProtocolConfig(
      server: server,
      client: client,
      clientConfig: decodeWireGuardClient(client),
    ),
    VpnProtocol.xray || VpnProtocol.ssXray => XrayProtocolConfig(
      server: server,
      client: client,
      protocolName: protocolName,
      clientConfig: _decodeXrayClient(client),
    ),
    VpnProtocol.ikev2 => Ikev2ProtocolConfig(
      server: server,
      client: client,
      clientConfig: _decodeIkev2Client(client),
    ),
    VpnProtocol.openVpn || VpnProtocol.local || null => OpaqueProtocolConfig(
      server: server,
      client: client,
      protocolName: protocolName,
    ),
  };
}

Map<String, Object?> encodeProtocolConfig(ProtocolConfig config) {
  final json = Map<String, Object?>.of(config.server);
  final client = switch (config) {
    AwgProtocolConfig(:final clientConfig) ||
    WireGuardProtocolConfig(
      :final clientConfig,
    ) => _mergeWireGuardClient(config.client, clientConfig),
    _ => config.client,
  };
  if (client.isNotEmpty) {
    json[ConfigKeys.lastConfig] = jsonEncode(client);
  }
  return json;
}

/// The relay of the original's cascade. Its server half names it for new
/// accesses, its client half for this one.
({String? host, int? port}) cascadeOf(Map<String, Object?> json) => (
  host: readString(json, ConfigKeys.cascadeEndpoint),
  port: readInt(json, ConfigKeys.cascadePort),
);

/// [client] with the relay as its only address: beside it the original keeps
/// the server's own, which every reader here would dial.
Map<String, Object?> _dialingRelay(Map<String, Object?> client) {
  final relay = cascadeOf(client);
  if (relay.host == null && relay.port == null) return client;
  final host = relay.host ?? readString(client, ConfigKeys.hostName);
  final port = relay.port ?? readInt(client, ConfigKeys.port);
  final conf = readString(client, ConfigKeys.config);
  return {
      ...client,
      ConfigKeys.hostName: ?host,
      ConfigKeys.port: ?port,
      if (conf != null && host != null && port != null)
        ConfigKeys.config: withConfEndpoint(conf, host, port),
    }
    ..remove(ConfigKeys.cascadeEndpoint)
    ..remove(ConfigKeys.cascadePort);
}

/// Null without a client half: an admin config shared for full access has it
/// stripped and regenerates it over SSH.
WireGuardClientConfig? decodeWireGuardClient(Map<String, Object?> client) {
  final hostName = readString(client, ConfigKeys.hostName);
  final port = readInt(client, ConfigKeys.port);
  final clientIp = readString(client, ConfigKeys.clientIp);
  final privateKey = readString(client, ConfigKeys.clientPrivKey);
  final serverPublicKey = readString(client, ConfigKeys.serverPubKey);

  if (hostName == null ||
      port == null ||
      clientIp == null ||
      privateKey == null ||
      serverPublicKey == null) {
    return null;
  }

  return WireGuardClientConfig(
    hostName: hostName,
    port: port,
    clientIp: clientIp,
    clientPrivateKey: privateKey,
    serverPublicKey: serverPublicKey,
    clientPublicKey: readString(client, ConfigKeys.clientPubKey),
    presharedKey: readString(client, ConfigKeys.pskKey),
    allowedIps: readStringList(client, ConfigKeys.allowedIps),
    mtu: readString(client, ConfigKeys.mtu),
    persistentKeepAlive: readString(client, ConfigKeys.persistentKeepAlive),
  );
}

/// Two dialects: a generated config wraps the document as
/// `{config, localPort, clientId}`, an imported one is the document itself.
/// Whichever arrived is written back untouched.
XrayClientConfig? _decodeXrayClient(Map<String, Object?> client) {
  final wrapped = readString(client, ConfigKeys.config);
  if (wrapped != null) {
    return XrayClientConfig(
      nativeConfig: withUdpHopMasksIn(wrapped),
      localPort:
          readString(client, ConfigKeys.localPort) ??
          readString(client, ConfigKeys.legacyLocalPort),
      clientId: readString(client, ConfigKeys.clientId),
      entrances: {
        for (final entrance in XrayEntrance.values)
          if (xrayEntranceKey(entrance) case final String key)
            if (readString(client, key) case final String document)
              entrance: withUdpHopMasksIn(document),
      },
      first:
          XrayEntrance.values
              .where(
                (entrance) =>
                    entrance.name ==
                    readString(client, ConfigKeys.firstEntrance),
              )
              .firstOrNull ??
          XrayEntrance.main,
    );
  }
  if (readObjectList(client, XrayKeys.outbounds).isEmpty) return null;
  return XrayClientConfig(
    nativeConfig: jsonEncode(client),
    localPort: _socksInboundPort(client),
  );
}

/// Null for a method this build cannot raise, or a half without its secret.
Ikev2ClientConfig? _decodeIkev2Client(Map<String, Object?> client) {
  final hostName = readString(client, ConfigKeys.hostName);
  if (hostName == null) return null;
  final Ikev2Auth? auth = switch (readString(client, Ikev2Keys.auth)) {
    null || Ikev2AuthNames.certificate => switch (readString(
      client,
      ConfigKeys.cert,
    )) {
      final String bundle => Ikev2CertificateAuth(
        bundle: bundle,
        password: readString(client, ConfigKeys.password) ?? '',
      ),
      null => null,
    },
    Ikev2AuthNames.eap => switch ((
      readString(client, Ikev2Keys.eapUser),
      readString(client, Ikev2Keys.eapPassword),
    )) {
      (final String userName, final String password) => Ikev2EapAuth(
        userName: userName,
        password: password,
      ),
      _ => null,
    },
    Ikev2AuthNames.psk => switch (readString(client, Ikev2Keys.psk)) {
      final String secret => Ikev2PskAuth(secret),
      null => null,
    },
    _ => null,
  };
  if (auth == null) return null;
  return Ikev2ClientConfig(
    hostName: hostName,
    auth: auth,
    localId:
        readString(client, Ikev2Keys.localId) ??
        (auth is Ikev2CertificateAuth
            ? readString(client, ConfigKeys.userName)
            : null),
    remoteId: readString(client, Ikev2Keys.remoteId),
    serverCa: readString(client, Ikev2Keys.serverCa),
  );
}

/// A certificate access in the original's own keys, so the original reads it.
Map<String, Object?> encodeIkev2Client(Ikev2ClientConfig config) {
  final json = <String, Object?>{ConfigKeys.hostName: config.hostName};
  switch (config.auth) {
    case Ikev2CertificateAuth(:final bundle, :final password):
      json[ConfigKeys.cert] = bundle;
      json[ConfigKeys.password] = password;
      writeIfPresent(json, ConfigKeys.userName, config.localId);
    case Ikev2EapAuth(:final userName, :final password):
      json[Ikev2Keys.auth] = Ikev2AuthNames.eap;
      json[Ikev2Keys.eapUser] = userName;
      json[Ikev2Keys.eapPassword] = password;
      writeIfPresent(json, Ikev2Keys.localId, config.localId);
    case Ikev2PskAuth(:final secret):
      json[Ikev2Keys.auth] = Ikev2AuthNames.psk;
      json[Ikev2Keys.psk] = secret;
      writeIfPresent(json, Ikev2Keys.localId, config.localId);
  }
  writeIfPresent(json, Ikev2Keys.remoteId, config.remoteId);
  writeIfPresent(json, Ikev2Keys.serverCa, config.serverCa);
  return json;
}

/// [client] with every document's proxies in the form the core reads, or
/// [client] itself when every one already was.
Map<String, Object?> currentXrayClient(Map<String, Object?> client) =>
    _withXrayDocuments(client, withCurrentProxies);

/// [client] with the proxies in the form the original's core reads.
Map<String, Object?> legacyXrayClient(Map<String, Object?> client) =>
    _withXrayDocuments(client, withLegacyProxies);

/// In both dialects of [_decodeXrayClient].
Map<String, Object?> _withXrayDocuments(
  Map<String, Object?> client,
  Map<String, Object?> Function(Map<String, Object?> document) rewrite,
) {
  if (readString(client, ConfigKeys.config) == null) return rewrite(client);
  var changed = false;
  final rewritten = Map<String, Object?>.of(client);
  for (final key in [
    ConfigKeys.config,
    for (final entrance in XrayEntrance.values) ?xrayEntranceKey(entrance),
  ]) {
    final text = readString(client, key);
    final document = text == null ? null : decodeJsonObject(text);
    if (document == null) continue;
    final next = rewrite(document);
    if (identical(next, document)) continue;
    rewritten[key] = jsonEncode(next);
    changed = true;
  }
  return changed ? rewritten : client;
}

/// What `xray_config_data` must contain for the Android module and the desktop
/// service.
Map<String, Object?> encodeXrayClient(XrayClientConfig config) {
  final json = <String, Object?>{ConfigKeys.config: config.nativeConfig};
  writeIfPresent(json, ConfigKeys.localPort, config.localPort);
  writeIfPresent(json, ConfigKeys.clientId, config.clientId);
  return json;
}

/// Where the client half keeps the document of [entrance]. Null for the main
/// one, which is [ConfigKeys.config].
String? xrayEntranceKey(XrayEntrance entrance) => switch (entrance) {
  XrayEntrance.main => null,
  XrayEntrance.masque => ConfigKeys.masqueConfig,
  XrayEntrance.xdrive => ConfigKeys.xdriveConfig,
};

String? _socksInboundPort(Map<String, Object?> document) {
  for (final inbound in readObjectList(document, XrayKeys.inbounds)) {
    if (readString(inbound, XrayKeys.protocol)?.toLowerCase() !=
        XrayKeys.socks) {
      continue;
    }
    return readString(inbound, XrayKeys.port);
  }
  return null;
}

Map<String, Object?> _decodeLastConfig(Object? value) {
  if (value is Map<String, Object?>) return Map<String, Object?>.of(value);
  if (value is! String || value.isEmpty) return <String, Object?>{};
  final Object? decoded;
  try {
    decoded = jsonDecode(value);
  } on FormatException {
    return <String, Object?>{};
  }
  return decoded is Map<String, Object?>
      ? Map<String, Object?>.of(decoded)
      : <String, Object?>{};
}

/// Typed fields win so edits land, while unmodelled keys stay as they were.
Map<String, Object?> _mergeWireGuardClient(
  Map<String, Object?> raw,
  WireGuardClientConfig? typed,
) {
  if (typed == null) return raw;
  final merged = Map<String, Object?>.of(raw);
  merged[ConfigKeys.hostName] = typed.hostName;
  merged[ConfigKeys.port] = typed.port;
  merged[ConfigKeys.clientIp] = typed.clientIp;
  merged[ConfigKeys.clientPrivKey] = typed.clientPrivateKey;
  merged[ConfigKeys.serverPubKey] = typed.serverPublicKey;
  writeIfPresent(merged, ConfigKeys.clientPubKey, typed.clientPublicKey);
  writeIfPresent(merged, ConfigKeys.pskKey, typed.presharedKey);
  writeIfPresent(merged, ConfigKeys.allowedIps, typed.allowedIps);
  writeIfPresent(merged, ConfigKeys.mtu, typed.mtu);
  writeIfPresent(
    merged,
    ConfigKeys.persistentKeepAlive,
    typed.persistentKeepAlive,
  );
  return merged;
}

/// Null where none can be read.
int? stockPortOf(ContainerConfig container) {
  final config = container.protocolConfig;
  return readInt(config.server, ConfigKeys.port) ??
      switch (config) {
        AwgProtocolConfig(:final clientConfig) ||
        WireGuardProtocolConfig(:final clientConfig) => clientConfig?.port,
        _ => null,
      };
}
