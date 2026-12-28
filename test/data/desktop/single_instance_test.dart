import 'dart:io';

import 'package:verqis_client/data/desktop/single_instance.dart';
import 'package:verqis_client/data/desktop/windows_autostart.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../app/desktop/fake_desktop.dart';

/// Read-only: writing either would change the machine running the tests.
void main() {
  test(
    'the first copy takes the lock and says so again without taking it twice',
    () {
      // The application's own name is held by any running copy.
      final lock = SingleInstanceLock(name: 'verqis-client-test-$pid.lock');
      addTearDown(() {
        lock.release();
        if (lock.file.existsSync()) lock.file.deleteSync();
      });

      expect(lock.claim(), isA<InstanceLockHeld>());
      expect(
        lock.claim(),
        isA<InstanceLockHeld>(),
        reason: 'the copy holding the lock is not its own second copy',
      );
      expect(lock.file.existsSync(), isTrue);
    },
    skip: !Platform.isWindows,
  );

  test('a second copy is told it is the second', () {
    final name = 'verqis-client-test-second-$pid.lock';
    final first = SingleInstanceLock(name: name);
    final second = SingleInstanceLock(name: name);
    addTearDown(() {
      first.release();
      second.release();
      if (first.file.existsSync()) first.file.deleteSync();
    });

    expect(first.claim(), isA<InstanceLockHeld>());
    expect(second.claim(), isA<InstanceLockTaken>());
    first.release();
    expect(
      second.claim(),
      isA<InstanceLockHeld>(),
      reason: 'the lock was given back',
    );
  }, skip: !Platform.isWindows);

  test('a lock file that does not open is not another copy', () {
    final missing = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'verqis-client-test-missing-$pid',
    );
    final lock = SingleInstanceLock(
      name: 'verqis-client-test.lock',
      directory: missing,
    );
    addTearDown(lock.release);

    expect(lock.claim(), isA<InstanceLockUnavailable>());
    expect(missing.existsSync(), isFalse);
  });

  test('a lock refused for another reason than a holder is not another '
      'copy', () {
    final lock = _RefusedLock(const OSError('Access is denied', 5));

    final claim = IOOverrides.runZoned(
      () => SingleInstanceLock(name: 'verqis-client-test-refused.lock').claim(),
      createFile: (path) => _RefusedLockFile(path, lock),
    );

    expect(
      claim,
      isA<InstanceLockUnavailable>().having(
        (claim) => claim.code,
        'code',
        'OS 5',
      ),
    );
    expect(lock.closed, isTrue);
  });

  test('the second copy hands its link to the running one', () async {
    final window = FakeDesktopWindow();
    addTearDown(window.dispose);

    await handOverToRunningCopy(window, link: 'vpn://AAAA');
    await handOverToRunningCopy(window);

    expect(window.forwarded, <String?>['vpn://AAAA', null]);
  });

  test('a launch nobody takes ends quietly', () async {
    final window = FakeDesktopWindow()..runningCopy = false;
    addTearDown(window.dispose);

    await expectLater(handOverToRunningCopy(window), completes);
  });

  // `/tmp` is shared between accounts, so the name carries the one that runs.
  test('the application lock carries the account', () {
    expect(
      defaultSingleInstanceLock,
      allOf(startsWith('verqis-client-'), endsWith('.lock')),
    );
    expect(defaultSingleInstanceLock, isNot('verqis-client-.lock'));
  });

  test('reading the autostart entry, there or not, does not throw and '
      'an absent one does not start minimized', () {
    const autostart = WindowsAutostart();

    final enabled = autostart.isEnabled;
    final minimized = autostart.startsMinimized;

    expect(
      enabled || !minimized,
      isTrue,
      reason: 'minimized without an entry is a contradiction',
    );
  }, skip: !Platform.isWindows);
}

/// Opens, and refuses the lock with [_RefusedLock.error].
final class _RefusedLockFile implements File {
  _RefusedLockFile(this.path, this._lock);

  @override
  final String path;

  final _RefusedLock _lock;

  @override
  RandomAccessFile openSync({FileMode mode = FileMode.read}) => _lock;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _RefusedLock implements RandomAccessFile {
  _RefusedLock(this.error);

  final OSError error;
  bool closed = false;

  @override
  void lockSync([
    FileLock mode = FileLock.exclusive,
    int start = 0,
    int end = -1,
  ]) => throw FileSystemException('lock failed', 'lock', error);

  @override
  void closeSync() => closed = true;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
