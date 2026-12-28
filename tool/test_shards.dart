// The tests with coverage, split by file size across `flutter test` processes:
// `--total-shards` would compile every file in every shard.
//
//   dart run tool/test_shards.dart [--shard <n> | --runner <i> --of <n> | --merge]

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'release_lanes.dart' show exitAfterLines;

const int shardCount = 4;

/// `cmd.exe` cuts a command line at 8191 characters.
final int? pathBudget = Platform.isWindows ? 7000 : null;

const String report = 'coverage/lcov.info';

String shardReport(int index) => 'coverage/shard-$index.info';

List<List<String>> shardFiles(
  Map<String, int> sizes, {
  int shards = shardCount,
  int? budget,
}) {
  final ordered = sizes.entries.toList()
    ..sort((one, other) {
      final bySize = other.value.compareTo(one.value);
      return bySize != 0 ? bySize : one.key.compareTo(other.key);
    });
  for (var count = shards; ; count++) {
    final groups = List<List<String>>.generate(count, (_) => <String>[]);
    final weights = List<int>.filled(count, 0);
    final lengths = List<int>.filled(count, 0);
    for (final MapEntry(key: path, value: size) in ordered) {
      var lightest = 0;
      for (var index = 1; index < count; index++) {
        if (weights[index] < weights[lightest]) lightest = index;
      }
      groups[lightest].add(path);
      weights[lightest] += size;
      lengths[lightest] += path.length + 1;
    }
    if (budget == null || lengths.every((length) => length <= budget)) {
      return groups.where((group) => group.isNotEmpty).toList();
    }
  }
}

/// A shard no machine takes would go untested, as the plan may outgrow the
/// machines.
List<int> runnerShards(int count, int runner, int runners) => <int>[
  for (var index = runner; index < count; index += runners) index,
];

/// Shards sharing one incremental kernel collide, and its path hashes the
/// defines.
List<String> shardArguments(
  int index,
  List<String> files, {
  required int jobs,
}) => <String>[
  'test',
  '--coverage',
  '--coverage-path=${shardReport(index)}',
  '--concurrency=${jobs < 1 ? 1 : jobs}',
  '--dart-define=VERQIS_TEST_SHARD=$index',
  ...files,
];

typedef ShardReport = ({String path, String text});

/// Throws [FormatException] on a report that is cut short or miscounted.
String mergeReports(Iterable<ShardReport> reports) {
  final bySource = <String, Map<int, int>>{};
  for (final (:path, :text) in reports) {
    final records = _records(path, text);
    if (records.isEmpty) throw FormatException('$path: no coverage in it');
    for (final (source, lines) in records) {
      final sum = bySource.putIfAbsent(source, () => <int, int>{});
      lines.forEach((line, hits) => sum[line] = (sum[line] ?? 0) + hits);
    }
  }
  final merged = StringBuffer();
  for (final MapEntry(key: source, value: lines) in bySource.entries) {
    merged.writeln('SF:$source');
    final numbers = lines.keys.toList()..sort();
    for (final number in numbers) {
      merged.writeln('DA:$number,${lines[number]}');
    }
    merged
      ..writeln('LF:${lines.length}')
      ..writeln('LH:${lines.values.where((hits) => hits > 0).length}')
      ..writeln('end_of_record');
  }
  return merged.toString();
}

List<(String, Map<int, int>)> _records(String path, String text) {
  final records = <(String, Map<int, int>)>[];
  String? source;
  var lines = <int, int>{};
  var counters = <String, int?>{};
  for (final (index, line) in const LineSplitter().convert(text).indexed) {
    Never broken(String why) =>
        throw FormatException('$path, line ${index + 1}: $why');

    if (line.startsWith('SF:')) {
      if (source != null) broken('the record of $source has no end');
      source = line.substring(3);
      lines = <int, int>{};
      counters = <String, int?>{};
    } else if (line.startsWith('DA:')) {
      final fields = line.substring(3).split(',').map(int.tryParse).toList();
      if (source == null) broken('$line is under no source');
      if (fields case [final number?, final hits?]) {
        lines[number] = hits;
      } else {
        broken('$line is no count');
      }
    } else if (line.startsWith('LF:') || line.startsWith('LH:')) {
      counters[line.substring(0, 2)] = int.tryParse(line.substring(3));
    } else if (line == 'end_of_record') {
      if (source == null) broken('the end of no record');
      final hit = lines.values.where((hits) => hits > 0).length;
      if (counters['LF'] != lines.length || counters['LH'] != hit) {
        broken(
          '$source counts ${counters['LH']} of ${counters['LF']} lines, '
          'its record holds $hit of ${lines.length}',
        );
      }
      records.add((source, lines));
      source = null;
    }
  }
  if (source != null) {
    throw FormatException('$path: cut short inside $source');
  }
  return records;
}

final RegExp _progress = RegExp(
  r'^\d+:\d+ \+(\d+)(?: ~(\d+))?(?: -(\d+))?: (.*)$',
);

/// A progress line is held until the shard's next one.
final class ShardOutput {
  ShardOutput(this._write, this._elapsed, int shards)
    : _passed = List<int>.filled(shards, 0),
      _skipped = List<int>.filled(shards, 0),
      _failed = List<int>.filled(shards, 0),
      _ended = List<bool>.filled(shards, false),
      _held = List<List<String>>.generate(shards, (_) => <String>[]),
      _heldSince = List<int>.filled(shards, 0);

  final void Function(String line) _write;
  final Duration Function() _elapsed;
  final List<int> _passed;
  final List<int> _skipped;
  final List<int> _failed;
  final List<bool> _ended;
  final List<List<String>> _held;
  final List<int> _heldSince;
  final List<String> _after = <String>[];
  int _arrivals = 0;

