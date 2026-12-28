// Line coverage of `lib/` with a floor under every top-level directory.
//
//   flutter test --coverage
//   dart run tool/check_coverage.dart [--json] [<report>]

import 'dart:convert';
import 'dart:io';

const String defaultReport = 'coverage/lcov.info';

/// Measured, rounded down to the whole percent.
const Map<String, int> directoryFloors = <String, int>{
  'app': 95,
  'cli': 84,
  'core': 94,
  'data': 90,
  'domain': 90,
  'features': 88,
  'shared': 95,
};

const int totalFloor = 90;

class Coverage {
  int found = 0;
  int hit = 0;

  double get percent => found == 0 ? 0 : hit * 100 / found;

  Coverage withoutSlack(int lines) => Coverage()
    ..found = found
    ..hit = hit - lines < 0 ? 0 : hit - lines;

  @override
  String toString() => '$hit/$found ${printedPercent(percent)} %';
}

/// Cut, not rounded: 86.95 printed as 87.0 invites a floor that goes red.
String printedPercent(double percent) =>
    ((percent * 10).floor() / 10).toStringAsFixed(1);

/// A commit's coverage wobbles by a few lines, 0.07 points of `data`, 1.5 of `core`.
const int raiseSlackLines = 10;

typedef Raise = ({String name, double percent, int floor, int to});

