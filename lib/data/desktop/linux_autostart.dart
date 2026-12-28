import 'dart:io';

import '../../core/file_paths.dart';
import '../../core/logging/app_logger.dart';
import 'windows_autostart.dart';

const AppLogger _logger = AppLogger('desktop');

/// An XDG autostart entry is the setting itself, as the `Run` value is on
/// Windows. Its name follows the application ID of the GTK runner.
final class LinuxAutostart implements Autostart {
  LinuxAutostart({this.configHome, this.executable});

  /// Both read from the environment when null.
  final String? configHome;
  final String? executable;

  static const String _entryName = 'io.verqis.client.desktop';

  File get _entry {
    final home = Platform.environment['HOME'] ?? '';
    final config =
        configHome ??
        Platform.environment['XDG_CONFIG_HOME'] ??
        pathIn(home, '.config');
    return File(pathIn(pathIn(config, 'autostart'), _entryName));
  }

  /// A desktop that switched the entry off writes `Hidden=true` into it.
  @override
  bool get isEnabled {
    final lines = _lines;
    return lines != null && !lines.contains('Hidden=true');
  }

  @override
  bool get startsMinimized =>
      _lines?.any(
        (line) => line.startsWith('Exec=') && line.contains(trayArgument),
      ) ??
      false;

  List<String>? get _lines {
    try {
      return _entry.readAsLinesSync();
    } on PathNotFoundException {
      return null;
    } on FileSystemException catch (error) {
      _logger.warning('Could not read the autostart entry', error);
      return null;
    }
  }

  @override
  bool setEnabled({required bool enabled, bool minimized = true}) {
    final entry = _entry;
    try {
      if (!enabled) {
        if (entry.existsSync()) entry.deleteSync();
        return true;
      }
      final command = <String>[
        _quoted(executable ?? Platform.resolvedExecutable),
        if (minimized) trayArgument,
      ].join(' ');
      entry.parent.createSync(recursive: true);
      entry.writeAsStringSync(
        '[Desktop Entry]\n'
        'Type=Application\n'
        'Name=Verqis\n'
        'Exec=$command\n'
        'Icon=io.verqis.client\n'
        'Terminal=false\n'
        'X-GNOME-Autostart-enabled=true\n',
        flush: true,
      );
      return true;
    } on FileSystemException catch (error, stackTrace) {
      _logger.warning(
        'Could not change the autostart entry',
        error,
        stackTrace,
      );
      return false;
    }
  }
}

/// Quoted as the Desktop Entry specification asks of an `Exec` argument.
String _quoted(String argument) {
  final escaped = argument
      .replaceAll(r'\', r'\')
      .replaceAll('"', r'\"')
      .replaceAll(r'`', r'\`')
      .replaceAll(r'$', r'\$');
  return '"$escaped"';
}