  void line(int shard, String text) {
    if (_ended[shard]) {
      _after.add(text);
      return;
    }
    if (_progress.firstMatch(text)?.groups([1, 2, 3, 4]) case [
      final passed?,
      final skipped,
      final failed,
      final message?,
    ]) {
      _flush(shard);
      _passed[shard] = int.parse(passed);
      _skipped[shard] = int.parse(skipped ?? '0');
      _failed[shard] = int.parse(failed ?? '0');
      if (message == 'All tests passed!' || message == 'Some tests failed.') {
        _ended[shard] = true;
        return;
      }
      _hold(shard, _counted(message));
      return;
    }
    _hold(shard, text);
  }

  void close({required bool passed}) {
    final waiting = List<int>.generate(_held.length, (shard) => shard)
      ..sort((one, other) => _heldSince[one].compareTo(_heldSince[other]));
    waiting.forEach(_flush);
    _write(_counted(passed ? 'All tests passed!' : 'Some tests failed.'));
    _after.forEach(_write);
  }

  void _hold(int shard, String text) {
    if (_held[shard].isEmpty) _heldSince[shard] = _arrivals++;
    _held[shard].add(text);
  }

  void _flush(int shard) {
    _held[shard].forEach(_write);
    _held[shard].clear();
  }

  String _counted(String message) {
    int sum(List<int> counts) =>
        counts.fold(0, (total, count) => total + count);
    final elapsed = _elapsed();
    final minutes = elapsed.inMinutes.toString().padLeft(2, '0');
    final seconds = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
    final skipped = sum(_skipped);
    final failed = sum(_failed);
    return '$minutes:$seconds +${sum(_passed)}'
        '${skipped == 0 ? '' : ' ~$skipped'}'
        '${failed == 0 ? '' : ' -$failed'}: $message';
  }
}

Map<String, int> _testFiles() => <String, int>{
  for (final entity in Directory('test').listSync(recursive: true))
    if (entity is File && entity.path.endsWith('_test.dart'))
      entity.path.replaceAll(r'\', '/'): entity.lengthSync(),
};

Future<void> main(List<String> arguments) async {
  final shards = shardFiles(_testFiles(), budget: pathBudget);
  final List<int>? chosen = switch (arguments) {
    [] => <int>[for (var index = 0; index < shards.length; index++) index],
    ['--merge'] => const <int>[],
    ['--shard', final shard] => switch (int.tryParse(shard)) {
      final int index when index >= 0 && index < shards.length => <int>[index],
      _ => null,
    },
    ['--runner', final runner, '--of', final runners] => switch ((
      int.tryParse(runner),
      int.tryParse(runners),
    )) {
      (final int index, final int count)
          when count > 0 && index >= 0 && index < count =>
        runnerShards(shards.length, index, count),
      _ => null,
    },
    _ => null,
  };
  if (chosen == null) {
    stderr.writeln(
      'Usage: dart run tool/test_shards.dart [--shard <0-${shards.length - 1}> '
      '| --runner <i> --of <n> | --merge]',
    );
    exit(2);
  }
  if (arguments case ['--merge']) {
    _merge(shards.length);
    return;
  }
  if (chosen.isEmpty) {
    stdout.writeln('The plan has no shard for this machine.');
    return;
  }
  final jobs = Platform.numberOfProcessors ~/ 2 ~/ chosen.length;
  final clock = Stopwatch()..start();
  final output = ShardOutput(
    stdout.writeln,
    () => clock.elapsed,
    chosen.length,
  );
  for (final index in chosen) {
    final stale = File(shardReport(index));
    if (stale.existsSync()) stale.deleteSync();
  }

  Future<int> start(int index, {Completer<void>? running}) async {
    final process = await Process.start(
      'flutter',
      shardArguments(index, shards[index], jobs: jobs),
      runInShell: true,
    );
    final code = await exitAfterLines(process, (line) {
      if (running != null && !running.isCompleted && _progress.hasMatch(line)) {
        running.complete();
      }
      output.line(chosen.indexOf(index), line);
    });
    if (running != null && !running.isCompleted) running.complete();
    return code;
  }

  // The first shard alone builds the unit test and native assets, the rest wait.
  final running = Completer<void>();
  final first = start(chosen.first, running: running);
  await running.future;
  final codes = await Future.wait(<Future<int>>[
    first,
    for (final index in chosen.skip(1)) start(index),
  ]);

  final passed = codes.every((code) => code == 0);
  output.close(passed: passed);
  for (var position = 0; position < codes.length; position++) {
    // 1 is failed tests, which the run's own lines name.
    if (codes[position] case final code when code != 0 && code != 1) {
      stderr.writeln('Shard ${chosen[position]} exited with $code.');
    }
  }
  if (!passed) exit(1);
  if (chosen.length == shards.length) _merge(shards.length);
}

/// A missing report fails, as the floors would read a part as the whole.
void _merge(int count) {
  final missing = <String>[
    for (var index = 0; index < count; index++)
      if (!File(shardReport(index)).existsSync()) shardReport(index),
  ];
  if (missing.isNotEmpty) {
    stderr.writeln('No report from ${missing.join(', ')}.');
    exit(1);
  }

  final String merged;
  try {
    merged = mergeReports(<ShardReport>[
      for (var index = 0; index < count; index++)
        (
          path: shardReport(index),
          text: File(shardReport(index)).readAsStringSync(),
        ),
    ]);
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exit(1);
  }
  File(report).writeAsStringSync(merged);
  for (var index = 0; index < count; index++) {
    File(shardReport(index)).deleteSync();
  }
}
