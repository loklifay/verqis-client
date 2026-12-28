import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/parallel.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/server/access_limit.dart';
import '../../domain/icons/chosen_icon.dart';
import '../config/access_limit_codec.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../config/xray_settings.dart';
import '../platform/system_name.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';
import 'legacy_names.dart';
import 'patches/pq_psk_ledger.dart';
import 'server_config_file.dart';
import 'tunnel_ipv6.dart';
import 'wireguard_configurator.dart';
import 'xray_server_apply.dart';

/// [clientId] is what the container keys on, everything else lives only in
/// `clientsTable`.
@immutable
final class ServerClient {
  const ServerClient({
    required this.clientId,
    required this.name,
    this.creationDate,
    this.deviceName,
    this.icon,
    this.expiresAt,
    this.limit,
    this.paused = false,
    this.sweptOff = false,
    this.sharesPresharedKey = false,
    this.handshakeAge,
    this.dataReceived,
    this.dataSent,
    this.allowedIps,
    this.heldAddresses = const [],
    this.raw = const {},
  });

  final String clientId;
  final String name;
  final String? creationDate;

  /// The name inside the tunnel, or null while it derives from [name].
  final String? deviceName;

  final ChosenIcon? icon;

  /// Absolute, since the sweep runs by the server's clock. Null is forever.
  final DateTime? expiresAt;

  /// Only the limit: usage is kept in a separate file, since the original
  /// client writes this table too.
  final AccessLimit? limit;

  /// Held by hand: the peer is out but the row stays. Outranks the deadline
  /// and the limit, so neither lets the access back in.
  final bool paused;

  /// The container no longer lets this access in. Distinct from a passed
  /// deadline: a past deadline with a live peer is the dangerous state.
  final bool sweptOff;

  /// The peer still holds the container's key, which every access issued
  /// before each got its own also holds.
  final bool sharesPresharedKey;

  final Duration? handshakeAge;

  final String? dataReceived;
  final String? dataSent;
  final String? allowedIps;

  /// What the container's config gives the peer, without prefixes. Unlike
  /// [addresses], known of a paused or swept off access too.
  final List<String> heldAddresses;

  /// The `userData` keys the original client keeps, preserved on rewrite.
  final Map<String, Object?> raw;

  /// Without the prefix.
  List<String> get addresses => [
    for (final entry in (allowedIps ?? '').split(','))
      if (InternetAddress.tryParse(entry.trim().split('/').first)
          case final InternetAddress address)
        address.address,
  ];

  bool hasExpired(DateTime now) => switch (expiresAt) {
    final DateTime deadline => !deadline.isAfter(now),
    null => false,
  };

  ServerClient copyWith({
    String? name,
    String? deviceName,
    bool clearDeviceName = false,
    ChosenIcon? icon,
    DateTime? expiresAt,
    bool clearExpiry = false,
    AccessLimit? limit,
    bool clearLimit = false,
    bool? paused,
    bool? sweptOff,
    bool? sharesPresharedKey,
    Duration? handshakeAge,
    String? dataReceived,
    String? dataSent,
    String? allowedIps,
    List<String>? heldAddresses,
  }) => ServerClient(
    clientId: clientId,
    name: name ?? this.name,
    creationDate: creationDate,
    deviceName: clearDeviceName ? null : deviceName ?? this.deviceName,
    icon: icon ?? this.icon,
    expiresAt: clearExpiry ? null : expiresAt ?? this.expiresAt,
    limit: clearLimit ? null : limit ?? this.limit,
    paused: paused ?? this.paused,
    sweptOff: sweptOff ?? this.sweptOff,
    sharesPresharedKey: sharesPresharedKey ?? this.sharesPresharedKey,
    handshakeAge: handshakeAge ?? this.handshakeAge,
    dataReceived: dataReceived ?? this.dataReceived,
    dataSent: dataSent ?? this.dataSent,
    allowedIps: allowedIps ?? this.allowedIps,
    heldAddresses: heldAddresses ?? this.heldAddresses,
    raw: raw,
  );
}

String? clientIdOf(ProtocolConfig config) => switch (config) {
  XrayProtocolConfig(:final clientConfig) => clientConfig?.clientId,
  AwgProtocolConfig() ||
  WireGuardProtocolConfig() ||
  Ikev2ProtocolConfig() ||
  OpaqueProtocolConfig() =>
    readString(config.client, ConfigKeys.clientId) ??
        readString(config.client, ConfigKeys.clientPubKey),
  LocalProtocolConfig() => null,
};

/// Guards ids from the table before they reach a shell: the original client
/// writes the table too.
bool isClientId(String value) => _clientId.hasMatch(value);

final RegExp _clientId = RegExp(r'^[A-Za-z0-9+/=_-]{8,128}$');

String clientsTablePath(DockerContainer container) =>
    '${containerDirectoryOf(container)}/clientsTable';

