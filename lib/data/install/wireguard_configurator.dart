import '../../core/ip/host_literal.dart';
import '../../core/errors.dart';
import '../../core/ip/subnet.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../config/config_keys.dart';
import '../config/ipv6_family.dart';
import '../config/json_read.dart';
import '../config/protocol_codec.dart';
import '../config/wireguard_conf.dart';
import '../ssh/script_registry.dart';
import '../ssh/script_vars.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';
import 'legacy_names.dart';
import 'patch_entrypoint.dart';
import 'patches/access_limits_patch.dart';
import 'server_config_file.dart';
import 'tunnel_ipv6.dart';
import 'tunnel_readiness.dart';
import 'wireguard_keys.dart';

final RegExp _emptyValueLine = RegExp(r'^\s*\S+\s*=\s*$');

/// Issues one client for an installed WireGuard or AmneziaWG container.
Future<ProtocolConfig> issueClientConfig({
  required SshSession session,
  required ScriptRegistry scripts,
  required DockerContainer container,
  required String hostName,
  required ProtocolConfig serverConfig,
  String primaryDns = ProtocolDefaults.primaryDns,
  String secondaryDns = ProtocolDefaults.secondaryDns,
}) async {
  final paths = containerPathsOf(container);
  final template = _dropEmptyValues(
    replaceVars(
      await scripts.forContainer(ContainerScript.clientTemplate, container),
      {
        ...baseVars(hostName: bracketedHost(hostName), container: container),
        ...protocolVars(container, serverConfig),
      },
    ),
  );

  // A relay listens on a port of its own, which holds only at its address.
  final relay = cascadeOf(serverConfig.server);
  final port =
      (relay.host == null || relay.host == hostName ? relay.port : null) ??
      readInt(serverConfig.server, ConfigKeys.port) ??
      int.parse(_defaultPortOf(container));

  final keys = await generateWireGuardKeyPair();
  final clientIp = await _nextClientIp(session, container, paths, serverConfig);
  final clientIpv6 = await _clientIpv6(session, container, clientIp);
  final serverPublicKey = await _readKey(session, container, paths.publicKey);
  final presharedKey = generatePresharedKey();

  await rewriteServerConfig(
    session,
    container,
    (config) =>
        '$config[Peer]\n'
        'PublicKey = ${keys.publicKey}\n'
        'PresharedKey = $presharedKey\n'
        'AllowedIPs = ${_peerAddresses(clientIp, clientIpv6)}\n\n',
  );

  await syncPeers(session, container);
  await ensurePeerApplied(
    session: session,
    container: container,
    publicKey: keys.publicKey,
  );

  final nativeConfig = _withConfIpv6(
    withConfEndpoint(template, hostName, port)
        .replaceAll(r'$WIREGUARD_CLIENT_PRIVATE_KEY', keys.privateKey)
        .replaceAll(r'$WIREGUARD_CLIENT_IP', clientIp)
        .replaceAll(r'$WIREGUARD_SERVER_PUBLIC_KEY', serverPublicKey)
        .replaceAll(r'$WIREGUARD_PSK', presharedKey)
        .replaceAll(r'$PRIMARY_DNS', primaryDns)
        .replaceAll(r'$SECONDARY_DNS', secondaryDns),
    clientIpv6,
  );

  final fields = readConfFields(nativeConfig);
  final client = <String, Object?>{
    ConfigKeys.config: nativeConfig,
    ConfigKeys.hostName: hostName,
    ConfigKeys.port: port,
    ConfigKeys.clientIp: clientIpv6 == null
        ? clientIp
        : '$clientIp, $clientIpv6',
    ConfigKeys.clientPrivKey: keys.privateKey,
    ConfigKeys.clientPubKey: keys.publicKey,
    ConfigKeys.serverPubKey: serverPublicKey,
    ConfigKeys.pskKey: presharedKey,
    ConfigKeys.clientId: keys.publicKey,
    ConfigKeys.allowedIps: const ['0.0.0.0/0', '::/0'],
    ConfigKeys.persistentKeepAlive: isAwg3(serverConfig.server)
        ? ProtocolDefaults.awgPersistentKeepAlive
        : ProtocolDefaults.persistentKeepAlive,
    // No MTU: the issuing platform's value would travel to other devices.
    for (final key in ConfigKeys.awgProtocolKeys)
      if (fields[key] case final String value) key: value,
  };

  return switch (container.protocol) {
    VpnProtocol.awg => AwgProtocolConfig(
      server: serverConfig.server,
      client: client,
      clientConfig: decodeWireGuardClient(client),
    ),
    _ => WireGuardProtocolConfig(
      server: serverConfig.server,
      client: client,
      clientConfig: decodeWireGuardClient(client),
    ),
  };
}

Future<void> syncPeers(SshSession session, DockerContainer container) async {
  final paths = containerPathsOf(container);
  await session.run(
    (await session.runtime()).syncPeersCommand(
      container: container.wireName,
      binary: paths.binary,
      interface: paths.interface,
      config: paths.config,
    ),
  );
}

