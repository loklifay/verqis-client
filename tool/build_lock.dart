// One native build at a time: `build_engines.dart`, `build_service.dart` and
// `xray_sources.dart` rewrite the same trees under `build/`.

import 'dart:io';

const String buildLockPath = 'build/native.lock';

/// Closing the handle releases the lock, so the builds hold it until they exit.
Future<RandomAccessFile> holdBuildLock({
  String path = buildLockPath,
  void Function(String line)? say,
}) async {
  final File file = File(path)..parent.createSync(recursive: true);
  final RandomAccessFile handle = await file.open(mode: FileMode.append);
  try {
    return await handle.lock(FileLock.exclusive);
  } on FileSystemException {
    (say ?? stdout.writeln)(
      'Waiting for another native build to release $path',
    );
    return handle.lock(FileLock.blockingExclusive);
  }
}