/// The container is the source of truth: unknown peers are adopted into the
/// table, and rows without a peer are dropped unless expired or paused. When
/// the container does not answer, the table stands as it is.
Future<List<ServerClient>> readClients({
  required SshSession session,
  required DockerContainer container,
  required DateTime now,
}) async {
  final (files, runtime) = await bothOf(
    session.readTextsFromContainer(
      container.wireName,
      _accessFilesOf(container),
    ),
    _wgShow(session, container),
  );
  final stored = await _tableOf(session, container, files.first);
  final found = _accessesIn(container, files.skip(1).toList());
  if (found == null) return _withTransfer(stored, runtime);

  final live = {for (final client in found.live) client.clientId};
  final sharing = {
    for (final client in found.live)
      if (client.sharesPresharedKey) client.clientId,
    ...found.dormantSharing,
  };
  final kept = [
    for (final client in stored)
      if (live.contains(client.clientId) ||
          found.dormant.contains(client.clientId) ||
          client.hasExpired(now) ||
          client.paused)
        client,
  ];
  final known = {for (final client in kept) client.clientId};
  final adopted = [
    for (final client in found.live)
      if (!known.contains(client.clientId)) client,
  ];

  final clients = <ServerClient>[
    ...kept,
    for (final (index, client) in adopted.indexed)
      client.copyWith(name: _defaultClientName(kept.length + index)),
  ];
  if (adopted.isNotEmpty || kept.length != stored.length) {
    await _writeTable(session, container, clients);
  }
  return _withTransfer([
    for (final client in clients)
      client.copyWith(
        sweptOff: !live.contains(client.clientId),
        sharesPresharedKey: sharing.contains(client.clientId),
        heldAddresses: found.addresses[client.clientId],
      ),
  ], runtime);
}

/// The shape the original writes.
String _defaultClientName(int index) => 'Client ${index + 1}';

/// The shape the original writes.
String adminClientName() => 'Admin [${systemName()}]';

/// An id already in the table is overwritten rather than added twice.
Future<List<ServerClient>> appendClient({
  required SshSession session,
  required DockerContainer container,
  required String clientId,
  required String name,
  required DateTime now,
  String? deviceName,
  DateTime? expiresAt,
  Map<String, Object?> userData = const {},
}) async {
  final clients = await _readTable(session, container);
  final index = clients.indexWhere((client) => client.clientId == clientId);
  final entry = ServerClient(
    clientId: clientId,
    name: name.isEmpty ? _defaultClientName(clients.length) : name,
    creationDate: now.toIso8601String(),
    deviceName: deviceName,
    expiresAt: expiresAt?.toUtc(),
    raw: userData,
  );
  final updated = <ServerClient>[...clients];
  if (index < 0) {
    updated.add(entry);
  } else {
    updated[index] = entry;
  }
  await _writeTable(session, container, updated);
  return updated;
}

/// A null [deviceName] clears it.
Future<List<ServerClient>> renameClient({
  required SshSession session,
  required DockerContainer container,
  required String clientId,
  required String name,
  String? deviceName,
}) async {
  final clients = await _readTable(session, container);
  final updated = [
    for (final client in clients)
      if (client.clientId == clientId)
        client.copyWith(
          name: name,
          deviceName: deviceName,
          clearDeviceName: deviceName == null,
        )
      else
        client,
  ];
  await _writeTable(session, container, updated);
  return updated;
}

Future<List<ServerClient>> setClientIcon({
  required SshSession session,
  required DockerContainer container,
  required String clientId,
  required ChosenIcon icon,
}) async {
  final clients = await _readTable(session, container);
  final updated = [
    for (final client in clients)
      if (client.clientId == clientId) client.copyWith(icon: icon) else client,
  ];
  await _writeTable(session, container, updated);
  return updated;
}

/// A null [expiresAt] means forever.
Future<List<ServerClient>> setClientExpiry({
  required SshSession session,
  required DockerContainer container,
  required String clientId,
  required DateTime? expiresAt,
}) async {
  final clients = await _readTable(session, container);
  final updated = [
    for (final client in clients)
      if (client.clientId == clientId)
        client.copyWith(
          expiresAt: expiresAt?.toUtc(),
          clearExpiry: expiresAt == null,
        )
      else
        client,
  ];
  await _writeTable(session, container, updated);
  return updated;
}

/// [change] starts from the limit in the table, an empty one when there is
/// none. An empty result clears it.
Future<List<ServerClient>> changeClientLimit({
  required SshSession session,
  required DockerContainer container,
  required String clientId,
  required AccessLimit Function(AccessLimit held) change,
}) async {
  ServerClient changed(ServerClient client) {
    final limit = change(client.limit ?? const AccessLimit());
    return client.copyWith(limit: limit, clearLimit: limit.isEmpty);
  }

  final clients = await _readTable(session, container);
  final updated = [
    for (final client in clients)
      if (client.clientId == clientId) changed(client) else client,
  ];
  await _writeTable(session, container, updated);
  return updated;
}

