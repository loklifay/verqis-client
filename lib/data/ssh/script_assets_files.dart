import 'dart:io';

import '../../core/file_paths.dart';

/// `data/flutter_assets` beside the executable, a level up for the console
/// binary in `bin`, or the package root in a checkout.
Future<String> loadScriptAsset(String key) async {
  for (final directory in _roots) {
    final file = File(pathIn(directory, key));
    if (file.existsSync()) return file.readAsString();
  }
  throw PathNotFoundException(key, const OSError('No such asset'));
}

Iterable<String> get _roots sync* {
  final executable = File(Platform.resolvedExecutable).parent;
  for (final folder in [executable, executable.parent]) {
    yield pathIn(pathIn(folder.path, 'data'), 'flutter_assets');
  }
  yield Directory.current.path;
}
