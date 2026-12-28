import 'package:meta/meta.dart';

import '../ssh/ssh_session.dart';
import 'sshd_guard.dart';

/// Since Ubuntu 22.10 `ssh` is socket-activated and ignores `Port` in
/// `sshd_config`.
enum SshPortMechanism { socket, daemon }

@immutable
final class SshPortProbe {
  const SshPortProbe({
    required this.mechanism,
    required this.includesDirectory,
    required this.unit,
    required this.firewalls,
    required this.listening,
    this.declared = false,
  });

  final SshPortMechanism mechanism;

  /// Whether `sshd_config` includes `sshd_config.d/*.conf` at the top, where
  /// our file wins: OpenSSH takes the first value.
  final bool includesDirectory;

  /// `ssh` on Debian and Ubuntu, `sshd` almost everywhere else.
  final String unit;

  /// ufw counts once installed, on or off: a rule added while it is off keeps
  /// the port open when someone turns it on. firewalld counts while running.
  final Set<SshFirewall> firewalls;

  final List<int> listening;

  /// Whether `sshd_config` links somewhere root cannot write, as on NixOS.
  final bool declared;
}

enum SshFirewall { ufw, firewalld }

/// Read-only. The mechanism is asked of systemd, not guessed from the distro.
const String sshPortProbeCommand = r'''
echo "socket=$(systemctl is-active ssh.socket 2>/dev/null || echo unknown)"
echo "unit=$(systemctl list-unit-files 'ssh.service' 'sshd.service' 2>/dev/null | awk '/\.service/ {sub(/\.service/, "", $1); print $1; exit}')"
echo "include=$(grep -qsE '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' /etc/ssh/sshd_config && echo yes || echo no)"
command -v ufw >/dev/null 2>&1 && echo "ufw=installed"
echo "firewalld=$(systemctl is-active firewalld 2>/dev/null || echo unknown)"
sudo ss -lntpH 2>/dev/null | awk '/sshd|ssh\.socket/ {sub(/.*:/, "", $4); print "listening=" $4}'
echo "declared=$( [ -L /etc/ssh/sshd_config ] && ! sudo test -w "$(readlink -f /etc/ssh/sshd_config)" && echo yes || echo no)"
''';

SshPortProbe sshPortProbeOf(String output) {
  var socketActive = false;
  var unit = 'ssh';
  var includes = false;
  var declared = false;
  final firewalls = <SshFirewall>{};
  final listening = <int>{};

  for (final line in output.split('\n')) {
    final trimmed = line.trim();
    if (trimmed == 'socket=active') socketActive = true;
    if (trimmed.startsWith('unit=')) {
      final named = trimmed.substring('unit='.length).trim();
      if (named.isNotEmpty) unit = named;
    }
    if (trimmed == 'include=yes') includes = true;
    if (trimmed == 'declared=yes') declared = true;
    if (trimmed == 'ufw=installed') firewalls.add(SshFirewall.ufw);
    if (trimmed == 'firewalld=active') firewalls.add(SshFirewall.firewalld);
    if (trimmed.startsWith('listening=')) {
      final port = int.tryParse(trimmed.substring('listening='.length).trim());
      if (port != null) listening.add(port);
    }
  }

  return SshPortProbe(
    mechanism: socketActive ? SshPortMechanism.socket : SshPortMechanism.daemon,
    includesDirectory: includes,
    unit: unit,
    firewalls: firewalls,
    listening: listening.toList()..sort(),
    declared: declared,
  );
}

Future<SshPortProbe> probeSshPort(SshSession session) async {
  final result = await session.run(sshPortProbeCommand);
  return sshPortProbeOf(result.output);
}

const String sshPortSocketOverride =
    '/etc/systemd/system/ssh.socket.d/50-verqis-port.conf';
const String sshPortConfigFile = '/etc/ssh/sshd_config.d/50-verqis-port.conf';

/// The old port stays open in the firewall until the caller proves the new one.
/// The empty `ListenStream=` clears 22, and each family gets its own address:
/// under `BindIPv6Only=ipv6-only` a bare port refuses IPv4.
String sshPortCommand({required int port, required SshPortProbe probe}) {
  final firewall = [
    for (final firewall in probe.firewalls)
      switch (firewall) {
        SshFirewall.ufw => 'sudo ufw allow $port/tcp >/dev/null 2>&1 || true\n',
        SshFirewall.firewalld =>
          'sudo firewall-cmd --permanent --add-port=$port/tcp >/dev/null 2>&1 || true\n'
              'sudo firewall-cmd --reload >/dev/null 2>&1 || true\n',
      },
  ].join();

  // Otherwise enforcing SELinux silently refuses `sshd` the new port.
  const selinux =
      'command -v semanage >/dev/null 2>&1 && '
      'sudo semanage port -a -t ssh_port_t -p tcp PORT >/dev/null 2>&1 || true\n';

  if (probe.mechanism == SshPortMechanism.socket) {
    return '$firewall'
        '${selinux.replaceAll('PORT', '$port')}'
        'sudo mkdir -p /etc/systemd/system/ssh.socket.d\n'
        'printf "%s\\n" "[Socket]" "ListenStream=" '
        '"ListenStream=0.0.0.0:$port" "ListenStream=[::]:$port" | '
        'sudo tee $sshPortSocketOverride >/dev/null\n'
        'sudo systemctl daemon-reload\n'
        'sudo systemctl restart ssh.socket\n';
  }

  final write = probe.includesDirectory
      ? 'sudo mkdir -p /etc/ssh/sshd_config.d\n'
            'printf "%s\\n" "Port $port" | '
            'sudo tee $sshPortConfigFile >/dev/null\n'
      : 'sudo sed -i -E "s/^[[:space:]]*#?[[:space:]]*Port[[:space:]]+[0-9]+.*/Port $port/" '
            '/etc/ssh/sshd_config\n'
            'grep -qE "^Port $port\$" /etc/ssh/sshd_config || '
            'printf "%s\\n" "Port $port" | sudo tee -a /etc/ssh/sshd_config >/dev/null\n';

  return '$firewall'
      '${selinux.replaceAll('PORT', '$port')}'
      '$write'
      'sudo systemctl restart ${probe.unit}\n';
}

const String sshPortGuardUnit = 'verqis-ssh-port-guard';

const SshdGuard _guard = SshdGuard(sshPortGuardUnit);

/// [port] is the one to go back to.
String sshPortGuardCommand({required SshPortProbe probe, required int port}) =>
    _guard.armCommand(sshPortRevertCommand(probe: probe, port: port));

Future<void> armSshPortGuard(
  SshSession session, {
  required SshPortProbe probe,
  required int port,
}) => _guard.arm(session, sshPortRevertCommand(probe: probe, port: port));

Future<void> standDownSshPortGuard(SshSession session) =>
    _guard.standDown(session);

/// Removes our file rather than writing the old port into it.
String sshPortRevertCommand({required SshPortProbe probe, required int port}) {
  if (probe.mechanism == SshPortMechanism.socket) {
    return 'sudo rm -f $sshPortSocketOverride\n'
        'sudo systemctl daemon-reload\n'
        'sudo systemctl restart ssh.socket\n';
  }
  if (probe.includesDirectory) {
    return 'sudo rm -f $sshPortConfigFile\n'
        'sudo systemctl restart ${probe.unit}\n';
  }
  return 'sudo sed -i -E "s/^[[:space:]]*Port[[:space:]]+[0-9]+.*/Port $port/" '
      '/etc/ssh/sshd_config\n'
      'sudo systemctl restart ${probe.unit}\n';
}
