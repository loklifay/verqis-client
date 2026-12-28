/// The half of `setup_host_firewall.sh` that has to survive a restart: the
/// script only runs `sysctl -w`, and the ported script stays unedited. Its
/// CVE-2026-98432 block lives here alone: run line by line it never worked.
library;

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../ssh/container_runtime.dart';
import '../ssh/ssh_session.dart';
import 'patch_host_hooks.dart';

const AppLogger _logger = AppLogger('install');

const String hostTuningSysctlPath = '/etc/sysctl.d/99-verqis.conf';

/// Where older clients wrote it. Recognised, and removed by the next write.
const String legacyHostTuningSysctlPath = '/etc/sysctl.d/99-amnezia.conf';

/// The watcher matches `<container>.*.sh`, and no container has this name.
const String _hostTuningHookPath =
    '${PatchHostHooks.directory}/00-host-tuning.sh';

const String _markerName = '# verqis host tuning';
const String _legacyMarkerName = '# amnezia-client host tuning';
const String _marker = '$_markerName 2';

/// Only forwarding: every other key of the script is raised, never lowered,
/// which a sysctl.d file cannot say.
const String hostTuningSysctl =
    '''
$_marker
#
# Written by the Verqis client beside setup_host_firewall.sh, which applies
# the same values for this boot only.

net.ipv4.ip_forward=1
''';

/// Not in `sysctl.d`: the conntrack key exists only once Docker loads
/// `nf_conntrack`, and a machine that has more keeps it. The CVE rule stays
/// last: its status is the hook's, which the agent logs.
const String hostTuningHook =
    '''
#!/bin/sh
$_marker

raise() {
  [ "\$(sysctl -n "\$1" 2>/dev/null || echo 0)" -ge "\$2" ] 2>/dev/null ||
    sysctl -w "\$1=\$2" >/dev/null 2>&1 || true
}

raise net.netfilter.nf_conntrack_max 262144
raise net.core.rmem_max 67108864
raise net.core.wmem_max 67108864

below() {
  awk -v a="\$1" -v b="\$2" 'BEGIN {
    n = split(a, x, "."); m = split(b, y, ".")
    for (i = 1; i <= (n > m ? n : m); i++) {
      if (x[i] + 0 < y[i] + 0) exit 0
      if (x[i] + 0 > y[i] + 0) exit 1
    }
    exit 1
  }'
}

# CVE-2026-98432, a use-after-free on the IPv4 options of a TCP handshake: the
# fixed releases as the original lists them. Debian and Ubuntu name the ABI
# (6.1.0-31) rather than the release, and read as unfixed.
kernel=\$(uname -r)
kernel=\${kernel%%-*}
case \$kernel in
  5.10.*) fixed=5.10.272 ;;
  6.1.*) fixed=6.1.190 ;;
  6.6.*) fixed=6.6.159 ;;
  6.12.*) fixed=6.12.113 ;;
  6.18.*) fixed=6.18.56 ;;
  7.2.*) fixed=7.2.10 ;;
  *) fixed=7.3 ;;
esac
if ! below "\$kernel" 4.4 && below "\$kernel" "\$fixed"; then
  set -- -p tcp -m u32 --u32 '0>>24&0xF=6:15' -j DROP \\
    -m comment --comment $hostTuningCveComment
  iptables -t raw -C PREROUTING "\$@" 2>/dev/null ||
    iptables -t raw -I PREROUTING "\$@"
fi
''';

/// Marks the raw-table rule that drops TCP carrying IPv4 options.
const String hostTuningCveComment = 'cve-2026-98432';

/// Idempotent, and applied for this boot as well. An agent that will not start
/// does not fail the install unless [agentRequired]. False when the hook
/// itself failed, as an `iptables` without `u32` does.
Future<bool> installHostTuning(
  SshSession session, {
  bool agentRequired = false,
}) async {
  await writeHostFile(
    session,
    hostTuningSysctlPath,
    hostTuningSysctl,
    mode: '0644',
  );
  await _removeLegacySysctl(session);
  await writeHostFile(
    session,
    _hostTuningHookPath,
    hostTuningHook,
    mode: '0755',
  );

  final applied = await session.run('sudo sh $_hostTuningHookPath');
  if (applied.exitCode != 0) {
    _logger.warning(
      'The host tuning hook failed (${applied.exitCode}): '
      '${applied.stderr.trim()}',
    );
  }

  try {
    await installHostRunner(session);
  } on PatchFailure catch (failure, stackTrace) {
    if (agentRequired) rethrow;
    _logger.failure(
      'The conntrack ceiling will not outlive this boot',
      failure,
      stackTrace,
    );
  }
  return applied.exitCode == 0;
}

/// Asked for by hand, so a machine without our install gets the agent too.
/// FreeBSD has no Docker to run it.
Future<bool> applyHostTuning(SshSession session) async {
  if (await session.hostSystem() == HostSystem.freeBsd) {
    throw const ServerFailure(ServerFailureReason.needsDocker);
  }
  return installHostTuning(session, agentRequired: true);
}

/// Only where an install of ours left the tuning, so a machine set up earlier
/// gets the hook this client carries and no one else's gets an agent.
Future<void> refreshHostTuning(SshSession session) async {
  final installed = await readHostFile(session, hostTuningSysctlPath);
  if (!installed.contains(_markerName) && !await _hasLegacySysctl(session)) {
    return;
  }
  await installHostTuning(session);
}

/// Applied values stay until reboot: the previous ones were never recorded.
Future<void> removeHostTuning(SshSession session) async {
  await session.run('sudo rm -f $hostTuningSysctlPath');
  await _removeLegacySysctl(session);
  await removeHostRunner(session);
}

Future<bool> _hasLegacySysctl(SshSession session) async => (await readHostFile(
  session,
  legacyHostTuningSysctlPath,
)).contains(_legacyMarkerName);

/// Only a file an older client marked: the name alone could be someone's own.
Future<void> _removeLegacySysctl(SshSession session) async {
  if (await _hasLegacySysctl(session)) {
    await session.run('sudo rm -f $legacyHostTuningSysctlPath');
  }
}
