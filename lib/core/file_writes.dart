import 'dart:io';

/// Replaces [file] with [bytes] through a sibling only this process names, so a
/// reader never sees a torn file. On Windows the rename is retried briefly,
/// since it fails while another process renames onto the name or reads it.
void replaceFileSync(File file, List<int> bytes) {
  file.parent.createSync(recursive: true);
  final staged = File('${file.path}.$pid.part');
  try {
    staged.writeAsBytesSync(bytes, flush: true);
    for (var attempt = 1; ; attempt++) {
      try {
        staged.renameSync(file.path);
        return;
      } on FileSystemException {
        if (!Platform.isWindows || attempt == _renameAttempts) rethrow;
        sleep(_renamePause);
      }
    }
  } finally {
    if (staged.existsSync()) staged.deleteSync();
  }
}

/// Runs [body] holding a lock beside [file] that the window and the console
/// binary both take. The lock is advisory and, on POSIX, per process, so
/// writers inside one process still need their own queue.
Future<T> underFileLock<T>(File file, Future<T> Function() body) async {
  await file.parent.create(recursive: true);
  final lock = await File(_lockPathOf(file)).open(mode: FileMode.append);
  try {
    await lock.lock(FileLock.blockingExclusive, 0, 1);
    return await body();
  } finally {
    await lock.close();
  }
}

/// [underFileLock] for the synchronous settings document.
T underFileLockSync<T>(File file, T Function() body) {
  file.parent.createSync(recursive: true);
  final lock = File(_lockPathOf(file)).openSync(mode: FileMode.append);
  try {
    lock.lockSync(FileLock.blockingExclusive, 0, 1);
    return body();
  } finally {
    lock.closeSync();
  }
}

String _lockPathOf(File file) => '${file.path}.lock';

const int _renameAttempts = 5;
const Duration _renamePause = Duration(milliseconds: 20);
