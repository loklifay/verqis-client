import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/release_lanes.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('release_lanes'));

  tearDown(() => root.deleteSync(recursive: true));

  /// A program that prints [lines], then waits [seconds], then exits [code].
  String program(List<String> lines, {int seconds = 0, int code = 0}) {
    final File script = File('${root.path}/step_${lines.join('_')}.dart')
      ..writeAsStringSync('''
import 'dart:async';
import 'dart:io';

Future<void> main() async {
  ${lines.map((line) => "print('$line');").join('\n  ')}
  await Future<void>.delayed(const Duration(seconds: $seconds));
  exit($code);
}
''');
    return script.path;
  }

  // Under `flutter test` the resolved executable is the tester, not dart.
  Future<void> step(Lane lane, String path) =>
      lane.run('dart', <String>[path], runInShell: true);

  group('lines', () {
    const Duration idle = Duration(milliseconds: 50);

    Future<List<String>> read(List<(String, Duration)> chunks) async {
      final StreamController<String> text = StreamController<String>();
      final List<String> lines = <String>[];
      final Future<void> done = readLines(text.stream, lines.add, idle: idle);
      for (final (chunk, pause) in chunks) {
        text.add(chunk);
        await Future<void>.delayed(pause);
      }
      await text.close();
      await done;
      return lines;
    }

    test('a status left without a newline comes out on its own', () async {
      expect(
        await read(<(String, Duration)>[
          ('Running build hooks...', idle * 3),
          ('Running build hooks...', idle * 3),
          ('→ done\n', Duration.zero),
        ]),
        <String>['Running build hooks...', 'Running build hooks...', '→ done'],
      );
    });

    test('a status written twice with nothing between is said once', () async {
      expect(
        await read(<(String, Duration)>[
          ('Running build hooks...Running build hooks...', idle * 3),
          ('Waiting... done\n', Duration.zero),
        ]),
        <String>['Running build hooks...', 'Waiting... done'],
      );
    });

    test('a line written in pieces is one line', () async {
      expect(
        await read(<(String, Duration)>[
          ('03:12 +46', Duration.zero),
          ('90: a test\r\nnext', Duration.zero),
        ]),
        <String>['03:12 +4690: a test', 'next'],
      );
    });
  });

  test('a phase marks its start, its output and its end', () async {
    final List<String> written = <String>[];
    final Lane lane = Lane('host', write: written.add, marks: true);

    await lane.phase(
      'android.apk',
      () => step(lane, program(<String>['built'])),
    );

    expect(written.first, '::phase start android.apk');
    expect(written, contains('::out android.apk built'));
    expect(written.last, '::phase end android.apk ok');
  });

  test('without marks a line names its lane only beside another', () {
    final List<String> written = <String>[];
    Lane('gate', write: written.add, marks: false).say('analyzing');
    Lane(
      'host',
      write: written.add,
      marks: false,
      prefixed: false,
    ).say('built');
    expect(written, <String>['gate │ analyzing', 'built']);
  });

  test('a failed step fails its phase and says which step it was', () async {
    final List<String> written = <String>[];
    final Lane lane = Lane('host', write: written.add, marks: true);
    final String failing = program(<String>['broken'], code: 3);

    await expectLater(
      lane.phase('windows.cli', () => step(lane, failing)),
      throwsA(
        isA<LaneFailure>().having(
          (failure) => failure.message,
          'message',
          contains('exited with 3'),
        ),
      ),
    );
    expect(written.last, '::phase end windows.cli fail');
  });

  test('a stopped lane kills its step and starts no other', () async {
    final List<String> written = <String>[];
    final Lane lane = Lane('linux', write: written.add, marks: true);
    final String slow = program(<String>['waiting'], seconds: 60);
    final Stopwatch watch = Stopwatch()..start();

    await expectLater(
      lane.phase(
        'linux.packages',
        () => lane.run(
          'dart',
          <String>[slow],
          runInShell: true,
          onLine: (line) {
            if (line == 'waiting') unawaited(lane.stop());
          },
        ),
      ),
      throwsA(isA<LaneStopped>()),
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 30)));
    expect(written.last, '::phase end linux.packages stopped');
    await expectLater(
      lane.phase('linux.image', () async {}),
      throwsA(isA<LaneStopped>()),
    );
  });

  test('a lane stopped while its step starts kills it all the same', () async {
    final File reached = File('${root.path}/reached');
    final File script = File('${root.path}/late.dart')
      ..writeAsStringSync('''
import 'dart:io';

Future<void> main(List<String> arguments) async {
  await Future<void>.delayed(const Duration(seconds: 5));
  File(arguments.single).createSync();
}
''');
    final Lane lane = Lane('linux', write: (_) {}, marks: true);

    final Future<void> running = lane.run('dart', <String>[
      script.path,
      reached.path,
    ], runInShell: true);
    final Future<void> stopped = expectLater(
      running,
      throwsA(
        isA<LaneStopped>().having(
          (LaneStopped stop) => stop.exitCode,
          'exitCode',
          allOf(isNotNull, isNot(0)),
        ),
      ),
    );
    await lane.stop();
    await stopped;

    expect(reached.existsSync(), isFalse);
  });

  test('a second stop waits for what the first one is cleaning up', () async {
    final Lane lane = Lane('linux', write: (_) {}, marks: true);
    var cleaned = 0;
    lane.onStop(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      cleaned++;
    });

    unawaited(lane.stop());
    await lane.stop();

    expect(cleaned, 1);
  });

  test('a descendant holding the output does not hold its step', () async {
    final File script = File('${root.path}/parent.dart')
      ..writeAsStringSync('''
import 'dart:io';

Future<void> main(List<String> arguments) async {
  if (arguments.isNotEmpty) {
    sleep(const Duration(minutes: 1));
    return;
  }
  final child = await Process.start(
    Platform.resolvedExecutable,
    <String>[Platform.script.toFilePath(), 'hold'],
    mode: ProcessStartMode.inheritStdio,
  );
  print(child.pid);
  stdout.write('unfinished');
  await stdout.flush();
  exit(3);
}
''');
    final List<String> lines = <String>[];
    final Process process = await Process.start('dart', <String>[
      script.path,
    ], runInShell: true);

    final int code = await exitAfterLines(
      process,
      lines.add,
      grace: const Duration(milliseconds: 100),
    ).timeout(const Duration(seconds: 30));

    expect(code, 3);
    expect(lines, <Object>[matches(r'^\d+$'), 'unfinished']);
    expect(Process.killPid(int.parse(lines.first)), isTrue);
  });

  test(
    'the gate failing stops the builds, a build failing leaves the gate',
    () async {
      final String failing = program(<String>['broken'], code: 1);
      final String slow = program(<String>['waiting'], seconds: 60);
      final File hostFailed = File('${root.path}/host_failed');
      final File lingering = File('${root.path}/lingering.dart')
        ..writeAsStringSync('''
import 'dart:io';

Future<void> main(List<String> arguments) async {
  print('passed');
  final end = DateTime.now().add(const Duration(seconds: 60));
  while (!File(arguments.single).existsSync() && DateTime.now().isBefore(end)) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
}
''');

      Future<(List<String>, List<Lane>)> race({
        required Future<void> Function(Lane gate) gateStep,
        required String hostStep,
        void Function()? afterHost,
      }) async {
        final Lane gate = Lane('gate', write: (_) {}, marks: true);
        final Lane host = Lane('host', write: (_) {}, marks: true);
        final Lane linux = Lane('linux', write: (_) {}, marks: true);
        final List<Lane> builds = <Lane>[host, linux];
        final List<String> failures = await runLanes(
          <(Lane, Future<void> Function())>[
            (gate, () => gateStep(gate)),
            (
              host,
              () async {
                try {
                  await step(host, hostStep);
                } finally {
                  afterHost?.call();
                }
              },
            ),
            (linux, () => step(linux, slow)),
          ],
          stops: (failed) => failed == gate
              ? builds
              : builds.where((lane) => lane != failed).toList(),
        );
        return (failures, <Lane>[gate, host, linux]);
      }

      final (gateFailed, afterGate) = await race(
        gateStep: (gate) => step(gate, failing),
        hostStep: slow,
      );
      expect(gateFailed, hasLength(1));
      expect(gateFailed.single, startsWith('gate: '));
      expect(afterGate.map((lane) => lane.stopped), <bool>[false, true, true]);

      final (buildFailed, afterBuild) = await race(
        gateStep: (gate) => gate.run('dart', <String>[
          lingering.path,
          hostFailed.path,
        ], runInShell: true),
        hostStep: failing,
        afterHost: hostFailed.createSync,
      );
      expect(buildFailed.single, startsWith('host: '));
      expect(afterBuild.map((lane) => lane.stopped), <bool>[
        false,
        false,
        true,
      ]);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