/// Anchored on the last `lib/`, since the report may carry absolute paths.
String? groupOf(String source) {
  final String path = source.replaceAll(r'\', '/');
  final int last = path.lastIndexOf('/lib/');
  final int start = last >= 0
      ? last + '/lib/'.length
      : (path.startsWith('lib/') ? 'lib/'.length : -1);
  if (start < 0) return null;

  final String relative = path.substring(start);
  if (relative == 'main.dart' ||
      relative.endsWith('.g.dart') ||
      relative.startsWith('l10n/')) {
    return null;
  }
  final int separator = relative.indexOf('/');
  return separator < 0 ? 'lib' : relative.substring(0, separator);
}

Map<String, Coverage> measure(Iterable<String> lines) {
  final Map<String, Coverage> byGroup = <String, Coverage>{};
  String? group;
  for (final String line in lines) {
    if (line.startsWith('SF:')) {
      group = groupOf(line.substring(3));
      continue;
    }
    if (line.startsWith('end_of_record')) {
      group = null;
      continue;
    }
    if (group == null) continue;

    final Coverage coverage = byGroup.putIfAbsent(group, Coverage.new);
    if (line.startsWith('LF:')) {
      coverage.found += int.parse(line.substring(3));
    } else if (line.startsWith('LH:')) {
      coverage.hit += int.parse(line.substring(3));
    }
  }
  return byGroup;
}

Coverage totalOf(Map<String, Coverage> measured) {
  final Coverage total = Coverage();
  for (final Coverage one in measured.values) {
    total.found += one.found;
    total.hit += one.hit;
  }
  return total;
}

List<MapEntry<String, Coverage>> byName(Map<String, Coverage> measured) =>
    measured.entries.toList()..sort(
      (MapEntry<String, Coverage> a, MapEntry<String, Coverage> b) =>
          a.key.compareTo(b.key),
    );

List<String> problemsIn(Map<String, Coverage> measured) {
  final List<String> problems = <String>[];
  for (final MapEntry<String, Coverage> one in byName(measured)) {
    final int? floor = directoryFloors[one.key];
    if (floor == null) {
      problems.add(
        '${one.key}: ${one.value} measured and no floor declared — add one to '
        'directoryFloors in tool/check_coverage.dart, at or below it',
      );
      continue;
    }
    if (one.value.percent < floor) {
      problems.add('${one.key}: ${one.value}, below its floor of $floor %');
    }
  }
  for (final String name in directoryFloors.keys) {
    if (measured.containsKey(name)) continue;
    problems.add(
      '$name: a floor and not one line in the report — the whole suite has to '
      'have run, `flutter test --coverage`',
    );
  }

  final Coverage total = totalOf(measured);
  if (total.percent < totalFloor) {
    problems.add('total: $total, below the floor of $totalFloor %');
  }
  return problems;
}

List<Raise> raisable(Map<String, Coverage> measured) {
  Raise? raise(String name, Coverage coverage, int floor) {
    final int to = coverage.withoutSlack(raiseSlackLines).percent.floor();
    return to > floor
        ? (name: name, percent: coverage.percent, floor: floor, to: to)
        : null;
  }

  final Coverage total = totalOf(measured);
  return <Raise>[
    for (final MapEntry<String, Coverage> one in byName(measured))
      if (directoryFloors[one.key] case final int floor)
        ?raise(one.key, one.value, floor),
    ?raise('total', total, totalFloor),
  ];
}

Map<String, Object?> measurementJson(Map<String, Coverage> measured) {
  Map<String, Object?> line(String name, Coverage coverage, int? floor) =>
      <String, Object?>{
        'name': name,
        'found': coverage.found,
        'hit': coverage.hit,
        'percent': coverage.percent,
        'floor': floor,
      };

  return <String, Object?>{
    'directories': <Object?>[
      for (final MapEntry<String, Coverage> one in byName(measured))
        line(one.key, one.value, directoryFloors[one.key]),
    ],
    'total': line('total', totalOf(measured), totalFloor),
    'problems': problemsIn(measured),
    'raisable': <Object?>[
      for (final Raise one in raisable(measured))
        <String, Object?>{
          'name': one.name,
          'percent': one.percent,
          'floor': one.floor,
          'to': one.to,
        },
    ],
  };
}

String row(String name, Coverage coverage, String floor) =>
    '${name.padRight(10)} '
    '${coverage.hit.toString().padLeft(6)}/${coverage.found.toString().padRight(6)} '
    '${coverage.percent.toStringAsFixed(1).padLeft(5)} %  $floor';

void main(List<String> arguments) {
  final bool json = arguments.contains('--json');
  final List<String> rest = <String>[
    for (final String one in arguments)
      if (one != '--json') one,
  ];
  if (rest.length > 1 || rest.any((one) => one.startsWith('-'))) {
    stderr.writeln(
      'Usage: dart run tool/check_coverage.dart [--json] [<report>]',
    );
    exit(1);
  }
  final File report = File(rest.isEmpty ? defaultReport : rest.single);
  if (!report.existsSync()) {
    stderr.writeln('No ${report.path}. Write it with: flutter test --coverage');
    exit(1);
  }

  final Map<String, Coverage> measured = measure(report.readAsLinesSync());
  if (measured.isEmpty) {
    stderr.writeln('${report.path} holds nothing this counts.');
    exit(1);
  }
  final List<String> problems = problemsIn(measured);

  if (json) {
    stdout.writeln(jsonEncode(measurementJson(measured)));
    if (problems.isNotEmpty) exit(1);
    return;
  }

  final List<MapEntry<String, Coverage>> largestFirst = byName(measured)
    ..sort(
      (MapEntry<String, Coverage> a, MapEntry<String, Coverage> b) =>
          b.value.found - a.value.found,
    );
  for (final MapEntry<String, Coverage> one in largestFirst) {
    final int? floor = directoryFloors[one.key];
    stdout.writeln(
      row(one.key, one.value, floor == null ? 'no floor' : 'floor $floor %'),
    );
  }
  stdout.writeln(row('total', totalOf(measured), 'floor $totalFloor %'));

  if (problems.isEmpty) {
    for (final Raise one in raisable(measured)) {
      stdout.writeln(
        'Above its floor by a whole percent: ${one.name} '
        '${one.percent.toStringAsFixed(1)} % against ${one.floor} %.',
      );
    }
    return;
  }
  stderr.writeln('');
  for (final String problem in problems) {
    stderr.writeln(problem);
  }
  exit(1);
}
