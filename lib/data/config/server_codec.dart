/// Keys this port adds to the original's document: the `stored...` ones are
/// local state, stripped on export unless `includeLocalState`. [keyBoundRulesKey]
/// and [keyLimitKey] are the condition an access is handed over with and always travel.
library;

import 'dart:convert';

import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/access_limit.dart';
import '../../domain/server/multihop.dart';
import '../../domain/server/obfuscation_handover.dart';
import '../../domain/server/fallback_scope.dart';
import '../../domain/server/server.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/traffic/managed_rules.dart';
import '../../domain/traffic/traffic_rule.dart';
import 'config_keys.dart';
import 'knock_codec.dart';
import 'access_limit_codec.dart';
import 'json_read.dart';
import 'multihop_codec.dart';
import 'key_bound_rules_codec.dart';
import 'managed_rules_codec.dart';
import 'obfuscation_handover_codec.dart';
import 'protocol_codec.dart';
import 'traffic_cover_codec.dart';
import 'vpn_link.dart';

/// Meaningless outside this installation.
const String storedServerIdKey = 'serverId';

/// The original's own id field, which `Servers/defaultServerId` names.
const String originalServerIdKey = 'storageServerId';

/// Travels as a symbol or a flag. A picture exists only on this device.
const String serverIconKey = 'serverIcon';

/// Kept out of the quick picker.
const String storedServerHiddenKey = 'serverHidden';

/// How far the fallback chain goes from this server. Absent is the standard.
const String storedFallbackScopeKey = 'serverFallbackScope';

/// An instant in UTC, ISO 8601, see [Server.namesOnDeviceUntil].
const String storedNamesOnDeviceKey = 'namesOnDeviceUntil';

/// The address issued keys are handed out with, when it differs from the one
/// the server was installed at. Local: a link already carries its endpoint.
const String storedPublicHostKey = 'publicHost';

const String storedPatchesKey = 'serverPatches';

/// Rules for the next access issued from a container, a draft.
const String storedIssuedRulesKey = 'issuedRules';

/// Not a patch: cover changes nothing on any server.
const String storedTrafficCoverKey = 'trafficCover';

const String storedMultihopExitKey = 'multihopExit';
const String storedClientEntryKey = 'clientEntry';
const String storedMiddleHopsKey = 'middleHops';
const String storedSpareEntryKey = 'spareEntry';

const String keyBoundRulesKey = 'keyBoundRules';

/// The server enforces the limit, this tells the holder before the tunnel stops.
const String keyLimitKey = 'keyLimit';

/// Travels: the subnet is a fact about the server, and the receiver of an
/// imported config would otherwise guess it again.
const String tunnelSubnetsKey = 'tunnelSubnets';

/// Travels: the holder of the key fetches its server's rule set from there.
const String managedRulesKey = 'managedRules';

/// Travels: the holder of the key fetches the next obfuscation set from there.
const String nextObfuscationKey = 'nextObfuscation';

/// The set the fallback tries beside the config's own.
const String storedSecondObfuscationKey = 'secondObfuscation';

/// The public half of the key this installation put into `authorized_keys`.
/// Travels with the credentials: a full-access link carries the private half
/// in [ConfigKeys.password], and the receiver needs this line to revoke it.
const String _accessKeyKey = 'amneziaClientAccessKey';

/// Travels with the credentials: without it a full-access link hands over an
/// unreachable address.
const String jumpHostKey = 'sshJumpHost';

/// The original's `currentConfigFormatVersion`. A later one is refused, since
/// these fields would misread it silently. An absent one predates it.
const int _configFormatVersion = 1;

bool isSupportedFormatVersion(Map<String, Object?> json) =>
    (readInt(json, ConfigKeys.formatVersion) ?? 0) <= _configFormatVersion;

/// Everything else is carried through so a re-export stays the imported config.
const Set<String> _typedServerKeys = {
  ConfigKeys.description,
  ConfigKeys.hostName,
  ConfigKeys.userName,
  ConfigKeys.password,
  ConfigKeys.port,
  jumpHostKey,
  _accessKeyKey,
  ConfigKeys.containers,
  ConfigKeys.defaultContainer,
  ConfigKeys.dns1,
  ConfigKeys.dns2,
  storedServerIdKey,
  serverIconKey,
  storedServerHiddenKey,
  storedFallbackScopeKey,
  storedNamesOnDeviceKey,
  storedPublicHostKey,
};

