import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:meta/meta.dart';
import 'package:win32/win32.dart';

import '../../core/logging/app_logger.dart';
import '../../core/poll.dart';
import '../../core/file_paths.dart';

const AppLogger _logger = AppLogger('elevation');

/// Keeps the process handle open for the exit code, not in `win32` 6.4.
const int _seeMaskNoCloseProcess = 0x00000040;
const int _seErrAccessDenied = 5;

enum ElevationOutcome {
  succeeded,

  /// Which step failed is in the service log.
  refused,

  declined,

  missing,

  /// The helper's folder is writable by this account, so the prompt would
  /// elevate whatever file is there by then.
  exposed,

  /// Still running, e.g. behind an open UAC prompt, not a failure.
  pending,

  failed,
}

/// [arguments] as one command line that `CommandLineToArgvW` splits back into
/// the same list.
String windowsCommandLine(List<String> arguments) =>
    arguments.map(_quoted).join(' ');

String _quoted(String argument) {
  if (argument.isNotEmpty && !argument.contains(RegExp(r'[\s"]'))) {
    return argument;
  }
  final quoted = StringBuffer('"');
  var backslashes = 0;
  for (final char in argument.split('')) {
    if (char == r'\') {
      backslashes += 1;
      continue;
    }
    quoted.write(r'\' * (char == '"' ? backslashes * 2 + 1 : backslashes));
    quoted.write(char);
    backslashes = 0;
  }
  quoted
    ..write(r'\' * (backslashes * 2))
    ..write('"');
  return quoted.toString();
}

/// Runs a mode of the service executable behind a UAC or polkit prompt.
abstract interface class Elevator {
  /// [acceptExposure]: the person agreed to [ElevationOutcome.exposed].
  /// [untilEnded]: the caller holds its control however long the prompt or
  /// the helper takes, so the answer is never [ElevationOutcome.pending].
  Future<ElevationOutcome> run(
    List<String> arguments, {
    bool acceptExposure = false,
    bool untilEnded = false,
  });
}

final class WindowsElevator implements Elevator {
  const WindowsElevator({
    this.patience = const Duration(seconds: 60),
    this.step = const Duration(milliseconds: 100),
  });

  /// Covers the UAC prompt, so it is measured in a person's reading time.
  final Duration patience;

  final Duration step;

  static const String executableName = 'verqis-service.exe';

  static File get executable => besideExecutable(executableName);

  @override
  Future<ElevationOutcome> run(
    List<String> arguments, {
    bool acceptExposure = false,
    bool untilEnded = false,
  }) async {
    final service = executable;
    if (!service.existsSync()) {
      _logger.error('The service executable is missing from the bundle');
      return ElevationOutcome.missing;
    }
    if (!acceptExposure && await windowsExposed(service.parent)) {
      _logger.warning('The service sits in a folder this account may write to');
      return ElevationOutcome.exposed;
    }

    final started = _elevate(service.path, windowsCommandLine(arguments));
    final process = started.process;
    if (process == null) return started.outcome;
    try {
      return await _finished(process, untilEnded: untilEnded);
    } finally {
      CloseHandle(process);
    }
  }

  ({ElevationOutcome outcome, HANDLE? process}) _elevate(
    String executablePath,
    String arguments,
  ) => using((arena) {
    final information = arena<SHELLEXECUTEINFO>();
    information.ref
      ..cbSize = sizeOf<SHELLEXECUTEINFO>()
      ..fMask = _seeMaskNoCloseProcess
      ..lpVerb = arena.pwstr('runas')
      ..lpFile = arena.pwstr(executablePath)
      ..lpParameters = arena.pwstr(arguments)
      ..nShow = SW_HIDE;

    final result = ShellExecuteEx(information);
    if (result.value) {
      return (
        outcome: ElevationOutcome.succeeded,
        process: information.ref.hProcess,
      );
    }
    // Declined also gives SE_ERR_ACCESSDENIED, only the last error tells apart.
    if (information.ref.hInstApp.address == _seErrAccessDenied &&
        result.error != ERROR_ACCESS_DENIED) {
      return (outcome: ElevationOutcome.declined, process: null);
    }
    _logger.error(
      'Elevation failed with ${information.ref.hInstApp.address}, '
      'last error ${result.error}',
    );
    return (outcome: ElevationOutcome.failed, process: null);
  });

  Future<ElevationOutcome> _finished(
    HANDLE process, {
    required bool untilEnded,
  }) async {
    bool exited() => WaitForSingleObject(process, 0).value == WAIT_OBJECT_0;
    if (untilEnded) {
      while (!exited()) {
        await Future<void>.delayed(step);
      }
      return _reported(process);
    }
    final ended = await pollUntil(patience, step, exited);
    if (!ended) {
      _logger.debug(
        'The elevated helper has not finished; not waiting further',
      );
      return ElevationOutcome.pending;
    }
    return _reported(process);
  }

  ElevationOutcome _reported(HANDLE process) => using((arena) {
    final code = arena<Uint32>();
    if (!GetExitCodeProcess(process, code).value) {
      _logger.error('The elevated helper reported no exit code');
      return ElevationOutcome.failed;
    }
    if (code.value == 0) return ElevationOutcome.succeeded;
    _logger.warning('The elevated helper exited with ${code.value}');
    return ElevationOutcome.refused;
  });
}

/// `pkexec` waits for the person, so there is no pending outcome here.
final class PolkitElevator implements Elevator {
  const PolkitElevator();

  static const String executableName = 'verqis-service';

  /// What `pkexec` answers for a dismissed prompt and for a refusal.
  static const int _dismissed = 126;
  static const int _notAuthorized = 127;

  @override
  Future<ElevationOutcome> run(
    List<String> arguments, {
    bool acceptExposure = false,
    bool untilEnded = false,
  }) async {
    final service = besideExecutable(executableName);
    if (!service.existsSync()) {
      _logger.error('The service executable is missing from the bundle');
      return ElevationOutcome.missing;
    }
    if (!acceptExposure && await _replaceable(service.parent)) {
      _logger.warning('The service sits in a folder this account may write to');
      return ElevationOutcome.exposed;
    }
    final ProcessResult result;
    try {
      result = await Process.run('pkexec', [service.path, ...arguments]);
    } on ProcessException catch (error) {
      _logger.error('pkexec could not be started', error);
      return ElevationOutcome.failed;
    }
    switch (result.exitCode) {
      case 0:
        return ElevationOutcome.succeeded;
      case _dismissed:
        return ElevationOutcome.declined;
      case _notAuthorized:
        _logger.warning('polkit did not authorize the service helper');
        return ElevationOutcome.refused;
      case final int code:
        _logger.warning('The elevated helper exited with $code');
        return ElevationOutcome.refused;
    }
  }
}

/// An elevated window writes wherever an administrator may, so its probe would
/// call every folder open, so only a folder under Program Files counts as
/// closed to other accounts.
@visibleForTesting
Future<bool> windowsExposed(Directory directory) async {
  if (!_processElevated()) return _replaceable(directory);
  return !underProgramFiles(
    directory.absolute.path,
    Platform.environment['ProgramFiles'],
  );
}

bool underProgramFiles(String folder, String? programs) =>
    programs != null &&
    '${folder.toLowerCase()}\\'.startsWith('${programs.toLowerCase()}\\');

bool _processElevated() {
  final token = calloc<Pointer>();
  final elevation = calloc<TOKEN_ELEVATION>();
  final length = calloc<Uint32>();
  try {
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, token).value) {
      return false;
    }
    final handle = HANDLE(token.value);
    try {
      return GetTokenInformation(
            handle,
            TokenElevation,
            elevation,
            sizeOf<TOKEN_ELEVATION>(),
            length,
          ).value &&
          elevation.ref.TokenIsElevated != 0;
    } finally {
      CloseHandle(handle);
    }
  } finally {
    calloc
      ..free(length)
      ..free(elevation)
      ..free(token);
  }
}

/// Whether this account can put a file where the helper is, which the prompt
/// would raise to the system account. Asked by writing, not via permissions.
Future<bool> _replaceable(Directory directory) async {
  final probe = File(pathIn(directory.path, '.verqis-write-probe'));
  try {
    await probe.writeAsString('', flush: true);
    return true;
  } on FileSystemException {
    return false;
  } finally {
    try {
      if (probe.existsSync()) await probe.delete();
    } on FileSystemException catch (error) {
      _logger.warning('The probe file stayed behind', error);
    }
  }
}
