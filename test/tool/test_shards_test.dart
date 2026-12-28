import 'package:flutter_test/flutter_test.dart';

import '../../tool/test_shards.dart';

void main() {
  group('shards', () {
    test('every file lands once, the heaviest spread first', () {
      final shards = shardFiles(<String, int>{
        'test/a_test.dart': 90,
        'test/b_test.dart': 80,
        'test/c_test.dart': 30,
        'test/d_test.dart': 20,
      }, shards: 2);

      expect(shards, [
        ['test/a_test.dart', 'test/d_test.dart'],
        ['test/b_test.dart', 'test/c_test.dart'],
      ]);
    });

    test('more shards when the paths would not fit one command line', () {
      final shards = shardFiles(
        <String, int>{
          for (var index = 0; index < 6; index++) 'test/${index}_test.dart': 1,
        },
        shards: 1,
        budget: 60,
      );

      expect(shards, hasLength(2));
      expect(shards.expand((shard) => shard), hasLength(6));
    });

    test('as many shards as asked without a budget', () {
      final shards = shardFiles(<String, int>{
        for (var index = 0; index < 600; index++)
          'test/a_long_directory_name/$index/some_file_test.dart': 1,
      });

      expect(shards, hasLength(shardCount));
    });

    test('every shard has a machine when the plan outgrows them', () {
      expect(runnerShards(5, 0, 4), [0, 4]);
      expect(runnerShards(5, 3, 4), [3]);
      expect(runnerShards(2, 3, 4), isEmpty);
    });

    test('no empty shard for fewer files than shards', () {
      expect(shardFiles(<String, int>{'test/a_test.dart': 1}), [
        ['test/a_test.dart'],
      ]);
    });
  });

  test('each shard compiles into a kernel cache and a report of its own', () {
    final one = shardArguments(0, ['test/a_test.dart'], jobs: 4);
    final other = shardArguments(1, ['test/b_test.dart'], jobs: 0);

    expect(one, [
      'test',
      '--coverage',
      '--coverage-path=coverage/shard-0.info',
      '--concurrency=4',
      '--dart-define=VERQIS_TEST_SHARD=0',
      'test/a_test.dart',
    ]);
    expect(other, contains('--dart-define=VERQIS_TEST_SHARD=1'));
    expect(other, contains('--concurrency=1'));
  });

  group('the reports of the shards', () {
    const one = 'SF:lib/one.dart\nDA:1,1\nDA:2,0\nLF:2\nLH:1\nend_of_record\n';
    const other =
        'SF:lib/one.dart\nDA:2,3\nDA:3,0\nLF:2\nLH:1\nend_of_record\n'
        'SF:lib/two.dart\nDA:5,0\nLF:1\nLH:0\nend_of_record\n';

    String merge(List<String> texts) => mergeReports(<ShardReport>[
      for (final (index, text) in texts.indexed)
        (path: shardReport(index), text: text),
    ]);

    test('a source two shards ran is one record with the hits summed', () {
      expect(
        merge([one, other]),
        'SF:lib/one.dart\nDA:1,1\nDA:2,3\nDA:3,0\nLF:3\nLH:2\nend_of_record\n'
        'SF:lib/two.dart\nDA:5,0\nLF:1\nLH:0\nend_of_record\n',
      );
    });

    for (final (what, broken) in <(String, String)>[
      ('an empty one', ''),
      ('one cut inside a record', other.substring(0, other.length - 20)),
      ('one cut inside a count', 'SF:lib/one.dart\nDA:1,1\nDA:2'),
      (
        'one that lost the end of a record',
        'SF:lib/one.dart\nDA:1,1\nSF:lib/two.dart\nDA:5,0\nLF:1\nLH:0\n'
            'end_of_record\n',
      ),
      ('one with a wrong total', one.replaceFirst('LF:2', 'LF:3')),
      ('one with wrong hits', one.replaceFirst('DA:2,0', 'DA:2,4')),
    ]) {
      test('refuse $what and name its shard', () {
        expect(
          () => merge([one, broken]),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              startsWith('coverage/shard-1.info'),
            ),
          ),
        );
      });
    }
  });

  group('the shards as one run', () {
    late List<String> written;
    late ShardOutput output;

    setUp(() {
      written = <String>[];
      output = ShardOutput(
        written.add,
        () => const Duration(minutes: 1, seconds: 5),
        2,
      );
    });

    test('counts are summed across the shards', () {
      output
        ..line(0, '00:01 +3: a')
        ..line(1, '00:01 +4 ~1: b')
        ..line(0, '00:02 +5: c');

      expect(written, ['01:05 +3: a']);
      output.close(passed: true);
      expect(written, [
        '01:05 +3: a',
        '01:05 +7 ~1: b',
        '01:05 +9 ~1: c',
        '01:05 +9 ~1: All tests passed!',
      ]);
    });

    test('a failure keeps what it says, whatever another shard writes', () {
      output
        ..line(0, '00:01 +1 -1: test/a_test.dart: breaks [E]')
        ..line(1, '00:01 +2: b')
        ..line(0, '  Expected: 1')
        ..line(1, '00:02 +3: c')
        ..line(0, '  Actual: 2')
        ..line(0, '00:02 +1 -1: Some tests failed.')
        ..line(0, 'Failing tests:')
        ..line(0, '  test/a_test.dart: breaks')
        ..line(1, '00:03 +4: All tests passed!')
        ..close(passed: false);

      expect(written, [
        '01:05 +3 -1: b',
        '01:05 +1 -1: test/a_test.dart: breaks [E]',
        '  Expected: 1',
        '  Actual: 2',
        '01:05 +4 -1: c',
        '01:05 +5 -1: Some tests failed.',
        'Failing tests:',
        '  test/a_test.dart: breaks',
      ]);
    });
  });
}