/// Read from the config: the interface forgets a peer that is paused or swept
/// off, and its address is still taken. Empty for a protocol without any.
Future<Set<String>> addressesOfAccesses({
  required SshSession session,
  required DockerContainer container,
  required Set<String> clientIds,
}) async {
  if (!DockerContainer.wireGuardFamily.contains(container)) return const {};
  return peerAddressesIn(
    await session.readTextFromContainer(
      container.wireName,
      containerPathsOf(container).config,
    ),
    clientIds,
  );
}

Future<List<ServerClient>> revokeClient({
  required SshSession session,
  required DockerContainer container,
  required String clientId,
}) => revokeClients(
  session: session,
  container: container,
  clientIds: {clientId},
);

/// The container first, so a failure never leaves a working peer unlisted.
/// Every access goes in one write of each file: a write per access would
/// restart XRay once for each.
Future<List<ServerClient>> revokeClients({
  required SshSession session,
  required DockerContainer container,
  required Set<String> clientIds,
}) async {
  switch (container.protocol) {
    case VpnProtocol.awg:
    case VpnProtocol.wireGuard:
      await _revokeWireGuard(session, container, clientIds);
    case VpnProtocol.xray:
    case VpnProtocol.ssXray:
      await _dropXrayClients(session, container, clientIds);
    case VpnProtocol.ikev2:
    case VpnProtocol.openVpn:
    case VpnProtocol.local:
      throw ArgumentError.value(
        container.wireName,
        'container',
        'cannot be revoked by this build',
      );
  }

  final clients = await _readTable(session, container);
  final updated = [
    for (final client in clients)
      if (!clientIds.contains(client.clientId)) client,
  ];
  await _writeTable(session, container, updated);
  return updated;
}

/// Not where the table itself admits: there is no row left to hold a pause.
bool canPauseAccess(DockerContainer container) => switch (container.protocol) {
  VpnProtocol.awg ||
  VpnProtocol.wireGuard ||
  VpnProtocol.xray ||
  VpnProtocol.ssXray => true,
  VpnProtocol.ikev2 || VpnProtocol.openVpn || VpnProtocol.local => false,
};

/// Ordered so a half-done write leaves a working access not marked paused,
/// never a paused-looking one that still works.
Future<List<ServerClient>> setClientPaused({
  required SshSession session,
  required DockerContainer container,
  required String clientId,
  required bool paused,
  Map<String, Object?> serverSettings = const {},
}) async {
  if (paused) await _suspendAccess(session, container, clientId);

  final clients = await _readTable(session, container);
  final updated = [
    for (final client in clients)
      if (client.clientId == clientId)
        client.copyWith(paused: paused)
      else
        client,
  ];
  await _writeTable(session, container, updated);

  if (!paused) {
    await restoreClient(
      session: session,
      container: container,
      clientId: clientId,
      serverSettings: serverSettings,
    );
  }
  return updated;
}

Future<void> _suspendAccess(
  SshSession session,
  DockerContainer container,
  String clientId,
) async {
  switch (container.protocol) {
    case VpnProtocol.awg:
    case VpnProtocol.wireGuard:
      await _rewritePeers(
        session,
        container,
        (config) => commentPeerSection(config, clientId),
      );
    case VpnProtocol.xray:
    case VpnProtocol.ssXray:
      await _dropXrayClients(session, container, {clientId});
    case VpnProtocol.ikev2:
    case VpnProtocol.openVpn:
    case VpnProtocol.local:
      throw ArgumentError.value(
        container.wireName,
        'container',
        'cannot be paused by this build',
      );
  }
}

/// Neither writes nor reloads a config [rewrite] leaves as it is.
Future<void> _rewritePeers(
  SshSession session,
  DockerContainer container,
  String Function(String config) rewrite,
) async {
  var changes = false;
  await rewriteServerConfig(session, container, (config) {
    final rewritten = rewrite(config);
    changes = rewritten != config;
    return changes ? rewritten : null;
  });
  if (changes) await syncPeers(session, container);
}

/// Brings back the same peer, since the issued config names its address and
/// key: WireGuard uncomments the block, XRay rewrites the client and restarts.
Future<void> restoreClient({
  required SshSession session,
  required DockerContainer container,
  required String clientId,
  Map<String, Object?> serverSettings = const {},
}) async {
  switch (container.protocol) {
    case VpnProtocol.awg:
    case VpnProtocol.wireGuard:
      await _rewritePeers(
        session,
        container,
        (config) => restorePeerSection(config, clientId),
      );
    case VpnProtocol.xray:
    case VpnProtocol.ssXray:
      await _restoreXray(session, container, clientId, serverSettings);
    case VpnProtocol.local:
    case VpnProtocol.ikev2:
    case VpnProtocol.openVpn:
      throw ArgumentError.value(
        container.wireName,
        'container',
        'cannot be restored by this build',
      );
  }
}