Server decodeServer({required String id, required Map<String, Object?> json}) {
  final containers = [
    for (final entry in readObjectList(json, ConfigKeys.containers))
      _decodeContainer(entry),
  ];

  final hostName =
      readString(json, ConfigKeys.hostName) ?? _hostNameOf(containers) ?? '';

  return Server(
    id: id,
    name:
        readString(json, ConfigKeys.description) ??
        (hostName.isEmpty ? id : hostName),
    hostName: hostName,
    containers: containers,
    defaultContainerName: switch (readString(
      json,
      ConfigKeys.defaultContainer,
    )) {
      final String name => DockerContainer.currentWireName(name),
      null => null,
    },
    credentials: _decodeCredentials(json),
    dns1: readString(json, ConfigKeys.dns1),
    dns2: readString(json, ConfigKeys.dns2),
    icon: ChosenIcon.parse(readString(json, serverIconKey)),
    accessKey: readString(json, _accessKeyKey),
    publicHost: readString(json, storedPublicHostKey),
    hidden: readBool(json, storedServerHiddenKey) ?? false,
    fallbackScope: FallbackScope.parse(
      readString(json, storedFallbackScopeKey),
    ),
    namesOnDeviceUntil: switch (readString(json, storedNamesOnDeviceKey)) {
      final String until => DateTime.tryParse(until),
      null => null,
    },
    knock: decodeKnock(json),
    raw: {
      for (final entry in json.entries)
        if (!_typedServerKeys.contains(entry.key)) entry.key: entry.value,
    },
  );
}

/// [includeCredentials] is off by default: SSH access is not part of a shared
/// link. [includeLocalState] is for storage and stays off on export.
Map<String, Object?> encodeServer(
  Server server, {
  bool includeCredentials = false,
  bool includeLocalState = false,
}) {
  final json = Map<String, Object?>.of(server.raw);
  json[ConfigKeys.formatVersion] = _configFormatVersion;

  encodeKnock(json, server.knock, includeLocalState: includeLocalState);
  writeIfPresent(json, ConfigKeys.description, server.name);
  writeIfPresent(json, ConfigKeys.hostName, server.hostName);
  writeIfPresent(json, ConfigKeys.dns1, server.dns1);
  writeIfPresent(json, ConfigKeys.dns2, server.dns2);
  writeIfPresent(
    json,
    ConfigKeys.defaultContainer,
    server.defaultContainerName,
  );
  if (server.icon case final icon?
      when includeLocalState || icon is! PictureIcon) {
    json[serverIconKey] = icon.storedValue;
  }

  final accessKey = server.accessKey;
  if ((includeLocalState || includeCredentials) && accessKey != null) {
    json[_accessKeyKey] = accessKey;
  } else {
    json.remove(_accessKeyKey);
  }

  final credentials = server.credentials;
  if (includeCredentials && credentials != null) {
    json[ConfigKeys.userName] = credentials.userName;
    json[ConfigKeys.password] = credentials.secretData;
    json[ConfigKeys.port] = credentials.port;
    final jump = credentials.jumpHost;
    if (jump == null) {
      json.remove(jumpHostKey);
    } else {
      json[jumpHostKey] = {
        ConfigKeys.hostName: jump.hostName,
        ConfigKeys.userName: jump.credentials.userName,
        ConfigKeys.password: jump.credentials.secretData,
        ConfigKeys.port: jump.credentials.port,
      };
    }
  } else {
    json.remove(ConfigKeys.userName);
    json.remove(ConfigKeys.password);
    json.remove(ConfigKeys.port);
    json.remove(jumpHostKey);
  }

  if (server.containers.isNotEmpty) {
    json[ConfigKeys.containers] = [
      for (final container in server.containers)
        _encodeContainer(container, includeLocalState: includeLocalState),
    ];
  }

  return json;
}

/// Without SSH credentials, packed as the original packs it.
String exportServerLink(Server server) => encodeVpnLink(
  utf8.encode(jsonEncode(withLegacyXray(encodeServer(server)))),
);

/// [document], an encoded server, with its XRay proxies in the form the
/// original's core reads.
Map<String, Object?> withLegacyXray(Map<String, Object?> document) =>
    _withXrayClients(document, legacyXrayClient);

/// Whether a stored server still keeps an XRay proxy in the older form, which
/// the decoder rewrites.
bool holdsLegacyXray(Map<String, Object?> json) =>
    !identical(_withXrayClients(json, currentXrayClient), json);

