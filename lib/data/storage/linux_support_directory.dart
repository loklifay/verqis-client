import 'dart:io';

import '../../core/file_paths.dart';

/// `APPLICATION_ID` of `linux/CMakeLists.txt`, from which GApplication names
/// the directory. The console binary has no GApplication. A test guards it.
const String linuxApplicationId = 'io.verqis.client';

/// The executable name `path_provider_linux` used before application ids.
const String linuxLegacyDirectoryName = 'verqis_client';

/// `getApplicationSupportDirectory()` without the plugin, created if missing:
/// the id under `$XDG_DATA_HOME`, else the legacy name if that one exists.
Directory linuxSupportDirectory([Map<String, String>? environment]) {
  final variables = environment ?? Platform.environment;
  final configured = variables['XDG_DATA_HOME'];
  final dataHome = configured != null && Directory(configured).isAbsolute
      ? configured
      : pathIn(pathIn(variables['HOME'] ?? '', '.local'), 'share');
  final directory = Directory(pathIn(dataHome, linuxApplicationId));
  if (directory.existsSync()) return directory;
  final legacy = Directory(pathIn(dataHome, linuxLegacyDirectoryName));
  if (legacy.existsSync()) return legacy;
  directory.createSync(recursive: true);
  return directory;
}