Future<void> _restoreXray(
  SshSession session,
  DockerContainer container,
  String clientId,
  Map<String, Object?> serverSettings,
) async {
  final text = await session.readTextFromContainer(
    container.wireName,
    xrayContainerPaths.config,
  );
  final updated = restoreXrayClient(
    text,
    clientId,
    flow: xrayServerFlow(xrayFlowOf(serverSettings)),
  );
  if (updated == null) return;
  await applyXrayServerConfig(session, container, updated);
}

/// Null when it is not a server config, so nothing overwrites a file it did not
/// understand.
({
  Map<String, Object?> document,
  Map<String, Object?> settings,
  List<Object?> clients,
})?
_xrayInboundClients(String serverConfig) {
  final decoded = decodeJsonObject(serverConfig);
  if (decoded == null) return null;

  final inbounds = decoded[XrayKeys.inbounds];
  if (inbounds is! List || inbounds.isEmpty) return null;
  final inbound = inbounds.first;
  if (inbound is! Map<String, Object?>) return null;
  final settings = inbound[XrayKeys.settings];
  if (settings is! Map<String, Object?>) return null;
  final clients = settings['clients'];
  if (clients is! List) return null;

  return (document: decoded, settings: settings, clients: clients);
}

/// Null when not a server config or when the client is already there.
String? restoreXrayClient(
  String serverConfig,
  String clientId, {
  required String flow,
}) {
  final inbound = _xrayInboundClients(serverConfig);
  if (inbound == null) return null;

  for (final client in inbound.clients) {
    if (client is Map<String, Object?> &&
        readString(client, 'id') == clientId) {
      return null;
    }
  }

  final clients = <Object?>[
    ...inbound.clients,
    <String, Object?>{'id': clientId, if (flow.isNotEmpty) 'flow': flow},
  ];
  inbound.settings['clients'] = clients;
  return jsonEncode(inbound.document);
}

const AppLogger _logger = AppLogger('clients');

/// Every write of the table starts here, so an unreadable one is set aside
/// before anything replaces it and the names in it survive.
Future<List<ServerClient>> _readTable(
  SshSession session,
  DockerContainer container,
) async {
  final text = await session.readTextFromContainer(
    container.wireName,
    clientsTablePath(container),
  );
  return _tableOf(session, container, text);
}

Future<List<ServerClient>> _tableOf(
  SshSession session,
  DockerContainer container,
  String text,
) async {
  if (_parseClientsTable(text) case final List<ServerClient> clients) {
    return clients;
  }
  _logger.warning('The clients table is unreadable, keeping it aside');
  final runtime = await session.runtime();
  await session.run(
    '${runtime.exec(container.wireName)} '
    'cp -n ${clientsTablePath(container)} '
    '${unreadableClientsTablePath(container)}',
  );
  return const [];
}

String unreadableClientsTablePath(DockerContainer container) =>
    '${clientsTablePath(container)}.unreadable';

/// Also reads the object keyed by client id that older builds wrote.
List<ServerClient> parseClientsTable(String text) =>
    _parseClientsTable(text) ?? const [];

/// Null for text that is there but is no table.
List<ServerClient>? _parseClientsTable(String text) {
  if (text.trim().isEmpty) return const [];
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return null;
  }

  if (decoded is List) {
    return [
      for (final entry in decoded)
        if (entry is Map<String, Object?>)
          if (_clientOf(entry) case final ServerClient client) client,
    ];
  }
  if (decoded is Map<String, Object?>) {
    return [
      for (final entry in decoded.entries)
        if (entry.value is Map<String, Object?>)
          ServerClient(
            clientId: entry.key,
            name:
                readString(entry.value! as Map<String, Object?>, _clientName) ??
                entry.key,
          ),
    ];
  }
  return null;
}

String encodeClientsTable(List<ServerClient> clients) => jsonEncode([
  for (final client in clients)
    <String, Object?>{
      ConfigKeys.clientId: client.clientId,
      _userData: <String, Object?>{
        ...client.raw,
        _clientName: client.name,
        if (client.creationDate != null) _creationDate: client.creationDate,
        if (client.deviceName != null) _deviceName: client.deviceName,
        if (client.icon case final ChosenIcon icon) _icon: icon.storedValue,
        if (client.expiresAt case final DateTime deadline)
          _expiresAt: deadline.toUtc().toIso8601String(),
        if (client.limit case final AccessLimit limit)
          ...encodeAccessLimit(limit),
        if (client.paused) _paused: true,
      },
    },
]);

