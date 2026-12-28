import 'dart:convert';
import 'dart:math';

import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server_patch.dart';
import '../../ssh/ssh_session.dart';
import '../clients_table.dart';
import '../container_paths.dart';
import '../patch_host_hooks.dart';
import '../server_patch.dart';

/// Gives the tunnel a working IPv6: the stock server routes `::/0` into the
/// tunnel without giving the client an address.
final class Ipv6Patch implements ServerPatch {
  const Ipv6Patch();

  /// Kept, so reapplying does not give every client a new address.
  static const String prefixKey = 'prefix';

  static const String dockerConfig = '/etc/docker/daemon.json';

  @override
  ServerPatchId get id => ServerPatchId.ipv6;

  @override
  PatchControl get control => PatchControl.toggle;

  /// Not XRay: `domainStrategy` inside the core decides its family.
  @override
  Set<DockerContainer> get containers => DockerContainer.wireGuardFamily;

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    if (!await hasSystemd(context.session)) {
      return const PatchPrecheck.blocked(PatchFailureReason.systemdMissing);
    }

    final daemonArgs = await context.session.run(_dockerDaemonArgsCommand);
    if (daemonArgs.stdout.trim().isEmpty) {
      return const PatchPrecheck.blocked(PatchFailureReason.runtimeNotDocker);
    }
    final configFile = daemonConfigFileOf(daemonArgs.stdout);
    if (configFile != null && configFile != dockerConfig) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.dockerConfigElsewhere,
      );
    }

    final routes = await context.session.run('ip -6 route show default');
    final addresses = await context.session.run('ip -6 addr show scope global');
    if (routes.stdout.trim().isEmpty || addresses.stdout.trim().isEmpty) {
      return const PatchPrecheck.blocked(PatchFailureReason.hostHasNoIpv6);
    }

    final tools = await context.session.run(
      'sudo docker exec -i ${context.containerName} '
      'sh -c "command -v ip6tables || true"',
    );
    if (!tools.stdout.contains('ip6tables')) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.containerLacksIpv6Tools,
      );
    }

    final daemon = await readHostFile(context.session, dockerConfig);
    final Map<String, Object?> settings;
    try {
      settings = _decodeDaemonConfig(daemon);
    } on FormatException {
      return const PatchPrecheck.blocked(
        PatchFailureReason.dockerConfigUnreadable,
      );
    }

    final issued = await _issuedAccesses(context);
    return PatchPrecheck.ready(
      notices: {
        if (settings['ipv6'] != true) PatchNotice.dockerDaemonRestart,
        PatchNotice.ipv6PerAccess,
      },
      detail: '${issued.length}',
      affected: issued,
    );
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final prefix = _prefixOf(context.settings) ?? _newUniqueLocalPrefix();

    final daemon = await readHostFile(context.session, dockerConfig);
    final settings = _decodeDaemonConfig(daemon);
    if (settings['ipv6'] != true) {
      settings['ipv6'] = true;
      settings['fixed-cidr-v6'] ??= '$prefix:1::/64';
      await writeHostFile(
        context.session,
        dockerConfig,
        '${const JsonEncoder.withIndent('  ').convert(settings)}\n',
        mode: '0644',
      );
      await context.session.run('sudo systemctl restart docker');
    }

    return PatchApplication(
      settings: {prefixKey: prefix},
      containerHook: _containerHook(prefix, context.tunnelInterface),
      hostHook: _hostHook(prefix),
    );
  }

  @override
  Future<void> remove(ServerPatchContext context) async {
    final prefix = _prefixOf(context.settings);
    if (prefix == null) return;

    await context.session.runScriptInContainer(
      context.containerName,
      _containerUndo(prefix, context.tunnelInterface),
    );
    await context.session.run('sudo sh -c ${quoteForShell(_hostUndo(prefix))}');

    // `daemon.json` stays: reverting would restart every container again.
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final result = await context.session.run(
      'sudo docker exec -i ${context.containerName} '
      'ip -6 addr show dev ${context.tunnelInterface}',
    );
    if (result.output.contains('No such container') ||
        result.output.contains('does not exist')) {
      return ServerPatchState.unknown;
    }

    final prefix = _prefixOf(context.settings);
    if (prefix != null) {
      return result.stdout.contains('$prefix::1')
          ? ServerPatchState.applied
          : ServerPatchState.absent;
    }
    // Applied elsewhere or by hand: any unique local address counts.
    return RegExp(r'inet6\s+fd').hasMatch(result.stdout)
        ? ServerPatchState.applied
        : ServerPatchState.absent;
  }

  /// Accesses that stay IPv4-only until each is given an address. Reads the
  /// table directly, since `readClients` may write. Without names, peers are
  /// only counted.
  Future<List<String>> _issuedAccesses(ServerPatchContext context) async {
    final table = await context.session.readTextFromContainer(
      context.containerName,
      clientsTablePath(context.docker),
    );
    final clients = parseClientsTable(table);
    if (clients.isNotEmpty) {
      return [for (final client in clients) client.name];
    }

    final peers = await context.session.run(
      'sudo docker exec -i ${context.containerName} '
      'sh -c "grep -c \'\\[Peer\\]\' ${_configPathOf(context)} || true"',
    );
    return List<String>.filled(int.tryParse(peers.stdout.trim()) ?? 0, '');
  }

  static String _configPathOf(ServerPatchContext context) =>
      containerPathsOf(context.docker).config;

  /// Adds the address here rather than to the server config, which accesses
  /// are issued from.
  static String _containerHook(String prefix, String tunnelInterface) =>
      '''
#!/bin/sh
# Written by the Verqis client: the IPv6 patch, re-applied at every start.

subnet=$prefix::/64
address=$prefix::1/64
tunnel=$tunnelInterface

sysctl -w net.ipv6.conf.all.forwarding=1 > /dev/null 2>&1

ip -6 addr show dev "\$tunnel" 2>/dev/null | grep -q "$prefix::1" ||
  ip -6 addr add "\$address" dev "\$tunnel"

ip6tables -C INPUT -i "\$tunnel" -j ACCEPT 2>/dev/null ||
  ip6tables -A INPUT -i "\$tunnel" -j ACCEPT
ip6tables -C FORWARD -i "\$tunnel" -j ACCEPT 2>/dev/null ||
  ip6tables -A FORWARD -i "\$tunnel" -j ACCEPT
ip6tables -C OUTPUT -o "\$tunnel" -j ACCEPT 2>/dev/null ||
  ip6tables -A OUTPUT -o "\$tunnel" -j ACCEPT
ip6tables -C FORWARD -m state --state ESTABLISHED,RELATED -j ACCEPT 2>/dev/null ||
  ip6tables -A FORWARD -m state --state ESTABLISHED,RELATED -j ACCEPT

for out in eth0 eth1; do
  ip6tables -C FORWARD -i "\$tunnel" -o "\$out" -s "\$subnet" -j ACCEPT 2>/dev/null ||
    ip6tables -A FORWARD -i "\$tunnel" -o "\$out" -s "\$subnet" -j ACCEPT
  ip6tables -t nat -C POSTROUTING -s "\$subnet" -o "\$out" -j MASQUERADE 2>/dev/null ||
    ip6tables -t nat -A POSTROUTING -s "\$subnet" -o "\$out" -j MASQUERADE
done
''';

  static String _containerUndo(String prefix, String tunnelInterface) =>
      '''
#!/bin/sh
subnet=$prefix::/64
address=$prefix::1/64
tunnel=$tunnelInterface

for out in eth0 eth1; do
  ip6tables -t nat -C POSTROUTING -s "\$subnet" -o "\$out" -j MASQUERADE 2>/dev/null &&
    ip6tables -t nat -D POSTROUTING -s "\$subnet" -o "\$out" -j MASQUERADE
  ip6tables -C FORWARD -i "\$tunnel" -o "\$out" -s "\$subnet" -j ACCEPT 2>/dev/null &&
    ip6tables -D FORWARD -i "\$tunnel" -o "\$out" -s "\$subnet" -j ACCEPT
done

ip6tables -C OUTPUT -o "\$tunnel" -j ACCEPT 2>/dev/null &&
  ip6tables -D OUTPUT -o "\$tunnel" -j ACCEPT
ip6tables -C FORWARD -i "\$tunnel" -j ACCEPT 2>/dev/null &&
  ip6tables -D FORWARD -i "\$tunnel" -j ACCEPT
ip6tables -C INPUT -i "\$tunnel" -j ACCEPT 2>/dev/null &&
  ip6tables -D INPUT -i "\$tunnel" -j ACCEPT

ip -6 addr del "\$address" dev "\$tunnel" 2>/dev/null
exit 0
''';

  /// NAT66 for the bridge ourselves: Docker does it only with `experimental`.
  static String _hostHook(String prefix) =>
      '''
#!/bin/sh
# Written by the Verqis client: the host half of the IPv6 patch.

bridge=$prefix:1::/64

sysctl -w net.ipv6.conf.all.forwarding=1 > /dev/null 2>&1

uplink=\$(ip -6 route show default | sed -n 's/.* dev \\([^ ]*\\).*/\\1/p' | head -n 1)
[ -n "\$uplink" ] || exit 0

ip6tables -t nat -C POSTROUTING -s "\$bridge" -o "\$uplink" -j MASQUERADE 2>/dev/null ||
  ip6tables -t nat -A POSTROUTING -s "\$bridge" -o "\$uplink" -j MASQUERADE
ip6tables -C FORWARD -s "\$bridge" -j ACCEPT 2>/dev/null ||
  ip6tables -A FORWARD -s "\$bridge" -j ACCEPT
ip6tables -C FORWARD -d "\$bridge" -j ACCEPT 2>/dev/null ||
  ip6tables -A FORWARD -d "\$bridge" -j ACCEPT
''';

  static String _hostUndo(String prefix) =>
      '''
bridge=$prefix:1::/64
uplink=\$(ip -6 route show default | sed -n 's/.* dev \\([^ ]*\\).*/\\1/p' | head -n 1)
if [ -n "\$uplink" ]; then
  ip6tables -t nat -C POSTROUTING -s "\$bridge" -o "\$uplink" -j MASQUERADE 2>/dev/null &&
    ip6tables -t nat -D POSTROUTING -s "\$bridge" -o "\$uplink" -j MASQUERADE
fi
ip6tables -C FORWARD -s "\$bridge" -j ACCEPT 2>/dev/null &&
  ip6tables -D FORWARD -s "\$bridge" -j ACCEPT
ip6tables -C FORWARD -d "\$bridge" -j ACCEPT 2>/dev/null &&
  ip6tables -D FORWARD -d "\$bridge" -j ACCEPT
exit 0
''';
}

/// Unique local with NAT66: most machines have no delegated global prefix.
String _newUniqueLocalPrefix() {
  final random = Random.secure();
  String group() => random.nextInt(0x10000).toRadixString(16).padLeft(4, '0');
  return 'fd${random.nextInt(0x100).toRadixString(16).padLeft(2, '0')}'
      ':${group()}:${group()}';
}

String? _prefixOf(Map<String, Object?> settings) {
  final value = settings[Ipv6Patch.prefixKey];
  return value is String && value.isNotEmpty ? value : null;
}

const String _dockerDaemonArgsCommand =
    'ps -o args= -C dockerd 2>/dev/null || true';

/// Null for the default. On NixOS it points into the store, where
/// `/etc/docker/daemon.json` is read by nobody.
String? daemonConfigFileOf(String daemonArgs) =>
    RegExp(r'--config-file[=\s]+(\S+)').firstMatch(daemonArgs)?.group(1);

/// Empty when absent. Throws [FormatException] for a non-object.
Map<String, Object?> _decodeDaemonConfig(String text) {
  if (text.trim().isEmpty) return <String, Object?>{};
  final decoded = jsonDecode(text);
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('daemon.json is not an object');
  }
  return Map<String, Object?>.of(decoded);
}
