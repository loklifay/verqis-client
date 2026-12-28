import 'package:verqis_client/domain/connection/start_guard.dart';
import 'package:flutter_test/flutter_test.dart';

final DateTime _began = DateTime(2026, 9, 12, 9);

const String _engine = 'io.verqis.client:verqisXrayService';

ProcessExit _exit({required bool crashed, required Duration after}) =>
    ProcessExit(process: _engine, crashed: crashed, at: _began.add(after));

void main() {
  group('a raise on record', () {
    test('carries the count on for the server it was counting', () {
      const record = StartRecord(failures: 1, serverId: 'a');

      expect(
        record.began('a', _began),
        StartRecord(failures: 1, serverId: 'a', raisingSince: _began),
      );
    });

    test('starts the count over for another server', () {
      const record = StartRecord(failures: 1, serverId: 'a');

      expect(record.began('b', _began).failures, 0);
    });

    test('an engine that stops under it counts once', () {
      final counted = StartRecord.clean.began('a', _began).engineStopped();

      expect(counted, const StartRecord(failures: 1, serverId: 'a'));
      expect(counted.engineStopped(), counted);
    });

    test('an ordinary end keeps the count as it was', () {
      final raising = const StartRecord(
        failures: 1,
        serverId: 'a',
      ).began('a', _began);

      expect(raising.ended(), const StartRecord(failures: 1, serverId: 'a'));
    });
  });

  group('what holds the automatic connection back', () {
    test('two stops in a row on the active server', () {
      expect(
        const StartRecord(failures: 2, serverId: 'a').holdsBack('a'),
        true,
      );
    });

    test('a single stop is not enough', () {
      expect(
        const StartRecord(failures: 1, serverId: 'a').holdsBack('a'),
        false,
      );
    });

    test('another active server is raised as usual', () {
      expect(
        const StartRecord(failures: 2, serverId: 'a').holdsBack('b'),
        false,
      );
    });
  });

  group('the raise a previous run left under way', () {
    final leftover = const StartRecord(
      failures: 1,
      serverId: 'a',
    ).began('a', _began);

    test('counts when a process crashed after it began', () {
      final settled = settleLeftover(leftover, [
        _exit(crashed: true, after: const Duration(seconds: 4)),
      ]);

      expect(settled, const StartRecord(failures: 2, serverId: 'a'));
      expect(settled.holdsBack('a'), true);
    });

    test('does not count a process stopped from outside', () {
      final settled = settleLeftover(leftover, [
        _exit(crashed: false, after: const Duration(seconds: 4)),
      ]);

      expect(settled, const StartRecord(failures: 1, serverId: 'a'));
    });

    test('does not count a crash from before it began', () {
      final settled = settleLeftover(leftover, [
        _exit(crashed: true, after: const Duration(seconds: -30)),
      ]);

      expect(settled, const StartRecord(failures: 1, serverId: 'a'));
    });

    /// Windows keeps no exit record, and neither does Android before 11.
    test('does not count a run that left no record of how it ended', () {
      expect(
        settleLeftover(leftover, const []),
        const StartRecord(failures: 1, serverId: 'a'),
      );
    });

    test('leaves a record with nothing under way as it is', () {
      const record = StartRecord(failures: 2, serverId: 'a');

      expect(
        settleLeftover(record, [
          _exit(crashed: true, after: const Duration(seconds: 4)),
        ]),
        record,
      );
    });
  });
}