const String _userData = 'userData';
const String _clientName = 'clientName';
const String _creationDate = 'creationDate';
const String _deviceName = 'deviceName';
const String _icon = 'icon';
const String _expiresAt = 'expiresAt';
const String _paused = 'paused';
const Set<String> _ownKeys = {
  _clientName,
  _creationDate,
  _deviceName,
  _icon,
  _expiresAt,
  _paused,
  AccessLimitKeys.quota,
  AccessLimitKeys.period,
  AccessLimitKeys.rate,
};

ServerClient? _clientOf(Map<String, Object?> entry) {
  final clientId = readString(entry, ConfigKeys.clientId);
  if (clientId == null) return null;
  final userData = readObject(entry, _userData);
  return ServerClient(
    clientId: clientId,
    name: readString(userData, _clientName) ?? clientId,
    creationDate: readString(userData, _creationDate),
    deviceName: readString(userData, _deviceName),
    icon: ChosenIcon.parse(readString(userData, _icon)),
    expiresAt: DateTime.tryParse(readString(userData, _expiresAt) ?? '')
        ?.toUtc(),
    limit: decodeAccessLimit(userData),
    paused: userData[_paused] == true,
    raw: {
      for (final field in userData.entries)
        if (!_ownKeys.contains(field.key)) field.key: field.value,
    },
  );
}

Future<void> _writeTable(
  SshSession session,
  DockerContainer container,
  List<ServerClient> clients,
) => session.uploadTextToContainer(
  container.wireName,
  encodeClientsTable(clients),
  clientsTablePath(container),
);

/// [dormant] peers are commented out of the config but keep their address.
typedef ContainerAccesses = ({
  List<ServerClient> live,
  Set<String> dormant,

  /// The dormant peers on the container's shared key. [live] says it per peer.
  Set<String> dormantSharing,

  /// Of every peer, dormant ones included. Empty for a protocol without any.
  Map<String, List<String>> addresses,
});

/// The table first, then what [_accessesIn] reads the peers from.
List<String> _accessFilesOf(DockerContainer container) => [
  clientsTablePath(container),
  ...switch (container.protocol) {
    VpnProtocol.awg || VpnProtocol.wireGuard => [
      containerPathsOf(container).config,
      containerPathsOf(container).sharedPresharedKey,
    ],
    VpnProtocol.xray || VpnProtocol.ssXray => [xrayContainerPaths.config],
    VpnProtocol.ikev2 || VpnProtocol.openVpn || VpnProtocol.local => const [],
  },
];

/// Null when the read failed, which must not empty the table.
ContainerAccesses? _accessesIn(DockerContainer container, List<String> files) {
  switch (container.protocol) {
    case VpnProtocol.awg:
    case VpnProtocol.wireGuard:
      final [config, shared] = files;
      if (config.trim().isEmpty) return null;
      return wireGuardPeersIn(config, sharedKey: shared.trim());
    case VpnProtocol.xray:
    case VpnProtocol.ssXray:
      final clients = _xrayClients(files.first);
      return clients == null
          ? null
          : (
              live: clients,
              dormant: const <String>{},
              dormantSharing: const <String>{},
              addresses: const <String, List<String>>{},
            );
    case VpnProtocol.ikev2:
    case VpnProtocol.openVpn:
    case VpnProtocol.local:
      return null;
  }
}

final RegExp _publicKeyLine = RegExp(
  r'^[ \t]*#*[ \t]*PublicKey[ \t]*=[ \t]*(\S+)',
  multiLine: true,
);

/// The names are placeholders, [readClients] numbers adopted rows.
/// An empty [sharedKey] marks no peer.
ContainerAccesses wireGuardPeersIn(String config, {String sharedKey = ''}) {
  final live = <ServerClient>[];
  final dormant = <String>{};
  final dormantSharing = <String>{};
  final addresses = <String, List<String>>{};

  for (final section in _splitConfigSections(config)) {
    if (!_isPeerSection(section)) continue;
    if (_publicKeyLine.firstMatch(section)?.group(1) case final String key) {
      final shares =
          sharedKey.isNotEmpty &&
          _presharedKeyLine.firstMatch(section)?.group(2) == sharedKey;
      addresses[key] = _addressesIn(section);
      if (_isCommentedSection(section)) {
        dormant.add(key);
        if (shares) dormantSharing.add(key);
      } else {
        live.add(
          ServerClient(clientId: key, name: key, sharesPresharedKey: shares),
        );
      }
    }
  }
  return (
    live: live,
    dormant: dormant,
    dormantSharing: dormantSharing,
    addresses: addresses,
  );
}

final RegExp _presharedKeyLine = RegExp(
  r'^([ \t]*#*[ \t]*Pre[Ss]haredKey[ \t]*=[ \t]*)(\S+)',
  multiLine: true,
);

