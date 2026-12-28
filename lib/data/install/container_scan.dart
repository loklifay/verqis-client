import 'package:meta/meta.dart';

import '../../core/errors.dart';

import '../../domain/protocol/protocol_config.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/service/service_container.dart';

import 'dart:convert';

import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../config/service_settings.dart';
import '../config/wireguard_conf.dart';
import '../config/xray_settings.dart';
import '../ssh/container_runtime.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';
import 'dns_configurator.dart';
import 'patch_host_hooks.dart';

/// A container already running on the server, as `docker ps` reports it.
@immutable
final class InstalledContainer {
  const InstalledContainer({
    required this.container,
    required this.port,
    required this.transportProto,
  });

  final DockerContainer container;
  final String port;
  final String transportProto;
}

@immutable
final class InstalledService {
  const InstalledService({
    required this.service,
    this.port,
    this.hostPorts = const [],
  });

  final ServiceContainer service;
  final String? port;

  /// TProxy publishes two, and [port] is the HTTPS one.
  final List<String> hostPorts;
}

/// Both halves come from one `docker ps`, otherwise the two could disagree.
@immutable
final class ServerScan {
  const ServerScan({
    required this.containers,
    required this.services,
    this.hasAmneziaDns = false,
  });

  static const ServerScan empty = ServerScan(containers: [], services: []);

  final List<InstalledContainer> containers;
  final List<InstalledService> services;

  /// Counts a stopped resolver too, unlike the lists, which hold only running
  /// containers.
  final bool hasAmneziaDns;
}

/// A container that is not up reads as an empty table, which would pass for a
/// server with no accesses at all.
void requireRunning(ServerScan scan, DockerContainer expected) {
  final running = [for (final found in scan.containers) found.container];
  if (running.contains(expected)) return;
  // Not the protocol alone: `verqis-awg-alt` stands beside `amnezia-awg`.
  final successor = switch (expected) {
    DockerContainer.awg => DockerContainer.awg2,
    DockerContainer.awg2 => DockerContainer.awg,
    _ => null,
  };
  throw ServerFailure(
    running.contains(successor)
        ? ServerFailureReason.containerReplaced
        : ServerFailureReason.containerStopped,
  );
}

/// Tab-separated so that an empty port list is not mistaken for a missing
/// column. A container under the name an older client gave it is renamed
/// where it is met, so that everything after addresses it by the current one.
Future<ServerScan> scanServer(SshSession session) async {
  final runtime = await session.runtime();
  final command = switch (runtime) {
    DockerRuntime() =>
      'sudo docker ps -a --format '
          r"'{{.Names}}\t{{.Status}}\t{{.Ports}}'",
    FreeBsdHostRuntime() => freeBsdScanCommand,
  };
  final result = await session.run(command);
  if (runtime is DockerRuntime && _hasLegacyContainerName(result.output)) {
    await adoptLegacyHost(session);
    return parseRunningContainers((await session.run(command)).output);
  }
  return parseRunningContainers(result.output);
}

/// Whether a `docker ps` listing names a container as an older client did.
bool _hasLegacyContainerName(String output) => output
    .split('\n')
    .map((line) => line.split('\t').first.trim())
    .any(DockerContainer.legacyWireNames.containsKey);

/// Answers in the shape of `docker ps`, so one parser reads both hosts: the
/// config is the install, the interface is the container being up.
final String freeBsdScanCommand = () {
  const container = DockerContainer.awg2;
  final paths = containerPathsOf(container);
  return "sudo sh -c '"
      'if [ -s ${paths.config} ]; then '
      'port=\$(sed -n "s/^ListenPort *= *//p" ${paths.config}); '
      'if ifconfig ${paths.interface} > /dev/null 2>&1; '
      'then state=Up; else state=Exited; fi; '
      r'printf "%s\t%s\t0.0.0.0:%s->%s/udp\n" '
      '${container.wireName} "\$state" "\$port" "\$port"; '
      "fi'";
}();

/// The original's names and Verqis's own. The enums say which one a name is.
final RegExp _containerName = RegExp(r'^\s*((?:amnezia|verqis)-[-a-z0-9]*)');
final RegExp _publishedPort = RegExp(r':([0-9]+)->[0-9]+/(udp|tcp)');
final RegExp _publishedHttpsPort = RegExp(r':([0-9]+)->443/tcp');

