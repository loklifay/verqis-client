// The parts of a release that run beside each other: the gate, the host builds
// and the Linux packages in Docker.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'script_support.dart';

final class LaneFailure implements Exception {
  const LaneFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Thrown out of a lane another lane's failure stopped.
final class LaneStopped implements Exception {
  const LaneStopped([this.exitCode]);

  final int? exitCode;
}

final class Lane {
  Lane(
    this.name, {
    void Function(String line)? write,
    bool? marks,
    this.prefixed = true,
  }) : _write = write ?? stdout.writeln,
       _marks = marks ?? marksPhases;

  final String name;
  final bool prefixed;
  final void Function(String line) _write;
  final bool _marks;
  final Set<Process> _running = <Process>{};
  final List<Future<void> Function()> _onStop = <Future<void> Function()>[];
  bool _stopped = false;
  Future<void>? _stopping;
  String? _phase;

  bool get stopped => _stopped;

  Future<T> phase<T>(String id, Future<T> Function() body) async {
    _throwIfStopped();
    _mark(startMark(id));
    _phase = id;
    try {
      final T result = await body();
      _mark(endMark(id, PhaseOutcome.ok));
      return result;
    } on LaneStopped {
      _mark(endMark(id, PhaseOutcome.stopped));
      rethrow;
    } on Object {
      _mark(endMark(id, PhaseOutcome.fail));
      rethrow;
    } finally {
      _phase = null;
    }
  }

  /// [onLine] sees every line the step writes, for a lane that waits on one.
  Future<void> run(
    String executable,
    List<String> arguments, {
    String? directory,
    bool runInShell = false,
    void Function(String line)? onLine,
  }) async {
    _throwIfStopped();
    final command = '$executable ${arguments.join(' ')}';
    say('→ $command');
    final process = await Process.start(
      executable,
      arguments,
      workingDirectory: directory,
      runInShell: runInShell,
    );
    _running.add(process);
    // `stop` saw no process to kill while this one was starting.
    if (_stopped) await _kill(process);
    final code = await exitAfterLines(process, (line) {
      say(line);
      onLine?.call(line);
    });
    _running.remove(process);
    if (_stopped) throw LaneStopped(code);
    if (code != 0) throw LaneFailure('$command exited with $code');
  }

  void onStop(Future<void> Function() action) => _onStop.add(action);

  /// Killing the shell of `runInShell` alone leaves Gradle and the compilers
  /// running.
  Future<void> stop() => _stopping ??= _stop();

  Future<void> _stop() async {
    _stopped = true;
    say('■ stopped');
    for (final process in _running.toList()) {
      await _kill(process);
    }
    for (final action in _onStop) {
      await action();
    }
  }

  Future<void> _kill(Process process) async {
    if (Platform.isWindows) {
      await Process.run('taskkill', <String>[
        '/T',
        '/F',
        '/PID',
        '${process.pid}',
      ]);
    } else {
      await _killTree(process.pid);
    }
  }

  /// Held before its children are listed, so none can start another in between.
  Future<void> _killTree(int root) async {
    final held = <int>{root};
    var fresh = held;
    while (fresh.isNotEmpty) {
      for (final pid in fresh) {
        Process.killPid(pid, ProcessSignal.sigstop);
      }
      final listed = await Process.run('ps', <String>['-Ao', 'pid=,ppid=']);
      fresh = <int>{
        for (final line in const LineSplitter().convert('${listed.stdout}'))
          if (line.trim().split(RegExp(r'\s+')).map(int.tryParse).toList()
              case [final pid?, final parent?]
              when held.contains(parent) && !held.contains(pid))
            pid,
      };
      held.addAll(fresh);
    }
    for (final pid in held) {
      Process.killPid(pid, ProcessSignal.sigkill);
    }
  }

  void say(String line) => _write(
    _marks
        ? '::out ${_phase ?? name} $line'
        : prefixed
        ? '$name │ $line'
        : line,
  );

  void _mark(String line) {
    if (_marks) _write(line);
  }

  void _throwIfStopped() {
    if (_stopped) throw const LaneStopped();
  }
}

/// A descendant can hold a pipe open forever, so past [grace] the rest is let
/// go.
Future<int> exitAfterLines(
  Process process,
  void Function(String line) emit, {
  Duration grace = const Duration(seconds: 10),
}) async {
  unawaited(process.stdin.close());
  final texts = <StreamController<List<int>>>[];
  final sources = <StreamSubscription<List<int>>>[];
  final drained = <Future<void>>[];
  for (final stream in <Stream<List<int>>>[process.stdout, process.stderr]) {
    final text = StreamController<List<int>>();
    texts.add(text);
    sources.add(
      stream.listen(text.add, onError: text.addError, onDone: text.close),
    );
    drained.add(
      readLines(
        text.stream.transform(const Utf8Decoder(allowMalformed: true)),
        emit,
      ),
    );
  }
  final read = Future.wait(drained);
  final code = await process.exitCode;
  await read.timeout(
    grace,
    onTimeout: () async {
      for (final source in sources) {
        await source.cancel();
      }
      for (final text in texts) {
        unawaited(text.close());
      }
      return read;
    },
  );
  return code;
}

/// An unfinished line too once it has sat for [idle].
Future<void> readLines(
  Stream<String> text,
  void Function(String line) emit, {
  Duration idle = const Duration(milliseconds: 500),
}) async {
  var pending = '';
  Timer? timer;
  void flush() {
    timer?.cancel();
    if (pending.isNotEmpty) emit(onceOver(pending));
    pending = '';
  }

  await for (final chunk in text) {
    timer?.cancel();
    final lines = '$pending$chunk'.split('\n');
    pending = lines.removeLast();
    for (final line in lines) {
      emit(
        onceOver(
          line.endsWith('\r') ? line.substring(0, line.length - 1) : line,
        ),
      );
    }
    if (pending.isNotEmpty) timer = Timer(idle, flush);
  }
  flush();
}

/// `dart run` writes `Running build hooks...` twice with no separator.
String onceOver(String line) =>
    RegExp(r'^(.+?\.\.\.)\1+$').firstMatch(line)?.group(1) ?? line;

/// A failure stops the lanes its own lane names in [stops].
Future<List<String>> runLanes(
  List<(Lane, Future<void> Function())> lanes, {
  required List<Lane> Function(Lane failed) stops,
}) async {
  final failures = <String>[];
  await Future.wait(<Future<void>>[
    for (final (lane, work) in lanes)
      () async {
        try {
          await work();
        } on LaneStopped {
          return;
        } on Object catch (error) {
          failures.add('${lane.name}: $error');
          for (final other in stops(lane)) {
            await other.stop();
          }
        }
      }(),
  ]);
  return failures;
}