/// Gives the peer of [clientId] [presharedKey], paused or not, and answers the
/// key it held, so a caller whose own half fails to follow can put it back.
Future<String> setClientPresharedKey({
  required SshSession session,
  required DockerContainer container,
  required String clientId,
  required String presharedKey,
}) => _changePeerLine(
  session,
  container,
  clientId,
  _presharedKeyLine,
  (_) => presharedKey,
);

/// Rewrites the value of [line], its second group, in the peer of [clientId]
/// and answers the one it held.
Future<String> _changePeerLine(
  SshSession session,
  DockerContainer container,
  String clientId,
  RegExp line,
  String Function(String held) change,
) async {
  String? previous;
  await rewriteServerConfig(session, container, (config) {
    previous = null;
    final rewritten = [
      for (final section in _splitConfigSections(config))
        if (_isPeerOf(section, clientId))
          section.replaceFirstMapped(line, (match) {
            final held = match[2] ?? '';
            previous = held;
            return '${match[1]}${change(held)}';
          })
        else
          section,
    ].join();
    return previous == null ? null : rewritten;
  });
  final held = previous;
  if (held == null) throw const ConfigFailure(ConfigFailureReason.malformed);
  await syncPeers(session, container);
  return held;
}

/// Gives the peer of [clientId], paused or not, the IPv6 address its IPv4 one
/// makes on the tunnel network of [serverAddress]. A peer that has one keeps
/// it, and [previous] is then null: there is nothing to put back.
Future<({String address, String? previous})> addClientIpv6({
  required SshSession session,
  required DockerContainer container,
  required String clientId,
  required String serverAddress,
}) async {
  final paths = containerPathsOf(container);
  final config = await session.readTextFromContainer(
    container.wireName,
    paths.config,
  );
  final held = peerAddressesIn(config, {clientId});
  if (held.where(_isIpv6).firstOrNull case final String address) {
    return (address: address, previous: null);
  }
  final clientIpv4 = held.firstOrNull;
  final address = clientIpv4 == null
      ? null
      : clientIpv6For(serverAddress: serverAddress, clientIpv4: clientIpv4);
  if (address == null) {
    throw const ConfigFailure(ConfigFailureReason.malformed);
  }
  final others = _splitConfigSections(config)
      .where((section) => !_isPeerOf(section, clientId))
      .expand(_addressesIn);
  if (others.contains(address)) {
    throw const ServerFailure(ServerFailureReason.subnetExhausted);
  }
  final previous = await _changeAllowedIps(
    session,
    container,
    clientId,
    (allowedIps) => '$allowedIps, $address/128',
  );
  return (address: address, previous: previous);
}

Future<void> restoreClientAllowedIps({
  required SshSession session,
  required DockerContainer container,
  required String clientId,
  required String allowedIps,
}) => _changeAllowedIps(session, container, clientId, (_) => allowedIps);

Future<String> _changeAllowedIps(
  SshSession session,
  DockerContainer container,
  String clientId,
  String Function(String held) change,
) => _changePeerLine(session, container, clientId, _allowedIpsValue, change);

/// Includes the script-made uuid, which the original omits although the first
/// access is issued with it.
List<ServerClient>? _xrayClients(String serverConfig) {
  final decoded = decodeJsonObject(serverConfig);
  if (decoded == null) return null;

  final inbounds = readObjectList(decoded, XrayKeys.inbounds);
  if (inbounds.isEmpty) return null;
  final clients = readObjectList(
    readObject(inbounds.first, XrayKeys.settings),
    'clients',
  );

  return [
    for (final client in clients)
      if (readString(client, 'id') case final String id)
        ServerClient(clientId: id, name: id),
  ];
}

Future<Map<String, ServerClient>> _wgShow(
  SshSession session,
  DockerContainer container,
) async {
  if (container.protocol != VpnProtocol.awg &&
      container.protocol != VpnProtocol.wireGuard) {
    return const {};
  }
  final binary = containerPathsOf(container).binary;
  final runtime = await session.runtime();
  final result = await session.run(
    '${runtime.exec(container.wireName)} bash -c '
    "'$binary show all; ${pickEitherPath('ledger', pqPskLedgerPath)}; "
    'if [ -s "\$ledger" ]; then '
    'echo $_ledgerMarker; cat "\$ledger"; '
    "echo $_transferMarker; $binary show all transfer; fi'",
  );
  return parseRuntime(result.stdout);
}

const String _ledgerMarker = '@@pqpsk-ledger';
const String _transferMarker = '@@pqpsk-transfer';

