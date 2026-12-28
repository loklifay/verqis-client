import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:meta/meta.dart';
import 'package:win32/win32.dart';
import 'package:win32_registry/win32_registry.dart';

import '../../core/logging/app_logger.dart';
import '../desktop/registry.dart';
import '../platform/channel_missing.dart';
import '../platform/linux_applications.dart';
import '../platform/pigeon/system.g.dart';
import 'program_path.dart';

const AppLogger _logger = AppLogger('browsers');

/// The apps that open web links, named as [InstalledApp.packageName] names
/// them: a package on Android, an executable's path on a desktop.
@immutable
final class Browsers {
  factory Browsers(Iterable<String> apps) =>
      Browsers._({for (final app in apps) programKey(app)});

  const Browsers._(this._apps);

  static const Browsers none = Browsers._(<String>{});

  final Set<String> _apps;

  bool contains(String app) => _apps.contains(programKey(app));
}

/// Null where the system would not say, told apart from a device with none.
abstract interface class BrowserCatalog {
  Future<Browsers?> browsers();
}

final class NoBrowserCatalog implements BrowserCatalog {
  const NoBrowserCatalog();

  @override
  Future<Browsers> browsers() async => Browsers.none;
}

/// Whoever takes an `http` or `https` link that names no site of its own.
final class AndroidBrowserCatalog implements BrowserCatalog {
  AndroidBrowserCatalog({SystemHostApi? api}) : _api = api ?? SystemHostApi();

  final SystemHostApi _api;

  @override
  Future<Browsers?> browsers() async {
    try {
      return Browsers(await _api.browserPackages());
    } on PlatformException catch (error, stackTrace) {
      _logger.warning(
        isChannelMissing(error)
            ? 'System channel is missing'
            : 'Browsers are unknown',
        error,
        stackTrace,
      );
      return null;
    }
  }
}

/// What the default apps settings list as browsers, machine-wide and for this
/// user.
final class WindowsBrowserCatalog implements BrowserCatalog {
  const WindowsBrowserCatalog();

  @override
  Future<Browsers> browsers() async {
    final (:commands, :failures) = await Isolate.run(_registeredCommands);
    for (final failure in failures) {
      _logger.debug('A browser was not read: $failure');
    }
    return Browsers([
      for (final command in commands) ?programOfCommand(command),
    ]);
  }
}

const String _startMenuInternet = r'SOFTWARE\Clients\StartMenuInternet';

/// Failures come back as text: a log written in this isolate goes nowhere.
({List<String> commands, List<String> failures}) _registeredCommands() {
  final commands = <String>[];
  final failures = <String>[];
  for (final root in [LOCAL_MACHINE, CURRENT_USER]) {
    readRegistry(root, _startMenuInternet, (clients) {
      for (final client in clients.keys) {
        try {
          final command = clients.getString(
            '',
            path: '$client\\shell\\open\\command',
            expandPaths: true,
          );
          if (command != null) commands.add(command);
        } on WindowsException catch (error) {
          failures.add(error.message);
        }
      }
      return null;
    }, onFailure: (error) => failures.add(error.message));
  }
  return (commands: commands, failures: failures);
}

/// The executable a `shell\open\command` starts, quoted or not.
@visibleForTesting
String? programOfCommand(String command) {
  final line = command.trim();
  if (line.startsWith('"')) {
    final end = line.indexOf('"', 1);
    return end > 1 ? line.substring(1, end) : null;
  }
  final exe = line.toLowerCase().indexOf('.exe');
  if (exe > 0) return line.substring(0, exe + 4);
  return line.isEmpty ? null : line.split(' ').first;
}

/// The menu's programs whose entry takes `x-scheme-handler/http`.
final class LinuxBrowserCatalog implements BrowserCatalog {
  LinuxBrowserCatalog({XdgDirectories? directories})
    : _directories = directories ?? XdgDirectories.of(Platform.environment);

  final XdgDirectories _directories;

  @override
  Future<Browsers?> browsers() async {
    final directories = _directories;
    try {
      final browsers = await Isolate.run(
        () => [
          for (final app in readApplications(directories))
            if (app.browser) app.executable,
        ],
      );
      return Browsers(browsers);
    } on FileSystemException catch (error, stackTrace) {
      _logger.warning('Browsers are unknown', error, stackTrace);
      return null;
    }
  }
}
