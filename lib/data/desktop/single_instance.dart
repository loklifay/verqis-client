import 'dart:io';

import '../../core/logging/app_logger.dart';
import '../storage/secure_store.dart' show systemCodeOf;
import 'desktop_window.dart';

const AppLogger _logger = AppLogger('desktop');

sealed class InstanceClaim {
  const InstanceClaim();
}

final class InstanceLockHeld extends InstanceClaim {
  const InstanceLockHeld();
}

/// Another copy runs.
final class InstanceLockTaken extends InstanceClaim {
  const InstanceLockTaken();
}

/// The lock file did not open, so nothing says whether another copy runs.
final class InstanceLockUnavailable extends InstanceClaim {
  const InstanceLockUnavailable(this.code);

  /// As [systemCodeOf].
  final String? code;
}

/// Held by the one running copy: two would disagree about one tunnel.
final class SingleInstanceLock {
  SingleInstanceLock({String? name, this.directory})
    : name = name ?? defaultSingleInstanceLock;

  final String name;

  /// The system's temporary folder unless given.
  final Directory? directory;

  RandomAccessFile? _held;

  File get file => File(
    '${(directory ?? Directory.systemTemp).path}'
    '${Platform.pathSeparator}$name',
  );

  InstanceClaim claim() {
    if (_held != null) return const InstanceLockHeld();
    final RandomAccessFile handle;
    try {
      handle = file.openSync(mode: FileMode.append);
    } on FileSystemException catch (error) {
      _logger.error('The single-instance lock did not open', error);
      return InstanceLockUnavailable(systemCodeOf(error));
    }
    try {
      // An empty range locks nothing, so the lock names one byte.
      handle.lockSync(FileLock.exclusive, 0, 1);
      _held = handle;
      return const InstanceLockHeld();
    } on FileSystemException catch (error) {
      // Windows keeps the file busy while the handle stays open.
      handle.closeSync();
      if (!_heldElsewhere(error.osError)) {
        _logger.error('The single-instance lock was refused', error);
        return InstanceLockUnavailable(systemCodeOf(error));
      }
      _logger.debug('Another copy holds the lock: ${error.osError?.message}');
      return const InstanceLockTaken();
    }
  }

  /// Windows' `ERROR_LOCK_VIOLATION`, `EACCES` or `EAGAIN` from `fcntl`.
  static bool _heldElsewhere(OSError? error) => switch (error?.errorCode) {
    final int code when Platform.isWindows => code == 33,
    final int code when Platform.isMacOS => code == 13 || code == 35,
    final int code => code == 13 || code == 11,
    null => false,
  };

  /// The system also releases it when the process ends, however it ends.
  void release() {
    _held?.closeSync();
    _held = null;
  }
}

/// Includes the account: `/tmp` is shared on Linux and macOS, and two people on
/// one machine are two copies.
final String defaultSingleInstanceLock = 'verqis-client-${_account()}.lock';

String _account() {
  final named =
      Platform.environment['USERNAME'] ?? Platform.environment['USER'] ?? '';
  final plain = named.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '-');
  return plain.isEmpty ? 'shared' : plain;
}

final SingleInstanceLock applicationInstanceLock = SingleInstanceLock();

InstanceClaim claimSingleInstance() => applicationInstanceLock.claim();

/// Window to window, not through the service, which would be a bus across
/// accounts. Answers whether the running copy took it.
Future<bool> handOverToRunningCopy(DesktopWindow window, {String? link}) async {
  final taken = await window.forwardLaunch(link: link);
  if (!taken) _logger.info('No running copy took the launch');
  return taken;
}
