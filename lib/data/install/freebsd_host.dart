import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../config/awg_settings.dart';
import '../ssh/container_runtime.dart';
import '../ssh/script_registry.dart';
import '../ssh/ssh_session.dart';

const AppLogger _logger = AppLogger('install');

/// What `check_host.sh` saw before anything was installed.
typedef FreeBsdHostCheck = ({
  String release,
  String machine,
  bool appliance,
  bool ipfw,
  PfConfig pf,
  bool interfacePresent,
});

/// [ours] carries both `amnezia/*` anchors, [foreign] is anybody else's.
enum PfConfig { none, ours, foreign }

FreeBsdHostCheck freeBsdHostCheckOf(String stdout) {
  final values = <String, String>{
    for (final line in stdout.split('\n'))
      if (line.trim().split('=') case [final key, ...final rest])
        key: rest.join('='),
  };
  return (
    release: values['release'] ?? '',
    machine: values['machine'] ?? '',
    appliance: values['appliance'] == 'yes',
    ipfw: values['ipfw'] == 'on',
    // Never overwritten either way: the firewall step writes only a missing one.
    pf: switch (values['pf']) {
      'ours' => PfConfig.ours,
      'foreign' => PfConfig.foreign,
      _ => PfConfig.none,
    },
    interfacePresent: values['interface'] == 'present',
  );
}

/// An appliance first: pfSense and OPNsense rewrite `pf.conf` themselves, so
/// telling their owner to edit it would be wrong advice.
AppFailure? freeBsdHostFailure(FreeBsdHostCheck check) {
  if (check.appliance || check.ipfw) {
    return const ServerFailure(ServerFailureReason.firewallForeign);
  }
  if (check.pf == PfConfig.foreign) {
    return const ServerFailure(ServerFailureReason.pfConfigForeign);
  }
  if (check.interfacePresent) {
    return const ServerFailure(ServerFailureReason.tunnelInterfaceTaken);
  }
  return null;
}

AppFailure? freeBsdPackagesFailure(String output) {
  if (output.contains('No packages available to install')) {
    return const ServerFailure(ServerFailureReason.freeBsdPackagesMissing);
  }
  final lines = output.split('\n').map((line) => line.trim()).toSet();
  if (!lines.contains('tools=installed')) {
    return const ServerFailure(ServerFailureReason.freeBsdPackagesFailed);
  }
  if (!lines.contains('kmod=loaded')) {
    return const ServerFailure(ServerFailureReason.kernelModuleRefused);
  }
  return null;
}

Future<void> checkFreeBsdHost(
  SshSession session,
  ScriptRegistry scripts,
) async {
  final result = await session.runScript(
    await scripts.freeBsd(FreeBsdScript.checkHost),
  );
  final check = freeBsdHostCheckOf(result.stdout);
  _logger.info('FreeBSD ${check.release} on ${check.machine}');
  if (freeBsdHostFailure(check) case final AppFailure failure) throw failure;
}

/// Before a line is written: `if_amn` refuses the whole set, and the interface
/// would come down with it.
void requireFreeBsdObfuscation(Map<String, Object?> settings) {
  final problems = validateAwgSettings(settings, forFreeBsd: true);
  if (problems.containsValue(
    AwgSettingProblem.transportJunkTooLargeForFreeBsd,
  )) {
    throw const ServerFailure(ServerFailureReason.freeBsdTransportJunkTooLarge);
  }
}

/// Everything a FreeBSD host lacks is Docker. Called first by every action
/// that needs a container.
Future<void> requireDocker(SshSession session) async {
  if (await session.hostSystem() == HostSystem.freeBsd) {
    throw const ServerFailure(ServerFailureReason.needsDocker);
  }
}
