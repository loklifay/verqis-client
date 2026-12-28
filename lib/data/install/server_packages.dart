import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../ssh/host_checks.dart';
import '../ssh/script_registry.dart';
import '../ssh/ssh_session.dart';
import 'host_tuning.dart';

const AppLogger _logger = AppLogger('install');

/// [unknown]: nothing on the machine says, as in a container that shares its
/// kernel or after a FreeBSD `pkg upgrade`.
enum RebootNeed { required, notRequired, unknown }

const String packagesUpdatedMarker = 'PACKAGES_UPDATED';
const String _rebootPrefix = 'REBOOT_REQUIRED=';
const int _loggedTail = 40;

/// Refused while the package manager is held and on NixOS. The tuning hook is
/// rewritten afterwards, as a new kernel is when its CVE rule matters.
Future<RebootNeed> updateServerPackages(
  SshSession session, {
  ScriptRegistry scripts = const ScriptRegistry(),
  void Function(String chunk)? onOutput,
}) async {
  if (await hostKindOf(session) == HostKind.nixos) {
    throw const ServerFailure(ServerFailureReason.packagesDeclared);
  }
  if (await checkPackageManager(session, scripts) == PackageManagerState.busy) {
    throw const SshFailure(SshFailureReason.packageManagerBusy);
  }

  final result = await session.runScript(
    await scripts.shared(SharedScript.updateServerPackages),
    onOutput: onOutput,
  );
  final lines = result.stdout.split('\n').map((line) => line.trim()).toList();
  if (!lines.contains(packagesUpdatedMarker)) {
    if (lines.contains('Packet manager not found')) {
      throw const ServerFailure(ServerFailureReason.unsupportedDistribution);
    }
    final output = result.output.trimRight().split('\n');
    final tail = output.length > _loggedTail
        ? output.sublist(output.length - _loggedTail)
        : output;
    _logger.warning(
      'The package update failed (${result.exitCode}):\n${tail.join('\n')}',
    );
    throw const ServerFailure(ServerFailureReason.packagesUpdateFailed);
  }

  await refreshHostTuning(session);
  return rebootNeedOf(result.stdout);
}

RebootNeed rebootNeedOf(String stdout) {
  for (final line in stdout.split('\n')) {
    final trimmed = line.trim();
    if (!trimmed.startsWith(_rebootPrefix)) continue;
    return switch (trimmed.substring(_rebootPrefix.length)) {
      'yes' => RebootNeed.required,
      'no' => RebootNeed.notRequired,
      _ => RebootNeed.unknown,
    };
  }
  return RebootNeed.unknown;
}
