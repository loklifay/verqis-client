import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../install/host_ports.dart';
import 'script_registry.dart';
import 'ssh_session.dart';

const AppLogger _logger = AppLogger('ssh');

Future<void> checkConnection(SshSession session, ScriptRegistry scripts) async {
  await session.runScript(await scripts.shared(SharedScript.checkConnection));
}

Future<void> checkUserInSudo(
  SshSession session,
  ScriptRegistry scripts, {
  required String userName,
}) async {
  final result = await session.runScript(
    await scripts.shared(SharedScript.checkUserInSudo),
  );
  final reason = sudoFailureOf(result.output, isRoot: userName == 'root');
  if (reason != null) throw SshFailure(reason);
}

Future<PackageManagerState> checkPackageManager(
  SshSession session,
  ScriptRegistry scripts,
) async {
  final result = await session.runScript(
    await scripts.shared(SharedScript.checkServerIsBusy),
  );
  final state = packageManagerStateOf(result.stdout);
  if (state == PackageManagerState.busy &&
      !_linesOf(result.stdout).contains(_packageManagerBusyMarker)) {
    _logger.warning(
      'package manager check answered no marker: ${result.output}',
    );
  }
  return state;
}

/// Without a TUN device (OpenVZ, some LXC) the container runs but `awg-quick`
/// never raises an interface. On a fresh KVM the module is often just not
/// loaded yet, so `modprobe` runs.
const String tunProbeCommand =
    '{ [ -c /dev/net/tun ] || sudo modprobe tun > /dev/null 2>&1 ; } ; '
    '{ [ -c /dev/net/tun ] && echo tun=yes || echo tun=no ; } ; '
    r'echo "virt=$(systemd-detect-virt 2>/dev/null || echo unknown)"';

typedef TunProbe = ({bool device, String virtualization});

TunProbe tunProbeOf(String output) {
  var device = false;
  var virtualization = 'unknown';
  for (final line in output.split('\n')) {
    final trimmed = line.trim();
    if (trimmed == 'tun=yes') device = true;
    if (trimmed.startsWith('virt=')) {
      final named = trimmed.substring('virt='.length).trim();
      if (named.isNotEmpty) virtualization = named;
    }
  }
  return (device: device, virtualization: virtualization);
}

/// The virtualization goes to the log only: the remedy is the same either way.
Future<void> checkTunDevice(SshSession session) async {
  final result = await session.run(tunProbeCommand);
  final probe = tunProbeOf(result.output);
  if (probe.device) return;
  _logger.warning(
    'The server has no TUN device, virtualization ${probe.virtualization}',
  );
  throw const ServerFailure(ServerFailureReason.tunDeviceMissing);
}

/// Falls back to `ss` where `lsof` is missing, or every port would look free.
Future<void> checkPortIsFree(
  SshSession session, {
  required String port,
  required String transportProto,
}) async {
  final busy = await busyPortsOn(
    session,
    transport: transportProto.toLowerCase(),
  );
  if (busy.containsKey(int.tryParse(port))) {
    throw const ServerFailure(ServerFailureReason.portInUse);
  }
}

/// Printed by `check_user_in_sudo.sh` for an account in `sudo` or `wheel`.
const String sudoGroupMarker = 'sudo_group=yes';

/// Read in the order the original reads `check_user_in_sudo.sh`.
SshFailureReason? sudoFailureOf(String output, {required bool isRoot}) {
  if (!isRoot) {
    if (output.contains('sudo:') &&
        !output.contains('uname:') &&
        output.contains('not found')) {
      return SshFailureReason.sudoMissing;
    }
    if (!output.contains(sudoGroupMarker)) {
      return SshFailureReason.sudoRequired;
    }
  }
  if (output.contains("can't cd to") ||
      output.contains('Permission denied') ||
      output.contains('No such file or directory')) {
    return SshFailureReason.homeDirectoryUnreadable;
  }
  if (RegExp(r'\bsudoers\b').hasMatch(output) ||
      output.contains('is not allowed to') ||
      output.contains("can't do that")) {
    return SshFailureReason.sudoRequired;
  }
  if (output.contains('password is required') ||
      output.contains('authentication is required')) {
    return SshFailureReason.sudoPasswordRequired;
  }
  return null;
}

enum HostKind {
  packageManaged,

  /// Changed only by its owner through `nixos-rebuild`: no lock to wait for,
  /// and Docker is either declared or absent.
  nixos,
}

/// By name, not capability: the remedy, declaring Docker in
/// `configuration.nix`, is NixOS's alone.
const String hostKindCommand =
    "grep -Eqx 'ID=\"?nixos\"?' /etc/os-release 2>/dev/null "
    '&& echo host=nixos || echo host=packaged';

Future<HostKind> hostKindOf(SshSession session) async {
  final result = await session.run(hostKindCommand);
  return result.stdout.contains('host=nixos')
      ? HostKind.nixos
      : HostKind.packageManaged;
}

/// Nothing to install on NixOS, only whether the declared daemon answers.
Future<void> checkDeclaredDocker(SshSession session) async {
  final result = await session.run(
    'sudo -n docker info > /dev/null 2>&1 '
    '&& echo docker=up || echo docker=down',
  );
  if (!result.stdout.contains('docker=up')) {
    throw const ServerFailure(ServerFailureReason.dockerNotDeclared);
  }
}

/// Podman restarts `--restart always` containers after a reboot only through
/// `podman-restart.service`, which ships disabled.
const String podmanRestartCommand =
    'if sudo -n docker --version 2>/dev/null | grep -qi podman; then '
    'sudo -n systemctl enable podman-restart.service > /dev/null 2>&1; fi; true';

const String _packageManagerBusyMarker = 'SERVER_BUSY';
const String packageManagerFreeMarker = 'SERVER_FREE';

/// [busy]: `unattended-upgrades` holds the lock for minutes after a fresh
/// boot, and the original waits it out.
enum PackageManagerState { free, busy, unsupported }

/// Reads stdout only: sshd, PAM and the login shell write to stderr on a free
/// server. An answer without a marker is busy, never free.
PackageManagerState packageManagerStateOf(String stdout) {
  final lines = _linesOf(stdout);
  if (lines.contains('Packet manager not found')) {
    return PackageManagerState.unsupported;
  }
  return lines.contains(packageManagerFreeMarker) &&
          !lines.contains(_packageManagerBusyMarker)
      ? PackageManagerState.free
      : PackageManagerState.busy;
}

Set<String> _linesOf(String output) =>
    output.split('\n').map((line) => line.trim()).toSet();
