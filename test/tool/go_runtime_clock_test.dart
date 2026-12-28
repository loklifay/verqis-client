import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/go_runtime_clock.dart';

const String _arm = '''
#define CLOCK_REALTIME	0
#define CLOCK_MONOTONIC	1

TEXT runtime·nanotime1(SB),NOSPLIT,\$12-8
	MOVW	\$CLOCK_MONOTONIC, R0
	MOVW	\$spec-12(SP), R1	// timespec
''';

const String _arm64 = '''
#define CLOCK_REALTIME 0
#define CLOCK_MONOTONIC 1

	MOVW	\$CLOCK_MONOTONIC, R0
	MOVD	runtime·vdsoClockgettimeSym(SB), R2
''';

const String _amd64Time = '''
	MOVL	\$0, DI // CLOCK_REALTIME
	CALL	AX

	MOVL	\$1, DI // CLOCK_MONOTONIC
	LEAQ	0(SP), SI

fallback:
	MOVL	\$1, DI // CLOCK_MONOTONIC
	MOVQ	\$SYS_clock_gettime, AX
''';

ClockSource _source(String architecture, String name) =>
    (clockSources[architecture] ?? const <ClockSource>[]).singleWhere(
      (source) => source.path.endsWith(name),
    );

void main() {
  group('the runtime clock', () {
    test('defines and loads the boottime clock on arm', () {
      final String patched = boottimeSource(
        _arm,
        _source('arm', 'sys_linux_arm.s'),
      );

      expect(patched, contains('#define CLOCK_BOOTTIME 7'));
      expect(patched, contains(r'MOVW	$CLOCK_BOOTTIME, R0'));
      expect(patched, isNot(contains('CLOCK_MONOTONIC')));
      expect(patched, contains('#define CLOCK_REALTIME	0'));
    });

    test('defines and loads the boottime clock on arm64', () {
      final String patched = boottimeSource(
        _arm64,
        _source('arm64', 'sys_linux_arm64.s'),
      );

      expect(patched, contains('#define CLOCK_BOOTTIME 7'));
      expect(patched, contains(r'MOVW	$CLOCK_BOOTTIME, R0'));
      expect(patched, isNot(contains('CLOCK_MONOTONIC')));
    });

    test('refuses a runtime that loads the clock twice', () {
      final String twice = '$_arm64\tMOVW\t\$CLOCK_MONOTONIC, R0\n';

      expect(
        () => boottimeSource(twice, _source('arm64', 'sys_linux_arm64.s')),
        throwsFormatException,
      );
    });

    test('refuses a runtime that no longer defines the clock', () {
      final String moved = _arm64.replaceFirst('#define CLOCK_MONOTONIC 1', '');

      expect(
        () => boottimeSource(moved, _source('arm64', 'sys_linux_arm64.s')),
        throwsFormatException,
      );
    });
  });

  /// amd64 answers `time.Now` in assembly of its own, beside `nanotime1`: a
  /// runtime patched in one of the two would mix clocks.
  group('the runtime clock on amd64', () {
    test('loads the boottime literal wherever the monotonic one was', () {
      final String patched = boottimeSource(
        _amd64Time,
        _source('amd64', 'time_linux_amd64.s'),
      );

      expect(
        RegExp(r'MOVL	\$7, DI // CLOCK_BOOTTIME').allMatches(patched),
        hasLength(2),
      );
      expect(patched, contains(r'MOVL	$0, DI // CLOCK_REALTIME'));
      expect(patched, isNot(contains('CLOCK_MONOTONIC')));
    });

    test('covers both the timer clock and the fast time.now', () {
      expect(clockSources['amd64']?.map((source) => source.path), [
        'src/runtime/sys_linux_amd64.s',
        'src/runtime/time_linux_amd64.s',
      ]);
    });

    test('refuses a runtime that loads the clock fewer times', () {
      final String once = _amd64Time.replaceFirst(
        '\tMOVL\t\$1, DI // CLOCK_MONOTONIC\n\tMOVQ',
        '\tMOVQ',
      );

      expect(
        () => boottimeSource(once, _source('amd64', 'time_linux_amd64.s')),
        throwsFormatException,
      );
    });
  });

  group('the build flags', () {
    final File overlay = File('build/engines/runtime-clock/overlay.json');

    test('carry the overlay alone when the caller set none', () {
      expect(
        withClockOverlay(null, overlay),
        '-overlay=${overlay.absolute.path.replaceAll(r'\', '/')}',
      );
    });

    test('keep the flags the caller set', () {
      expect(
        withClockOverlay(' -mod=mod ', overlay),
        startsWith('-mod=mod -overlay='),
      );
    });
  });
}