/// [config] with [presharedKey] in its client half, the native text included.
ProtocolConfig withClientPresharedKey(
  ProtocolConfig config,
  String presharedKey,
) {
  final conf = readString(config.client, ConfigKeys.config);
  return _withClientHalf(config, <String, Object?>{
    ...config.client,
    ConfigKeys.pskKey: presharedKey,
    if (conf != null)
      ConfigKeys.config: withConfPresharedKey(conf, presharedKey),
  });
}

/// [config] with [address] beside its IPv4 one, the native text included. One
/// that carries IPv6 already is returned as it is.
ProtocolConfig withClientIpv6(ProtocolConfig config, String address) {
  final held = readString(config.client, ConfigKeys.clientIp);
  if (carriesIpv6Address(held)) return config;
  final conf = readString(config.client, ConfigKeys.config);
  return _withClientHalf(config, <String, Object?>{
    ...config.client,
    ConfigKeys.clientIp: [?held, address].join(', '),
    if (conf != null) ConfigKeys.config: _withConfIpv6(conf, address),
  });
}

ProtocolConfig _withClientHalf(
  ProtocolConfig config,
  Map<String, Object?> client,
) {
  return switch (config) {
    AwgProtocolConfig(:final server) => AwgProtocolConfig(
      server: server,
      client: client,
      clientConfig: decodeWireGuardClient(client),
    ),
    WireGuardProtocolConfig(:final server) => WireGuardProtocolConfig(
      server: server,
      client: client,
      clientConfig: decodeWireGuardClient(client),
    ),
    _ => throw ArgumentError.value(
      config.runtimeType,
      'config',
      'is not a WireGuard family config',
    ),
  };
}

Future<String?> _clientIpv6(
  SshSession session,
  DockerContainer container,
  String clientIp,
) async {
  final tunnel = await serverTunnelIpv6(session: session, container: container);
  return tunnel == null
      ? null
      : clientIpv6For(serverAddress: tunnel, clientIpv4: clientIp);
}

String _peerAddresses(String clientIp, String? clientIpv6) =>
    clientIpv6 == null ? '$clientIp/32' : '$clientIp/32, $clientIpv6/128';

/// Extends the output rather than the ported template, which stays verbatim.
String _withConfIpv6(String config, String? clientIpv6) => clientIpv6 == null
    ? config
    : config.replaceFirstMapped(
        RegExp(r'^(Address[ \t]*=[^\r\n]*)', multiLine: true),
        (match) => '${match[1]}, $clientIpv6/128',
      );

String _dropEmptyValues(String template) => template
    .split('\n')
    .where((line) => !_emptyValueLine.hasMatch(line))
    .join('\n');

Future<String> _nextClientIp(
  SshSession session,
  DockerContainer container,
  ContainerPaths paths,
  ProtocolConfig serverConfig,
) async {
  final runtime = await session.runtime();
  final peers = await session.run(
    '${runtime.exec(container.wireName)} '
    'sh -c "grep AllowedIPs ${paths.config}"',
  );
  final address = nextClientAddress(
    subnetAddress:
        readString(serverConfig.server, ConfigKeys.subnetAddress) ??
        ProtocolDefaults.subnetAddress,
    subnetCidr:
        readString(serverConfig.server, ConfigKeys.subnetCidr) ??
        ProtocolDefaults.subnetCidr,
    takenAddresses: parseAllowedIps(peers.stdout),
    heldAddresses: await _addressesInPatches(session, container),
  );
  if (address == null) {
    throw const ServerFailure(ServerFailureReason.subnetExhausted);
  }
  return address;
}

final RegExp _address = RegExp(r'\b\d+\.\d+\.\d+\.\d+\b');

/// What the patches on the server still name. A rule left behind by a revoke
/// made elsewhere would apply to whoever got its address.
Future<Set<String>> _addressesInPatches(
  SshSession session,
  DockerContainer container,
) async {
  final runtime = await session.runtime();
  final text = await session.run(
    '${runtime.exec(container.wireName)} sh -c "cat '
    '${PatchEntrypoint.hooks}/*.sh ${legacyPathOf(PatchEntrypoint.hooks)}/*.sh '
    '${AccessLimitsPatch.limitsPath} '
    '${legacyPathOf(AccessLimitsPatch.limitsPath)} 2>/dev/null || true"',
  );
  return {
    for (final match in _address.allMatches(text.stdout)) ?match.group(0),
  };
}

/// Throws on a missing key, otherwise the config could never connect.
Future<String> _readKey(
  SshSession session,
  DockerContainer container,
  String path,
) async {
  final key = await session.readTextFromContainer(container.wireName, path);
  final value = key.replaceAll('\n', '').trim();
  if (value.isEmpty) {
    throw const ServerFailure(ServerFailureReason.containerMissing);
  }
  return value;
}

String _defaultPortOf(DockerContainer container) =>
    container.protocol == VpnProtocol.awg
    ? ProtocolDefaults.awgPort
    : ProtocolDefaults.wireGuardPort;