/// [json] itself unless [rewrite] changed a client half.
Map<String, Object?> _withXrayClients(
  Map<String, Object?> json,
  Map<String, Object?> Function(Map<String, Object?> client) rewrite,
) {
  final containers = json[ConfigKeys.containers];
  if (containers is! List<Object?>) return json;
  var changed = false;
  final rewritten = <Object?>[];
  for (final container in containers) {
    final next = container is Map<String, Object?>
        ? _withXrayClient(container, rewrite)
        : container;
    changed |= !identical(next, container);
    rewritten.add(next);
  }
  return changed
      ? <String, Object?>{...json, ConfigKeys.containers: rewritten}
      : json;
}

Map<String, Object?> _withXrayClient(
  Map<String, Object?> container,
  Map<String, Object?> Function(Map<String, Object?> client) rewrite,
) {
  for (final protocol in VpnProtocol.values.where((p) => p.runsOnXray)) {
    final config = readObject(container, protocol.wireName);
    final text = readString(config, ConfigKeys.lastConfig);
    final client = text == null ? null : decodeJsonObject(text);
    if (client == null) continue;
    final next = rewrite(client);
    if (identical(next, client)) continue;
    return <String, Object?>{
      ...container,
      protocol.wireName: <String, Object?>{
        ...config,
        ConfigKeys.lastConfig: jsonEncode(next),
      },
    };
  }
  return container;
}

/// A container stored outside a server document, in the same shape.
ContainerConfig decodeContainerConfig(Map<String, Object?> json) =>
    _decodeContainer(json);

Map<String, Object?> encodeContainerConfig(ContainerConfig container) =>
    _encodeContainer(container, includeLocalState: false);

/// A container an older client named is read under its current name.
ContainerConfig _decodeContainer(Map<String, Object?> json) {
  final containerName = DockerContainer.currentWireName(
    readString(json, ConfigKeys.container) ?? '',
  );
  final protocolName =
      DockerContainer.fromWireName(containerName)?.protocol.wireName ??
      _guessProtocolKey(json);

  return ContainerConfig(
    containerName: containerName,
    protocolConfig: decodeProtocolConfig(
      protocolName,
      readObject(json, protocolName),
    ),
    patches: _decodePatches(readObject(json, storedPatchesKey)),
    keyBoundRules: decodeKeyBoundRules(readObject(json, keyBoundRulesKey)),
    keyLimit: decodeAccessLimit(readObject(json, keyLimitKey)),
    issuedRules: decodeKeyBoundRules(readObject(json, storedIssuedRulesKey)),
    cover: decodeTrafficCover(readObject(json, storedTrafficCoverKey)),
    multihopExit: _decodeMultihopExit(readObject(json, storedMultihopExitKey)),
    clientEntry: _decodeClientEntry(readObject(json, storedClientEntryKey)),
    middleHops: [
      for (final hop in readObjectList(json, storedMiddleHopsKey))
        ?_decodeClientEntry(hop),
    ],
    spareEntry: _decodeClientEntry(readObject(json, storedSpareEntryKey)),
    tunnelSubnets: [
      for (final entry in readStringList(json, tunnelSubnetsKey))
        if (normalizeCidr(entry) case final String cidr) cidr,
    ],
    managedRules: decodeManagedRulesSource(readObject(json, managedRulesKey)),
    obfuscationSource: decodeObfuscationSource(
      readObject(json, nextObfuscationKey),
    ),
    secondObfuscation: decodeSecondObfuscation(
      readObject(json, storedSecondObfuscationKey),
    ),
  );
}

/// Both halves are required: falling back on the server's default container
/// would point the chain at whatever it runs today.
MultihopExit? _decodeMultihopExit(Map<String, Object?> json) {
  final serverId = readString(json, storedServerIdKey);
  final container = readString(json, ConfigKeys.container);
  if (serverId == null || container == null) return null;
  return MultihopExit(
    serverId: serverId,
    container: DockerContainer.currentWireName(container),
  );
}

ClientEntry? _decodeClientEntry(Map<String, Object?> json) =>
    switch (_decodeMultihopExit(json)) {
      final MultihopExit pair => ClientEntry(
        serverId: pair.serverId,
        container: pair.container,
        stay: decodeChainStay(json),
      ),
      null => null,
    };

