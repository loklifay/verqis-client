import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../ssh/ssh_session.dart';

const AppLogger _logger = AppLogger('install');

const String _x86 = 'x86_64';
const String _arm64 = 'aarch64';
const String _arm32 = 'armv7l';

/// The machines, as `uname -m` names them, each script folder's image builds
/// on, base image and downloads included. On Docker Hub 2026-10-22 the
/// `amneziavpn` images, `atmoz/sftp` and `3proxy` exist for x86-64 alone.
const Map<String, Set<String>> imageMachines = <String, Set<String>>{
  'awg': {_x86, _arm64, _arm32},
  'awg_legacy': {_x86},
  'wireguard': {_x86, _arm64, _arm32},
  'xray': {_x86, _arm64, _arm32},
  'dns': {_x86, _arm64, _arm32},
  'sftp': {_x86},
  'socks5_proxy': {_x86},
  'mtproxy': {_x86},
  'tproxy': {_x86},
  'telemt': {_x86, _arm64},
  'website_tor': {_x86},
};

/// Folders whose image the original pulls and the port compiles on every
/// machine, with the client's patch to the engine.
const Set<String> sourceBuiltFolders = <String>{'awg'};

bool compilesOnServer(String folder) => sourceBuiltFolders.contains(folder);

/// Some kernels spell the 64-bit ARM `arm64`.
String _machineOf(String unameOutput) {
  final machine = unameOutput.trim();
  return machine == 'arm64' ? _arm64 : machine;
}

/// Before Docker: on another machine the build fails minutes later in Docker's
/// words. A machine this table does not name is left to the build to judge.
/// Answers the machine, empty when the server does not say.
Future<String> checkImageMachine(SshSession session, String folder) async {
  final machines = imageMachines[folder];
  if (machines == null) return '';
  final machine = _machineOf((await session.run('uname -m')).stdout);
  if (machine.isEmpty || machines.contains(machine)) return machine;
  if (!imageMachines.values.any((known) => known.contains(machine))) {
    return machine;
  }
  _logger.warning('The $folder image does not build on a $machine server');
  throw const ServerFailure(ServerFailureReason.imageArchitecture);
}