/// A line counts on its name alone, since the Tor site publishes no port. A
/// line without a status column is the older output and is read as running.
ServerScan parseRunningContainers(String output) {
  final containers = <InstalledContainer>[];
  final services = <InstalledService>[];
  var hasAmneziaDns = false;

  for (final line in output.split('\n')) {
    final name = _containerName.firstMatch(line)?.group(1);
    if (name == null) continue;

    if (name == AmneziaDns.containerName) hasAmneziaDns = true;

    final columns = line.split('\t');
    final isRunning =
        columns.length < 2 || columns[1].trimLeft().startsWith('Up');
    if (!isRunning) continue;

    final port = _publishedPort.firstMatch(line);
    if (ServiceContainer.fromWireName(name) case final ServiceContainer found) {
      final published = found == ServiceContainer.tProxy
          ? _publishedHttpsPort.firstMatch(line)
          : port;
      services.add(
        InstalledService(
          service: found,
          port: published?.group(1),
          hostPorts: {
            for (final match in _publishedPort.allMatches(line))
              match.group(1)!,
          }.toList(),
        ),
      );
      continue;
    }
    if (DockerContainer.fromWireName(name) case final DockerContainer found) {
      if (port == null) continue;
      containers.add(
        InstalledContainer(
          container: found,
          port: port.group(1)!,
          transportProto: port.group(2)!,
        ),
      );
    }
  }

  return ServerScan(
    containers: containers,
    services: services,
    hasAmneziaDns: hasAmneziaDns,
  );
}

abstract final class ServicePaths {
  static const String socks5Config = '/usr/local/3proxy/conf/3proxy.cfg';
  static const String telegramSecret = '/data/secret';
  static const String torHostname = '/var/lib/tor/hidden_service/hostname';
  static const String tProxyMeta = '/data/tproxy-meta';

  /// The install settings, left so another device finds more than the secret.
  static String snapshot(ServiceContainer service) =>
      '/data/amnezia-${service.settingsKey}-client.json';
}

final RegExp _socks5User = RegExp(r'users (\w+):CL:(\w+)');

/// Only the Telegram proxies keep one. The rest is read off the container.
Future<void> writeServiceSnapshot({
  required SshSession session,
  required ServiceContainer service,
  required Map<String, Object?> settings,
}) async {
  if (service != ServiceContainer.mtProxy &&
      service != ServiceContainer.telemt &&
      service != ServiceContainer.tProxy) {
    return;
  }
  await session.uploadTextToContainer(
    service.wireName,
    jsonEncode(settings),
    ServicePaths.snapshot(service),
  );
}

/// What a running service container was set up with. An unreadable value is
/// left out.
Future<Map<String, Object?>> readInstalledServiceSettings(
  SshSession session,
  InstalledService installed,
) async {
  final service = installed.service;
  final settings = <String, Object?>{
    if (installed.port != null) ConfigKeys.port: installed.port,
  };

  switch (service) {
    case ServiceContainer.sftp:
      settings.addAll(await _readSftpCredentials(session));

    case ServiceContainer.socks5Proxy:
      final config = await session.readTextFromContainer(
        service.wireName,
        ServicePaths.socks5Config,
      );
      if (_socks5User.firstMatch(config) case final RegExpMatch match) {
        settings[ConfigKeys.userName] = match.group(1);
        settings[ConfigKeys.password] = match.group(2);
      }

    case ServiceContainer.mtProxy:
    case ServiceContainer.telemt:
      settings.addAll(await _readSnapshot(session, service));
      final secret = await session.readTextFromContainer(
        service.wireName,
        ServicePaths.telegramSecret,
      );
      if (secret.trim().isNotEmpty) {
        final key = service == ServiceContainer.mtProxy
            ? ServiceSettingKeys.mtProxySecret
            : ServiceSettingKeys.telemtSecret;
        settings[key] = secret.trim();
      }

    case ServiceContainer.tProxy:
      settings.addAll(await _readSnapshot(session, service));
      final secret = (await session.readTextFromContainer(
        service.wireName,
        ServicePaths.telegramSecret,
      )).trim();
      if (_hexSecret.hasMatch(secret)) {
        settings[ServiceSettingKeys.tProxySecret] = secret;
      }
      _applyTProxyMeta(
        settings,
        await session.readTextFromContainer(
          service.wireName,
          ServicePaths.tProxyMeta,
        ),
      );
      for (final MapEntry(:key, :value) in tProxyLinks(settings).entries) {
        settings.putIfAbsent(key, () => value);
      }

    case ServiceContainer.torWebsite:
      final onion = await session.readTextFromContainer(
        service.wireName,
        ServicePaths.torHostname,
      );
      if (onion.trim().isNotEmpty) {
        settings[ServiceSettingKeys.site] = onion.trim();
      }

    case ServiceContainer.amneziaDns:
      break;
  }

  return settings;
}

