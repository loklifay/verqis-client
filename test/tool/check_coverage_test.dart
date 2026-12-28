import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/check_coverage.dart';

void main() {
  List<String> record(String source, int found, int hit) => <String>[
    'SF:$source',
    'DA:1,$hit',
    'LF:$found',
    'LH:$hit',
    'end_of_record',
  ];

  group('what a source path is counted as', () {
    test('a path of this report is its own directory', () {
      expect(groupOf(r'lib\features\home\connect_button.dart'), 'features');
      expect(groupOf('lib/data/tunnel/tunnel_config_codec.dart'), 'data');
    });

    test('an absolute path is anchored on the last lib of it', () {
      expect(
        groupOf('/home/one/lib/verqis-client/lib/core/errors.dart'),
        'core',
      );
    });

    test('generated code is out of the count', () {
      expect(groupOf('lib/app/router.g.dart'), isNull);
      expect(groupOf('lib/l10n/app_localizations_ru.dart'), isNull);
    });

    test('main.dart is out of it too — no test starts it', () {
      expect(groupOf('lib/main.dart'), isNull);
    });

    test('a file directly under lib is a group of its own', () {
      expect(groupOf('lib/stray.dart'), 'lib');
    });

    test('a path outside lib is not counted', () {
      expect(groupOf('test/tool/check_coverage_test.dart'), isNull);
    });
  });

  group('what the report sums to', () {
    test('the lines of a directory are added up across its files', () {
      final Map<String, Coverage> measured = measure(<String>[
        ...record('lib/data/one.dart', 100, 90),
        ...record('lib/data/two.dart', 100, 80),
        ...record('lib/core/three.dart', 10, 5),
      ]);

      expect(measured['data']!.found, 200);
      expect(measured['data']!.hit, 170);
      expect(measured['data']!.percent, 85);
      expect(measured['core']!.percent, 50);
    });

    test('an excluded record takes its counters with it', () {
      final Map<String, Coverage> measured = measure(<String>[
        ...record('lib/data/one.dart', 100, 90),
        ...record('lib/app/router.g.dart', 500, 0),
      ]);

      expect(measured.keys, <String>['data']);
      expect(measured['data']!.found, 100);
    });

    test('the total is every directory together', () {
      final Coverage total = totalOf(
        measure(<String>[
          ...record('lib/data/one.dart', 100, 90),
          ...record('lib/core/two.dart', 100, 70),
        ]),
      );

      expect(total.percent, 80);
    });
  });

  test('a percentage is printed cut rather than rounded', () {
    expect(
      measure(<String>[
        ...record('lib/data/one.dart', 11061, 9618),
      ])['data'].toString(),
      '9618/11061 86.9 %',
    );
  });

  group('what the gate refuses', () {
    // Read from the config, so raising a floor breaks no test.
    final int dataFloor = directoryFloors['data'] ?? 0;

    /// Every declared directory, a thousand lines each and five points above its
    /// floor unless [percent] says otherwise.
    Map<String, Coverage> everyDirectory([
      Map<String, int> percent = const <String, int>{},
    ]) => measure(<String>[
      for (final MapEntry<String, int> floor in directoryFloors.entries)
        ...record(
          'lib/${floor.key}/one.dart',
          1000,
          (percent[floor.key] ?? floor.value + 5) * 10,
        ),
    ]);

    Matcher hasName(String name) =>
        predicate<Raise>((Raise one) => one.name == name, 'named $name');

    test('a measurement that clears every floor is silent', () {
      expect(problemsIn(everyDirectory()), isEmpty);
    });

    test('a directory under its floor is named with both numbers', () {
      final List<String> problems = problemsIn(
        everyDirectory(<String, int>{'data': 70}),
      );

      expect(
        problems.where((String one) => one.startsWith('data:')).single,
        contains('floor of $dataFloor %'),
      );
      expect(
        problems.where((String one) => one.startsWith('data:')).single,
        contains('700/1000'),
      );
    });

    test('a directory with no floor declared fails the run', () {
      final List<String> problems = problemsIn(
        measure(<String>[...record('lib/invented/one.dart', 100, 100)]),
      );

      expect(
        problems.where((String one) => one.startsWith('invented:')).single,
        contains('no floor declared'),
      );
    });

    test('a floor with no record asks whether the whole suite ran', () {
      final List<String> problems = problemsIn(
        measure(<String>[...record('lib/data/one.dart', 100, 100)]),
      );

      expect(
        problems.where((String one) => one.startsWith('features:')).single,
        contains('the whole suite'),
      );
    });

    test('the total has a floor of its own', () {
      final List<String> problems = problemsIn(
        measure(<String>[
          ...record('lib/data/one.dart', 100, 90),
          ...record('lib/features/two.dart', 1000, 780),
        ]),
      );

      expect(
        problems.where((String one) => one.startsWith('total:')).single,
        contains('below the floor of $totalFloor %'),
      );
    });

    test('a directory a whole percent above its floor is pointed at', () {
      expect(
        raisable(everyDirectory(<String, int>{'data': dataFloor + 4})),
        contains((
          name: 'data',
          percent: (dataFloor + 4).toDouble(),
          floor: dataFloor,
          to: dataFloor + 3,
        )),
      );
      expect(
        raisable(
          measure(<String>[
            ...record('lib/data/one.dart', 100, dataFloor),
            ...record('lib/features/two.dart', 1000, 780),
          ]),
        ),
        isEmpty,
      );
    });

    test('a measurement standing on a whole percent is offered nothing', () {
      expect(
        raisable(everyDirectory(<String, int>{'data': dataFloor + 1})),
        isNot(anyElement(hasName('data'))),
      );
      expect(
        raisable(everyDirectory(<String, int>{'data': dataFloor + 2}))
            .where((Raise one) => one.name == 'data')
            .single
            .to,
        dataFloor + 1,
      );
    });

    test('a small directory is given the room its size needs', () {
      Raise? offered(int found, int hit) => raisable(
        measure(<String>[...record('lib/core/one.dart', found, hit)]),
      ).where((Raise one) => one.name == 'core').firstOrNull;

      expect(offered(520, 494), isNull);
      expect(offered(20000, 19010)?.to, 95);
      expect(offered(520, 505)?.to, 95);
    });

    test('a total a whole percent above its floor is pointed at too', () {
      expect(
        raisable(everyDirectory()).map((Raise one) => one.name),
        contains('total'),
      );
    });

    test('the numbers go out with the floor each of them answers to', () {
      final Map<String, Object?> printed = measurementJson(
        everyDirectory(<String, int>{'data': dataFloor + 4}),
      );

      expect(
        printed['directories'],
        anyElement(
          equals(<String, Object?>{
            'name': 'data',
            'found': 1000,
            'hit': (dataFloor + 4) * 10,
            'percent': (dataFloor + 4).toDouble(),
            'floor': dataFloor,
          }),
        ),
      );
      expect(printed['total'], containsPair('floor', totalFloor));
      expect(printed['problems'], isEmpty);
      expect(
        printed['raisable'],
        anyElement(
          equals(<String, Object?>{
            'name': 'data',
            'percent': (dataFloor + 4).toDouble(),
            'floor': dataFloor,
            'to': dataFloor + 3,
          }),
        ),
      );
    });
  });

  test('every directory of lib carries a floor', () {
    final List<String> directories =
        Directory('lib')
            .listSync()
            .whereType<Directory>()
            .map(
              (Directory one) => one.uri.pathSegments.lastWhere(
                (String segment) => segment.isNotEmpty,
              ),
            )
            .where((String name) => name != 'l10n')
            .toList()
          ..sort();

    expect(directories, directoryFloors.keys.toList()..sort());
  });
}