Map<String, Object?> _encodeClientEntry(ClientEntry entry) => {
  storedServerIdKey: entry.serverId,
  ConfigKeys.container: entry.container,
  ...encodeChainStay(entry.stay),
};

Map<String, Object?> _encodeContainer(
  ContainerConfig container, {
  required bool includeLocalState,
}) => {
  ConfigKeys.container: container.containerName,
  container.protocolConfig.protocolName: encodeProtocolConfig(
    container.protocolConfig,
  ),
  if (container.keyBoundRules.isNotEmpty)
    keyBoundRulesKey: encodeKeyBoundRules(container.keyBoundRules),
  if (container.keyLimit case final AccessLimit limit)
    keyLimitKey: encodeAccessLimit(limit),
  if (container.tunnelSubnets.isNotEmpty)
    tunnelSubnetsKey: container.tunnelSubnets,
  if (container.managedRules case final ManagedRulesSource source)
    managedRulesKey: encodeManagedRulesSource(source),
  if (container.obfuscationSource case final ObfuscationSource source)
    nextObfuscationKey: encodeObfuscationSource(source),
  if (container.secondObfuscation case final SecondObfuscation second
      when includeLocalState)
    storedSecondObfuscationKey: encodeSecondObfuscation(second),
  if (includeLocalState && container.patches.isNotEmpty)
    storedPatchesKey: {
      for (final entry in container.patches.entries)
        entry.key.wireName: entry.value,
    },
  if (includeLocalState && container.issuedRules.isNotEmpty)
    storedIssuedRulesKey: encodeKeyBoundRules(container.issuedRules),
  if (includeLocalState && container.cover.isEnabled)
    storedTrafficCoverKey: encodeTrafficCover(container.cover),
  if (container.multihopExit case final MultihopExit exit
      when includeLocalState)
    storedMultihopExitKey: <String, Object?>{
      storedServerIdKey: exit.serverId,
      ConfigKeys.container: exit.container,
    },
  if (container.clientEntry case final ClientEntry entry when includeLocalState)
    storedClientEntryKey: _encodeClientEntry(entry),
  if (includeLocalState && container.middleHops.isNotEmpty)
    storedMiddleHopsKey: container.middleHops.map(_encodeClientEntry).toList(),
  if (container.spareEntry case final ClientEntry entry when includeLocalState)
    storedSpareEntryKey: _encodeClientEntry(entry),
};

/// An unknown patch is dropped: without an implementation to probe and remove
/// it, the flag would draw a row nothing answers for.
Map<ServerPatchId, Map<String, Object?>> _decodePatches(
  Map<String, Object?> json,
) => {
  for (final entry in json.entries)
    if (ServerPatchId.fromWireName(entry.key) case final ServerPatchId id)
      id: readObject(json, entry.key),
};

/// An unknown container's protocol object is its one sibling object.
String _guessProtocolKey(Map<String, Object?> json) {
  for (final entry in json.entries) {
    if (entry.key == ConfigKeys.container) continue;
    if (entry.value is Map<String, Object?>) return entry.key;
  }
  return '';
}

ServerCredentials? _decodeCredentials(Map<String, Object?> json) {
  final userName = readString(json, ConfigKeys.userName);
  final password = readString(json, ConfigKeys.password);
  if (userName == null || password == null) return null;
  return ServerCredentials(
    userName: userName,
    secretData: password,
    port: readInt(json, ConfigKeys.port) ?? 22,
    jumpHost: _decodeJumpHost(json),
  );
}

/// Null without an address rather than a half-written bastion.
SshJumpHost? _decodeJumpHost(Map<String, Object?> json) {
  final jump = readObject(json, jumpHostKey);
  final hostName = readString(jump, ConfigKeys.hostName);
  final userName = readString(jump, ConfigKeys.userName);
  if (hostName == null || userName == null) return null;
  return SshJumpHost(
    hostName: hostName,
    credentials: ServerCredentials(
      userName: userName,
      secretData: readString(jump, ConfigKeys.password) ?? '',
      port: readInt(jump, ConfigKeys.port) ?? 22,
    ),
  );
}

String? _hostNameOf(List<ContainerConfig> containers) {
  for (final container in containers) {
    final client = switch (container.protocolConfig) {
      AwgProtocolConfig(:final clientConfig) ||
      WireGuardProtocolConfig(:final clientConfig) => clientConfig,
      _ => null,
    };
    if (client != null) return client.hostName;
  }
  return null;
}