final RegExp _hexSecret = RegExp(r'^[0-9a-fA-F]{32}$');

/// The ports in `tproxy-meta` win over the snapshot: the container publishes
/// what `configure_container.sh` was given.
void _applyTProxyMeta(Map<String, Object?> settings, String meta) {
  for (final line in meta.split('\n')) {
    final separator = line.indexOf('=');
    if (separator < 0) continue;
    final value = line.substring(separator + 1).trim();
    final key = switch (line.substring(0, separator).trim()) {
      'hostname' => ServiceSettingKeys.tProxyHostname,
      'email' => ServiceSettingKeys.tProxyAcmeEmail,
      'carrier' => ServiceSettingKeys.tProxyCarrierMode,
      'workers' => ServiceSettingKeys.tProxyWorkers,
      'http_port' => ServiceSettingKeys.tProxyHttpPort,
      'https_port' => ConfigKeys.port,
      _ => null,
    };
    if (key == null || value.isEmpty) continue;
    if (key == ServiceSettingKeys.tProxyHttpPort || key == ConfigKeys.port) {
      settings[key] = value;
    } else {
      settings.putIfAbsent(key, () => value);
    }
  }
}

/// The credentials survive only in the container's command line.
Future<Map<String, Object?>> _readSftpCredentials(SshSession session) async {
  final result = await session.run(
    "sudo docker inspect --format '{{.Config.Cmd}}' "
    '${ServiceContainer.sftp.wireName}',
  );
  final parts = result.output.replaceAll(RegExp(r'[\[\]]'), '').split(':');
  if (parts.length < 2) return const {};
  return {
    ConfigKeys.userName: parts[0].trim(),
    ConfigKeys.password: parts[1].trim(),
  };
}

/// A missing or unreadable snapshot reads as empty: older installs have none.
Future<Map<String, Object?>> _readSnapshot(
  SshSession session,
  ServiceContainer service,
) async {
  final text = await session.readTextFromContainer(
    service.wireName,
    ServicePaths.snapshot(service),
  );
  if (text.trim().isEmpty) return const {};
  try {
    final decoded = jsonDecode(text);
    return decoded is Map<String, Object?> ? decoded : const {};
  } on FormatException {
    return const {};
  }
}

/// Reads the server half of a running container. `I1`–`I5` come from
/// commented-out lines the daemon ignores but the client must match. Null when
/// the container carries no server config.
Future<ProtocolConfig?> readInstalledConfig(
  SshSession session,
  InstalledContainer installed,
) async {
  final container = installed.container;
  if (container.protocol == VpnProtocol.xray) {
    return _readInstalledXray(session, installed);
  }
  if (!DockerContainer.wireGuardFamily.contains(container)) return null;

  final paths = containerPathsOf(container);
  final text = await session.readTextFromContainer(
    container.wireName,
    paths.config,
  );
  if (text.trim().isEmpty) return null;
  final fields = readConfFields(text);

  final address = (fields['Address'] ?? '').split('/');
  final server = <String, Object?>{
    ConfigKeys.port: installed.port,
    ConfigKeys.transportProto: installed.transportProto,
    ConfigKeys.subnetAddress: address.isEmpty
        ? ProtocolDefaults.subnetAddress
        : address.first,
    ConfigKeys.subnetCidr: address.length > 1
        ? address[1]
        : ProtocolDefaults.subnetCidr,
  };

  if (container.protocol == VpnProtocol.awg) {
    for (final key in ConfigKeys.awgProtocolKeys) {
      final value = fields[key] ?? fields['# $key'];
      if (value != null) server[key] = value;
    }
    return AwgProtocolConfig(server: server, client: const {});
  }

  return WireGuardProtocolConfig(server: server, client: const {});
}

