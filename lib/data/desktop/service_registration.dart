import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart';
import 'package:win32/win32.dart';

import '../../core/logging/app_logger.dart';

const AppLogger _logger = AppLogger('service');

/// The same string `winsvc.ManagerName` registers.
const String _windowsServiceName = 'VerqisService';

/// Why the service stopped while starting: the code it reports to the SCM,
/// `winsvc.Exit*` in the service.
enum ServiceStartRefusal {
  /// Another copy holds the pipe, usually `verqis-service run`.
  pipeUnavailable(1),
  startFailed(2),

  /// The directory is open to accounts below administrators.
  folderExposed(3);

  const ServiceStartRefusal(this.code);

  final int code;

  static ServiceStartRefusal? fromCode(int code) {
    for (final refusal in values) {
      if (refusal.code == code) return refusal;
    }
    return null;
  }
}

final class ServiceRegistered {
  const ServiceRegistered([this.refusal]);

  /// Null unless the service stopped with a code of its own.
  final ServiceStartRefusal? refusal;
}

/// Null when the service is not registered.
typedef ServiceRegistrationProbe = Future<ServiceRegistered?> Function();

/// The unit the Linux packages install, wherever the distribution keeps units.
const List<String> _linuxUnitPaths = <String>[
  '/usr/lib/systemd/system/verqis-service.service',
  '/lib/systemd/system/verqis-service.service',
  '/etc/systemd/system/verqis-service.service',
];

/// What `verqis-service install` writes for every other init, as
/// `initsys_linux.go` lays it out.
const List<String> _linuxInitPaths = <String>[
  '/etc/init.d/verqis-service',
  '/etc/sv/verqis-service/run',
  '/etc/runit/sv/verqis-service/run',
  '/etc/s6/adminsv/verqis-service/run',
  '/etc/dinit.d/verqis-service',
  '/etc/rc.d/rc.verqis-service',
];

/// Asked of the SCM or of the init's own files, not the socket, to tell
/// never-installed from stopped. Not via `sc.exe`, which a bare name may
/// resolve outside System32.
Future<ServiceRegistered?> serviceIsRegistered() async {
  if (Platform.isLinux) {
    return await linuxServiceRegistered('/') ? const ServiceRegistered() : null;
  }
  if (!Platform.isWindows) return null;
  final (registered, warning) = await Isolate.run(_askScm);
  if (warning != null) _logger.warning(warning);
  return registered;
}

/// The packages ship the unit everywhere, so without systemd running it says
/// nothing about registration. [root] is a test's own directory.
@visibleForTesting
Future<bool> linuxServiceRegistered(String root) async {
  final systemd = await Directory('$root/run/systemd/system').exists();
  for (final path in systemd ? _linuxUnitPaths : _linuxInitPaths) {
    if (await File('$root$path').exists()) return true;
  }
  return false;
}

/// Off the UI isolate: each call is a round trip to services.exe, which a busy
/// machine answers slowly. The warning is logged by the caller, where the
/// logging seam lives.
(ServiceRegistered?, String?) _askScm() {
  final manager = OpenSCManager(null, null, SC_MANAGER_CONNECT);
  if (!manager.value.isValid) {
    return (null, 'The SCM could not be asked: ${manager.error}');
  }
  final name = _windowsServiceName.toNativeUtf16();
  final status = calloc<SERVICE_STATUS>();
  try {
    final service = OpenService(
      manager.value,
      PCWSTR(name),
      SERVICE_QUERY_STATUS,
    );
    if (!service.value.isValid) {
      if (service.error != _serviceDoesNotExist) {
        return (null, 'The SCM would not name the service: ${service.error}');
      }
      return (null, null);
    }
    try {
      final queried = QueryServiceStatus(service.value, status);
      if (!queried.value) {
        return (
          const ServiceRegistered(),
          'The SCM would not say how the service is: ${queried.error}',
        );
      }
      final stoppedWithItsOwnCode =
          status.ref.dwCurrentState == SERVICE_STOPPED &&
          status.ref.dwWin32ExitCode == ERROR_SERVICE_SPECIFIC_ERROR;
      return (
        ServiceRegistered(
          stoppedWithItsOwnCode
              ? ServiceStartRefusal.fromCode(
                  status.ref.dwServiceSpecificExitCode,
                )
              : null,
        ),
        null,
      );
    } finally {
      CloseServiceHandle(service.value);
    }
  } finally {
    calloc
      ..free(status)
      ..free(name);
    CloseServiceHandle(manager.value);
  }
}

const int _serviceDoesNotExist = 1060;
