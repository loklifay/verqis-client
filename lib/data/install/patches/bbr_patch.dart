import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server_patch.dart';
import '../legacy_names.dart';
import '../patch_host_hooks.dart';
import '../server_patch.dart';

/// Puts the outgoing TCP of the machine and the container on BBR, and removal
/// restores what it found. XRay only: the WireGuard family tunnels the
/// client's TCP, which the server's congestion control never sees.
final class BbrPatch implements ServerPatch {
  const BbrPatch();

  static const String previousControlKey = 'previousControl';
  static const String previousQdiscKey = 'previousQdisc';

  static const String controlKey = 'net.ipv4.tcp_congestion_control';
  static const String qdiscKey = 'net.core.default_qdisc';

  @override
  ServerPatchId get id => ServerPatchId.bbr;

  @override
  PatchControl get control => PatchControl.toggle;

  @override
  Set<DockerContainer> get containers => const {DockerContainer.xray};

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    if (!await _hasBbr(context)) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.congestionControlUnavailable,
      );
    }

    return const PatchPrecheck.ready();
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    // Only once, otherwise a repeat would remember `bbr` as the previous value.
    final settings = Map<String, Object?>.of(context.settings);
    if (settings[previousControlKey] == null) {
      settings[previousControlKey] = await _read(context, controlKey);
      settings[previousQdiscKey] = await _read(context, qdiscKey);
    }

    return PatchApplication(
      settings: settings,
      hostHook: _hostHook(context.containerName),
    );
  }

  @override
  Future<void> remove(ServerPatchContext context) async {
    final previousControl = context.settings[previousControlKey];
    final previousQdisc = context.settings[previousQdiscKey];
    if (previousControl is! String || previousControl.isEmpty) return;

    await context.session.run('sudo sysctl -w $controlKey=$previousControl');
    await context.session.run(
      "sudo sh -c '${_inContainer(context.containerName, previousControl)}'",
    );
    if (previousQdisc is String && previousQdisc.isNotEmpty) {
      await context.session.run('sudo sysctl -w $qdiscKey=$previousQdisc');
    }
  }

  /// The hook first: `bbr` is the kernel default on current Ubuntu.
  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final trace = await context.session.run(
      '${testEitherPath('-f', PatchHostHooks.hookPath(context.containerName, id))} '
      '&& echo present || true',
    );
    if (!trace.stdout.contains('present')) return ServerPatchState.absent;

    final result = await context.session.run('sudo sysctl -n $controlKey');
    final current = result.stdout.trim();
    if (current.isEmpty) return ServerPatchState.unknown;

    // Empty while the container is down, whose next start takes the hook.
    final inside = await context.session.run(
      'sudo docker exec ${context.containerName} cat $_controlPath 2>/dev/null',
    );
    return current == 'bbr' && {'', 'bbr'}.contains(inside.stdout.trim())
        ? ServerPatchState.applied
        : ServerPatchState.absent;
  }

  /// The available list names only loaded modules, so `modinfo` asks about an
  /// unloaded one without changing anything.
  Future<bool> _hasBbr(ServerPatchContext context) async {
    final available = await context.session.run(
      'sudo sysctl -n net.ipv4.tcp_available_congestion_control',
    );
    if (available.stdout.split(RegExp(r'\s+')).contains('bbr')) return true;

    final module = await context.session.run('modinfo tcp_bbr 2>/dev/null');
    return module.stdout.contains('tcp_bbr');
  }

  Future<String> _read(ServerPatchContext context, String key) async =>
      (await context.session.run('sudo sysctl -n $key')).stdout.trim();

  static const String _controlPath =
      '/proc/sys/net/ipv4/tcp_congestion_control';

  /// A container keeps the algorithm its network namespace was born with.
  static String _inContainer(String container, String control) =>
      'pid=\$(docker inspect -f {{.State.Pid}} $container 2>/dev/null); '
      '[ "\${pid:-0}" -gt 0 ] && '
      'nsenter -t "\$pid" -n sysctl -w $controlKey=$control > /dev/null';

  /// `fq` goes with BBR, which needs its pacing.
  static String _hostHook(String container) =>
      '''
#!/bin/sh
# Written by the Verqis client: the BBR patch.

modprobe tcp_bbr 2>/dev/null
sysctl -w $qdiscKey=fq > /dev/null
sysctl -w $controlKey=bbr > /dev/null
${_inContainer(container, 'bbr')}
exit 0
''';
}