/// Null without `server.json`, which is written only when the first client is
/// issued: the install stopped in between.
Future<ProtocolConfig?> _readInstalledXray(
  SshSession session,
  InstalledContainer installed,
) async {
  final server = <String, Object?>{
    ConfigKeys.port: installed.port,
    ConfigKeys.transportProto: installed.transportProto,
  };

  final text = await session.readTextFromContainer(
    installed.container.wireName,
    xrayContainerPaths.config,
  );
  final document = _asObject(text);
  if (document.isEmpty) return null;
  final inbound = readObjectList(document, XrayKeys.inbounds).firstOrNull;
  if (inbound != null) {
    final stream = readObject(inbound, 'streamSettings');
    final reality = readObject(stream, 'realitySettings');

    _copy(server, XraySettingKeys.security, readString(stream, 'security'));
    _copy(server, XraySettingKeys.transport, switch (readString(
      stream,
      'network',
    )) {
      'xhttp' => 'xhttp',
      'kcp' => 'mkcp',
      null => null,
      _ => 'raw',
    });
    _copy(
      server,
      XraySettingKeys.fingerprint,
      readString(reality, 'fingerprint'),
    );
    final names = readStringList(reality, 'serverNames');
    // `target` is what current cores call `dest`.
    final target = readString(reality, 'dest') ?? readString(reality, 'target');
    if (target == xrayOwnSiteTarget && names.isNotEmpty) {
      server[XraySettingKeys.ownSite] = true;
      server[XraySettingKeys.ownSiteDomain] = names.first;
      _copy(server, XraySettingKeys.site, names.elementAtOrNull(1));
    } else {
      _copy(server, XraySettingKeys.sni, names.firstOrNull);
      _copy(server, XraySettingKeys.site, target?.split(':').first);
    }
    final tls = readObject(stream, 'tlsSettings');
    _copy(server, XraySettingKeys.sni, readString(tls, 'serverName'));
    final alpn = readStringList(tls, 'alpn');
    if (alpn.isNotEmpty) server[XraySettingKeys.alpn] = alpn.join(',');
    _readXhttp(server, readObject(stream, 'xhttpSettings'));
    _readMkcp(server, readObject(stream, 'kcpSettings'));
    if (readString(reality, 'mldsa65Seed') != null) {
      server[XraySettingKeys.mldsa65] = true;
    }
    final decryption = readString(
      readObject(inbound, 'settings'),
      'decryption',
    );
    if (decryption != null && decryption != 'none') {
      server[XraySettingKeys.vlessEncryption] = true;
    }

    final clients = readObjectList(readObject(inbound, 'settings'), 'clients');
    if (clients.isNotEmpty) {
      server[XraySettingKeys.flow] = readString(clients.first, 'flow') ?? '';
    }
  }

  return XrayProtocolConfig(
    server: server,
    client: const {},
    protocolName: VpnProtocol.xray.wireName,
  );
}

