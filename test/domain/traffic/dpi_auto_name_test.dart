import 'package:verqis_client/domain/traffic/dpi_auto_name.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final climbed = DateTime(2026, 9, 29, 12);

  group('a climbed name', () {
    test('stays up for a day', () {
      final learned = DpiAutoName(
        'blocked.example',
        rung: 2,
        climbedAt: climbed,
      );

      expect(
        learned.cooledAt(climbed.add(const Duration(hours: 23)), const []).rung,
        2,
      );
    });

    test('tries the rung below once the day has passed', () {
      final now = climbed.add(dpiClimbCooling);
      final cooled = DpiAutoName(
        'blocked.example',
        rung: 2,
        climbedAt: climbed,
      ).cooledAt(now, const []);

      expect(cooled.rung, 1);
      expect(
        cooled.climbedAt,
        now,
        reason: 'the next step down waits another day',
      );
    });

    test('that never climbed has nowhere to come down to', () {
      final now = climbed.add(const Duration(days: 30));

      expect(
        const DpiAutoName('blocked.example').cooledAt(now, const []).rung,
        0,
      );
      expect(
        const DpiAutoName(
          'blocked.example',
          rung: 2,
        ).cooledAt(now, const []).rung,
        2,
        reason: 'without a time nothing says the day has passed',
      );
    });
  });

  test('a name gone plain stays plain, however long ago', () {
    final plain = DpiAutoName(
      'old.example',
      rung: dpiPlainRung,
      climbedAt: climbed,
    );

    expect(
      plain.cooledAt(climbed.add(const Duration(days: 30)), const []),
      plain,
    );
  });

  test('the time of the climb survives storage', () {
    final learned = DpiAutoName('blocked.example', rung: 1, climbedAt: climbed);

    expect(DpiAutoName.parse(learned.line).climbedAt, climbed);
    expect(
      DpiAutoName.parse('blocked.example\t1').climbedAt,
      isNull,
      reason: 'a session reports no time',
    );
  });

  group('the network a name climbed on', () {
    const home = 'wifi/192.168.0.0/24/192.168.0.1';
    final learned = DpiAutoName(
      'blocked.example',
      rung: 2,
      climbedAt: climbed,
      network: home,
    );

    test(
      'survives storage, and a name without one stays as it was written',
      () {
        expect(DpiAutoName.parse(learned.line).network, home);
        expect(
          const DpiAutoName('blocked.example', rung: 1, strategy: 'x').line,
          'blocked.example\t1\t\tx',
        );
      },
    );

    test('is another network only where both are known', () {
      expect(learned.learnedElsewhere('cellular/-/-'), isTrue);
      expect(learned.learnedElsewhere(home), isFalse);
      expect(learned.learnedElsewhere(null), isFalse);
      expect(
        const DpiAutoName('blocked.example').learnedElsewhere(home),
        isFalse,
      );
    });

    test('is kept as the name cools', () {
      expect(
        learned
            .cooledAt(climbed.add(const Duration(days: 2)), const [])
            .network,
        home,
      );
    });
  });

  group('a climbed name on a reordered climb', () {
    final learned = DpiAutoName(
      'blocked.example',
      rung: 2,
      climbedAt: climbed,
      strategy: 'disorder',
    );

    test('follows its strategy to the rung it now stands on', () {
      final moved = learned.onClimb(const ['disorder', 'name', 'records']);

      expect(moved.rung, 0);
      expect(learned.onClimb(const ['name', 'disorder', 'records']).rung, 1);
      expect(moved.climbedAt, climbed, reason: 'the climb did not happen now');
    });

    test('starts again from the first rung when its strategy is gone', () {
      expect(
        learned.onClimb(const ['name', 'records']),
        const DpiAutoName('blocked.example'),
      );
    });

    test('keeps its strategy through storage', () {
      expect(DpiAutoName.parse(learned.line).strategy, 'disorder');
      expect(
        DpiAutoName.parse(
          const DpiAutoName('blocked.example', rung: 1, strategy: 'x').line,
        ).strategy,
        'x',
        reason: 'a strategy without a time keeps its place',
      );
    });
  });

  test('a cooled name keeps the strategy of the rung it came down to', () {
    final cooled =
        DpiAutoName(
          'blocked.example',
          rung: 2,
          climbedAt: climbed,
          strategy: 'records',
          path: '6t',
          source: 'race',
        ).cooledAt(climbed.add(dpiClimbCooling), const [
          'first',
          'name',
          'records',
        ]);

    expect(cooled.rung, 1);
    expect(
      cooled.strategy,
      'name',
      reason: 'without it a reordered climb would hand the name another set',
    );
    expect(cooled.path, '6t');
    expect(cooled.source, 'race');
  });

  group('the path a name was learned on', () {
    test('survives storage with where the rung came from', () {
      const learned = DpiAutoName(
        'blocked.example',
        rung: 1,
        strategy: 'x',
        path: '6t',
        source: 'silence',
      );

      expect(learned.line, 'blocked.example\t1\t\tx\t\t6t\tsilence');
      final read = DpiAutoName.parse(learned.line);
      expect(read, learned);
      expect(read.source, 'silence');
    });

    test('survives storage with a freeze on it', () {
      final read = DpiAutoName.parse(
        'frozen.example\t0\t\t\t\t4t\tsilence\tfrozen',
      );

      expect(read.frozen, isTrue);
      expect(read.line, 'frozen.example\t0\t\t\t\t4t\tsilence\tfrozen');
      expect(
        DpiAutoName.parse('fine.example\t0\t\t\t\t4t\tsilence').frozen,
        isFalse,
      );
    });

    test('tells two learned names of one site apart', () {
      expect(
        const DpiAutoName('blocked.example', rung: 1, path: '4t'),
        isNot(const DpiAutoName('blocked.example', rung: 1, path: '6t')),
      );
    });

    test('is a hint for both families where none was kept', () {
      expect(const DpiAutoName('blocked.example', rung: 2).onEveryStream(), [
        const DpiAutoName('blocked.example', rung: 2, path: '4t'),
        const DpiAutoName('blocked.example', rung: 2, path: '6t'),
      ]);
      expect(const DpiAutoName('blocked.example', path: '6t').onEveryStream(), [
        const DpiAutoName('blocked.example', path: '6t'),
      ]);
      expect(
        const DpiAutoName('blocked.example').onEveryStream().first.source,
        dpiHintSource,
      );
    });
  });
}
