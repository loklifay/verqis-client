import 'dart:io';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:win32_registry/win32_registry.dart';

import '../../core/logging/app_logger.dart';
import '../settings/preference_writes.dart';
import 'elevation.dart';
import 'registry.dart';

const AppLogger _logger = AppLogger('desktop');

/// Which installation's request was acted on. The setting itself is the
/// registry entry.
const String autostartSeedKey = 'desktop.autostartSeededFor';

/// The installer leaves its version and the moment it ran (empty when
/// unticked) and the account that asked, the only one the request is for.
const String _requestKeyPath = r'Software\Verqis\Client\Setup';
const String _requestValueName = 'AutostartRequestedBy';
const String _requesterValueName = 'AutostartRequestedFor';

const String trayArgument = '--tray';

/// From «Run» on the installer's last page, `=1` means autostart was ticked
/// and starts in the tray.
const String installerAutostartArgument = '--installer-autostart';

bool startsInTray(List<String> arguments) =>
    arguments.contains(trayArgument) ||
    arguments.contains('$installerAutostartArgument=1');

abstract interface class Autostart {
  bool get isEnabled;

  /// Meaningless while [isEnabled] is false.
  bool get startsMinimized;

  /// False where the entry could not be written.
  bool setEnabled({required bool enabled, bool minimized = true});
}

/// The `Run` value is the setting itself, no copy is kept in app storage.
final class WindowsAutostart implements Autostart {
  const WindowsAutostart();

  static const String _keyPath =
      r'Software\Microsoft\Windows\CurrentVersion\Run';

  /// Not the original client's `AmneziaVPN`: sharing one value, the last one
  /// switched on would decide silently which executable starts.
  static const String _valueName = 'VerqisClient';

  /// Where Task Manager and Settings keep their own switch over a `Run` value.
  static const String _approvalPath =
      r'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run';

  @override
  bool get isEnabled => _entry != null && startupApproved(_approval);

  /// Absent until somebody turned the entry off in the system once.
  Uint8List? get _approval => readRegistry(
    CURRENT_USER,
    _approvalPath,
    (key) => key.getBinary(_valueName),
    onFailure: (error) {
      _logger.debug('Could not read the startup approval: $error');
    },
  );

  @override
  bool get startsMinimized => _entry?.contains(trayArgument) ?? false;

  String? get _entry => readRegistry(
    CURRENT_USER,
    _keyPath,
    (key) => key.getString(_valueName),
    onFailure: (error) {
      _logger.warning('Could not read the autostart entry', error);
    },
  );

  @override
  bool setEnabled({required bool enabled, bool minimized = true}) {
    if (enabled && !startupApproved(_approval)) _approve();
    return writeRegistry(
      CURRENT_USER,
      _keyPath,
      (key) {
        if (enabled) {
          final command = '"${Platform.resolvedExecutable}"';
          key.setValue(
            _valueName,
            RegistryValue.string(
              minimized ? '$command $trayArgument' : command,
            ),
          );
        } else {
          key.removeValue(_valueName);
        }
      },
      onFailure: (error, stackTrace) => _logger.warning(
        'Could not change the autostart entry',
        error,
        stackTrace,
      ),
    );
  }

  /// The system's switch outranks the `Run` value, so it is cleared with it.
  static void _approve() => writeRegistry(
    CURRENT_USER,
    _approvalPath,
    (key) => key.removeValue(_valueName),
    onFailure: (error, stackTrace) => _logger.warning(
      'Could not clear the startup approval',
      error,
      stackTrace,
    ),
  );
}

/// The first byte is odd once the entry was turned off in Task Manager, the
/// rest is when.
bool startupApproved(Uint8List? approval) =>
    approval == null || approval.isEmpty || approval.first.isEven;

/// Account names compare case-insensitively, as Windows does.
bool autostartRequestIsNew({
  required String? request,
  required String? requester,
  required String account,
  required String? seeded,
}) =>
    request != null &&
    request.isNotEmpty &&
    request != seeded &&
    requester != null &&
    requester.isNotEmpty &&
    requester.toLowerCase() == account.toLowerCase();

/// A per-machine installer runs in session 0, where `HKCU` is nobody's, so it
/// leaves the request for this to act on once, only in the installed copy.
/// Never turns autostart off.
Future<void> applyInstallerAutostartRequest(
  SharedPreferencesWithCache preferences, {
  Autostart autostart = const WindowsAutostart(),
}) async {
  if (!Platform.isWindows ||
      !underProgramFiles(
        File(Platform.resolvedExecutable).parent.path,
        Platform.environment['ProgramFiles'],
      )) {
    return;
  }

  final request = _requestValue(_requestValueName);
  if (request == null ||
      !autostartRequestIsNew(
        request: request,
        requester: _requestValue(_requesterValueName),
        account: Platform.environment['USERNAME'] ?? '',
        seeded: preferences.getString(autostartSeedKey),
      )) {
    return;
  }
  await actOnAutostartRequest(request, preferences, autostart);
}

/// Written even over an entry already there, which may start a copy since
/// moved or deleted. Its choice of the tray is kept. Counted as done only once
/// the entry stands, so a refused write is tried again on the next launch.
Future<void> actOnAutostartRequest(
  String request,
  SharedPreferencesWithCache preferences,
  Autostart autostart,
) async {
  final minimized = !autostart.isEnabled || autostart.startsMinimized;
  if (!autostart.setEnabled(enabled: true, minimized: minimized)) return;
  await preferences.keepString(autostartSeedKey, request);
}

String? _requestValue(String name) => readRegistry(
  LOCAL_MACHINE,
  _requestKeyPath,
  (key) => key.getString(name),
  onFailure: (error) {
    _logger.debug(
      'No autostart request from an installation: ${error.message}',
    );
  },
);