/// Only what the server's file carries, as defaults here would ask for a path
/// or mode the server does not serve.
void _readXhttp(Map<String, Object?> server, Map<String, Object?> xhttp) {
  if (xhttp.isEmpty) return;
  _copy(server, XraySettingKeys.xhttpHost, readString(xhttp, 'host'));
  _copy(server, XraySettingKeys.xhttpPath, readString(xhttp, 'path'));
  _copy(server, XraySettingKeys.xhttpMode, switch (readString(xhttp, 'mode')) {
    'auto' => 'Auto',
    'packet-up' => 'Packet-up',
    'stream-up' => 'Stream-up',
    'stream-one' => 'Stream-one',
    _ => null,
  });
  if (readObject(xhttp, 'h2Params').isNotEmpty) {
    server[XraySettingKeys.xhttpWideWindows] = true;
  }
  for (final (key, field) in const [
    (XraySettingKeys.xhttpDisableGrpc, 'noGRPCHeader'),
    (XraySettingKeys.xhttpDisableSse, 'noSSEHeader'),
    (XraySettingKeys.xPaddingObfsMode, 'xPaddingObfsMode'),
  ]) {
    if (readBool(xhttp, field) case final bool flag) server[key] = flag;
  }
  for (final (key, field) in const [
    (XraySettingKeys.xhttpSessionPlacement, 'sessionIDPlacement'),
    (XraySettingKeys.xhttpSeqPlacement, 'seqPlacement'),
    (XraySettingKeys.xhttpUplinkDataPlacement, 'uplinkDataPlacement'),
    (XraySettingKeys.xPaddingPlacement, 'xPaddingPlacement'),
    (XraySettingKeys.xPaddingMethod, 'xPaddingMethod'),
  ]) {
    _copy(server, key, _capitalized(readString(xhttp, field)));
  }
  for (final (key, field) in const [
    (XraySettingKeys.xhttpSessionKey, 'sessionIDKey'),
    (XraySettingKeys.xhttpSeqKey, 'seqKey'),
    (XraySettingKeys.xhttpUplinkDataKey, 'uplinkDataKey'),
    (XraySettingKeys.xhttpScMaxBufferedPosts, 'scMaxBufferedPosts'),
    (XraySettingKeys.xPaddingKey, 'xPaddingKey'),
    (XraySettingKeys.xPaddingHeader, 'xPaddingHeader'),
  ]) {
    _copy(server, key, readString(xhttp, field));
  }
  for (final (minKey, maxKey, field) in const [
    (
      XraySettingKeys.xhttpScMaxEachPostBytesMin,
      XraySettingKeys.xhttpScMaxEachPostBytesMax,
      'scMaxEachPostBytes',
    ),
    (
      XraySettingKeys.xhttpScStreamUpServerSecsMin,
      XraySettingKeys.xhttpScStreamUpServerSecsMax,
      'scStreamUpServerSecs',
    ),
    (
      XraySettingKeys.xPaddingBytesMin,
      XraySettingKeys.xPaddingBytesMax,
      'xPaddingBytes',
    ),
  ]) {
    if (_range(xhttp[field]) case (final from, final to)) {
      server[minKey] = '$from';
      server[maxKey] = '$to';
    }
  }
}

void _readMkcp(Map<String, Object?> server, Map<String, Object?> kcp) {
  for (final (key, field) in const [
    (XraySettingKeys.mkcpMtu, 'mtu'),
    (XraySettingKeys.mkcpTti, 'tti'),
    (XraySettingKeys.mkcpUplinkCapacity, 'uplinkCapacity'),
    (XraySettingKeys.mkcpDownlinkCapacity, 'downlinkCapacity'),
    (XraySettingKeys.mkcpCwndMultiplier, 'cwndMultiplier'),
    (XraySettingKeys.mkcpMaxSendingWindow, 'maxSendingWindow'),
  ]) {
    _copy(server, key, readInt(kcp, field)?.toString());
  }
}

/// The core takes `"a-b"`, a single number, or the older `{from, to}`.
(int, int)? _range(Object? value) {
  switch (value) {
    case final int single:
      return (single, single);
    case final String text:
      final parts = text.split('-').map((part) => int.tryParse(part.trim()));
      return switch (parts.toList()) {
        [final int single] => (single, single),
        [final int from, final int to] => (from, to),
        _ => null,
      };
    case final Map<String, Object?> bounds:
      final from = readInt(bounds, 'from');
      final to = readInt(bounds, 'to');
      return from == null || to == null ? null : (from, to);
  }
  return null;
}

/// The form offers `Path`, the file holds `path`.
String? _capitalized(String? value) => value == null || value.isEmpty
    ? value
    : '${value[0].toUpperCase()}${value.substring(1)}';

Map<String, Object?> _asObject(String text) {
  if (text.trim().isEmpty) return const {};
  try {
    final decoded = jsonDecode(text);
    return decoded is Map<String, Object?> ? decoded : const {};
  } on FormatException {
    return const {};
  }
}

void _copy(Map<String, Object?> server, String key, String? value) {
  if (value != null && value.isNotEmpty) server[key] = value;
}
