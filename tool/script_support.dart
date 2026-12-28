import 'dart:io';

Never fail(String message, [int code = 1]) {
  stderr.writeln(message);
  exit(code);
}

/// What ends a script from under a `finally`: [exit] runs none of them.
final class ScriptFailure implements Exception {
  const ScriptFailure(this.message, [this.code = 1]);

  final String message;
  final int code;

  @override
  String toString() => message;
}

/// [ScriptFailure] ends the script after the directory is gone, [exit] would
/// not.
Future<T> withScratch<T>(
  String prefix,
  Future<T> Function(Directory scratch) body,
) async {
  final scratch = Directory.systemTemp.createTempSync(prefix);
  try {
    try {
      return await body(scratch);
    } finally {
      try {
        scratch.deleteSync(recursive: true);
      } on FileSystemException catch (error) {
        // Thrown out of `finally`, it would replace the failure of the body.
        stderr.writeln('Left ${scratch.path} behind: ${error.message}');
      }
    }
  } on ScriptFailure catch (failure) {
    fail(failure.message, failure.code);
  }
}

String absolute(String path) => File(path).absolute.path;

/// `-count=1`: Go's test cache does not notice a changed file outside the
/// module.
const List<String> goTest = <String>['test', '-count=1', '-timeout=3m'];

/// Set by `tools/build.ts`, which draws progress from `::phase` lines.
const String phasesVariable = 'VERQIS_PHASES';

Future<void> planPhases(Map<String, String> labels) async {
  for (final MapEntry(key: id, value: label) in labels.entries) {
    await _mark('::phase plan $id $label');
  }
}

/// The reader takes a phase left open as the one that failed.
Future<T> phase<T>(String id, Future<T> Function() body) async {
  await phaseStarted(id);
  final T result = await body();
  await phaseEnded(id, PhaseOutcome.ok);
  return result;
}

/// `stopped` is a phase cut short by a failure in another lane.
enum PhaseOutcome { ok, fail, skip, stopped }

bool get marksPhases => Platform.environment[phasesVariable] != null;

String startMark(String id) => '::phase start $id';

String endMark(String id, PhaseOutcome outcome) =>
    '::phase end $id ${outcome.name}';

Future<void> phaseStarted(String id) => _mark(startMark(id));

Future<void> phaseEnded(String id, PhaseOutcome outcome) =>
    _mark(endMark(id, outcome));

/// Only for steps run one at a time, as a flush binds stdout.
Future<void> _mark(String line) async {
  if (!marksPhases) return;
  stdout.writeln(line);
  // A child inherits the descriptor, and an unflushed mark would land after it.
  await stdout.flush();
}

/// [runInShell] is for `flutter` and `dart`, batch files on Windows.
Future<void> run(
  String executable,
  List<String> arguments, {
  Directory? directory,
  Map<String, String>? environment,
  bool runInShell = false,
}) async {
  try {
    await runOrThrow(
      executable,
      arguments,
      directory: directory,
      environment: environment,
      runInShell: runInShell,
    );
  } on ScriptFailure catch (failure) {
    fail(failure.message, failure.code);
  }
}

Future<void> runOrThrow(
  String executable,
  List<String> arguments, {
  Directory? directory,
  Map<String, String>? environment,
  bool runInShell = false,
}) async {
  final command = '$executable ${arguments.join(' ')}';
  stdout.writeln('→ $command');
  final process = await Process.start(
    executable,
    arguments,
    workingDirectory: directory?.path,
    environment: environment,
    runInShell: runInShell,
    mode: ProcessStartMode.inheritStdio,
  );
  final code = await process.exitCode;
  if (code != 0) throw ScriptFailure('$command exited with $code');
}