/// Folds every ephemeral post-quantum peer into the access it stands in for.
Map<String, ServerClient> parseRuntime(String output) {
  final ledgerAt = output.indexOf(_ledgerMarker);
  if (ledgerAt < 0) return parseWgShow(output);
  final transferAt = output.indexOf(_transferMarker, ledgerAt);
  if (transferAt < 0) return parseWgShow(output.substring(0, ledgerAt));

  final runtime = parseWgShow(output.substring(0, ledgerAt));
  final ledger = PqPskLedger.parse(
    output.substring(ledgerAt + _ledgerMarker.length, transferAt),
  );
  final volumes = ledger.fold(
    parseTransfer(output.substring(transferAt + _transferMarker.length)),
  );
  final folded = <String, ServerClient>{};
  for (final MapEntry(:key, :value) in runtime.entries) {
    if (ledger.owners.containsKey(key)) continue;
    final standIns = [
      for (final MapEntry(key: ephemeral, value: owner)
          in ledger.owners.entries)
        if (owner == key)
          if (runtime[ephemeral] case final ServerClient standIn) standIn,
    ];
    folded[key] = _foldedClient(
      value,
      standIns,
      ledger.folded.contains(key) ? volumes[key] : null,
    );
  }
  return folded;
}

ServerClient _foldedClient(
  ServerClient owner,
  List<ServerClient> standIns,
  PeerVolume? volume,
) {
  var client = owner;
  for (final standIn in standIns) {
    if (standIn.handshakeAge case final Duration age
        when client.handshakeAge == null ||
            age < (client.handshakeAge ?? age)) {
      client = client.copyWith(handshakeAge: age);
    }
    if (client.allowedIps case null || '' || '(none)') {
      client = client.copyWith(allowedIps: standIn.allowedIps);
    }
  }
  if (volume != null) {
    client = client.copyWith(
      dataReceived: formatWireGuardBytes(volume.sent),
      dataSent: formatWireGuardBytes(volume.received),
    );
  }
  return client;
}

String formatWireGuardBytes(int bytes) {
  const units = ['KiB', 'MiB', 'GiB', 'TiB'];
  if (bytes < 1024) return '$bytes B';
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(2)} ${units[unit]}';
}

final RegExp _handshakeUnits = RegExp(
  r'(\d+)\s+(year|day|hour|minute|second)s?',
);

Duration parseHandshakeAge(String value) {
  var age = Duration.zero;
  for (final match in _handshakeUnits.allMatches(value)) {
    final count = int.parse(match.group(1)!);
    age += switch (match.group(2)!) {
      'year' => Duration(days: 365 * count),
      'day' => Duration(days: count),
      'hour' => Duration(hours: count),
      'minute' => Duration(minutes: count),
      _ => Duration(seconds: count),
    };
  }
  return age;
}

/// Keyed by peer rather than by line order. `transfer:` is swapped: what the
/// server sent is what the client received.
Map<String, ServerClient> parseWgShow(String output) {
  final clients = <String, ServerClient>{};
  String? peer;

  for (final line in output.split('\n')) {
    final trimmed = line.trim();
    final separator = trimmed.indexOf(':');
    if (separator < 0) continue;
    final key = trimmed.substring(0, separator).trim();
    final value = trimmed.substring(separator + 1).trim();

    if (key == 'peer') {
      peer = value;
      clients[value] = ServerClient(clientId: value, name: value);
      continue;
    }
    final current = peer == null ? null : clients[peer];
    if (current == null) continue;

    switch (key) {
      case 'latest handshake':
        if (value.isEmpty) continue;
        clients[peer!] = current.copyWith(
          handshakeAge: parseHandshakeAge(value),
        );
      case 'transfer':
        final parts = value.split(',');
        if (parts.length != 2) continue;
        clients[peer!] = current.copyWith(
          dataReceived: _withoutSuffix(parts.last.trim(), ' sent'),
          dataSent: _withoutSuffix(parts.first.trim(), ' received'),
        );
      case 'allowed ips':
        clients[peer!] = current.copyWith(allowedIps: value);
    }
  }
  return clients;
}

String _withoutSuffix(String value, String suffix) => value.endsWith(suffix)
    ? value.substring(0, value.length - suffix.length)
    : value;

List<ServerClient> _withTransfer(
  List<ServerClient> clients,
  Map<String, ServerClient> runtime,
) => [
  for (final client in clients)
    if (runtime[client.clientId] case final ServerClient live)
      client.copyWith(
        handshakeAge: live.handshakeAge,
        dataReceived: live.dataReceived,
        dataSent: live.dataSent,
        allowedIps: live.allowedIps,
        heldAddresses: client.heldAddresses.isEmpty ? live.addresses : null,
      )
    else
      client,
];

Future<void> _revokeWireGuard(
  SshSession session,
  DockerContainer container,
  Set<String> clientIds,
) async {
  await rewriteServerConfig(
    session,
    container,
    (config) => removePeerSections(config, clientIds),
  );
  await syncPeers(session, container);
}

/// Cuts at every section header, commented ones included. The sections join
/// back byte for byte.
List<String> _splitConfigSections(String config) {
  final starts = [
    for (final match in _sectionStart.allMatches(config)) match.start,
  ];
  if (starts.isEmpty) return [config];

  return [
    if (starts.first > 0) config.substring(0, starts.first),
    for (final (index, start) in starts.indexed)
      config.substring(
        start,
        index + 1 < starts.length ? starts[index + 1] : config.length,
      ),
  ];
}

