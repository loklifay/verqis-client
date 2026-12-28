import 'dart:io';

/// A literal `\` before an interpolation would escape it, not separate.
String pathIn(String directory, String name) =>
    '$directory${Platform.pathSeparator}$name';

File besideExecutable(String name) =>
    File(pathIn(File(Platform.resolvedExecutable).parent.path, name));

/// Beside the executable, or one level up for the console binary in `bin`.
File inApplicationFolder(String name) {
  final beside = besideExecutable(name);
  if (beside.existsSync()) return beside;
  final folder = File(Platform.resolvedExecutable).parent.parent.path;
  return File(pathIn(folder, name));
}