bool _isPeerSection(String section) => _peerHeader.hasMatch(_headerOf(section));

/// Only the header counts: a live block may hold comments of its own.
bool _isCommentedSection(String section) =>
    _commentedHeader.hasMatch(_headerOf(section));

String _headerOf(String section) => section.split('\n').first;

final RegExp _sectionStart = RegExp(r'^[ \t]*#*[ \t]*\[', multiLine: true);
final RegExp _peerHeader = RegExp(r'^[ \t]*#*[ \t]*\[Peer\]');
final RegExp _allowedIpsLine = RegExp(
  r'^[ \t#]*AllowedIPs[ \t]*=(.*)$',
  multiLine: true,
);
final RegExp _allowedIpsValue = RegExp(
  r'^([ \t#]*AllowedIPs[ \t]*=[ \t]*)([^\r\n]*?)(?=[ \t]*$)',
  multiLine: true,
);
final RegExp _commentedHeader = RegExp(r'^[ \t]*#');

/// Drops the `[Peer]` blocks of [clientIds], commented or not.
String removePeerSections(String config, Set<String> clientIds) => [
  for (final section in _splitConfigSections(config))
    if (!clientIds.any((clientId) => _isPeerOf(section, clientId))) section,
].join();

/// Without the prefix, of commented blocks too.
Set<String> peerAddressesIn(String config, Set<String> clientIds) => {
  for (final section in _splitConfigSections(config))
    if (clientIds.any((clientId) => _isPeerOf(section, clientId)))
      ..._addressesIn(section),
};

/// What the peers of [config] holding any of [addresses] have of IPv6,
/// commented peers included. A range wider than one address keeps its prefix.
Set<String> ipv6BesideIn(String config, Iterable<String> addresses) => {
  for (final section in _splitConfigSections(config))
    if (_isPeerSection(section) &&
        _addressesIn(section).any(addresses.contains))
      for (final line in _allowedIpsLine.allMatches(section))
        for (final entry in (line.group(1) ?? '').split(','))
          if (_ipv6RangeOf(entry.trim()) case final String range) range,
};

String? _ipv6RangeOf(String entry) {
  final parts = entry.split('/');
  final address = InternetAddress.tryParse(parts.first);
  if (address == null || address.type != InternetAddressType.IPv6) return null;
  final prefix = parts.length == 2 ? int.tryParse(parts[1]) : 128;
  return prefix == null || prefix == 128
      ? address.address
      : '${address.address}/$prefix';
}

List<String> _addressesIn(String section) => [
  for (final line in _allowedIpsLine.allMatches(section))
    for (final entry in (line.group(1) ?? '').split(','))
      if (InternetAddress.tryParse(entry.trim().split('/').first)
          case final InternetAddress address)
        address.address,
];

bool _isIpv6(String address) => address.contains(':');

/// Comments out rather than deletes: `awg-quick` skips the block, but it keeps
/// the address taken and the same peer can come back.
String commentPeerSection(String config, String clientId) => [
  for (final section in _splitConfigSections(config))
    if (_isPeerOf(section, clientId) && !_isCommentedSection(section))
      _commentLines(section)
    else
      section,
].join();

String restorePeerSection(String config, String clientId) => [
  for (final section in _splitConfigSections(config))
    if (_isPeerOf(section, clientId) && _isCommentedSection(section))
      _uncommentLines(section)
    else
      section,
].join();

bool _isPeerOf(String section, String clientId) =>
    _isPeerSection(section) && section.contains(clientId);

/// Marks already commented lines too, so uncommenting is exactly reversible.
String _commentLines(String section) => section
    .split('\n')
    .map((line) => line.trim().isEmpty ? line : '#$line')
    .join('\n');

String _uncommentLines(String section) => section
    .split('\n')
    .map((line) => line.startsWith('#') ? line.substring(1) : line)
    .join('\n');

Future<void> _dropXrayClients(
  SshSession session,
  DockerContainer container,
  Set<String> clientIds,
) async {
  final text = await session.readTextFromContainer(
    container.wireName,
    xrayContainerPaths.config,
  );
  final updated = removeXrayClients(text, clientIds);
  if (updated == null) return;
  await applyXrayServerConfig(session, container, updated);
}

/// Null when it is not a server config.
String? removeXrayClients(String serverConfig, Set<String> clientIds) {
  final inbound = _xrayInboundClients(serverConfig);
  if (inbound == null) return null;

  inbound.settings['clients'] = [
    for (final client in inbound.clients)
      if (!(client is Map<String, Object?> &&
          clientIds.contains(readString(client, 'id'))))
        client,
  ];
  return jsonEncode(inbound.document);
}
