import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/awg_autotune.dart';
import 'package:verqis_client/data/config/awg_generator.dart';
import 'package:verqis_client/data/config/awg_tuning_journal.dart';

import '../storage/in_memory_secure_store.dart';

const String _container = 'amnezia-awg';

TuningRun _run(int day, {TuningRefusal? refusal}) => TuningRun(
  at: DateTime.utc(2026, 12, day),
  networkStamp: 'stamp',
  networkName: 'Home',
  refusal: refusal,
  entries: const [
    TuningEntry(
      kind: CandidateKind.preset,
      preset: AwgPreset.balanced,
      detail: 'Jc 4',
      rose: true,
      rise: Duration(milliseconds: 420),
      held: true,
      speed: 87.5,
      overheadPerPacket: 12,
      overheadPerHandshake: 340,
      winner: true,
    ),
    TuningEntry(
      kind: CandidateKind.current,
      rose: false,
      held: false,
      overheadPerPacket: 0,
      overheadPerHandshake: 0,
    ),
  ],
);

void main() {
  late InMemorySecureStore store;
  late TuningJournalRepository repository;

  setUp(() {
    store = InMemorySecureStore();
    repository = TuningJournalRepository(store);
  });

  Future<TuningJournal> stored() async => switch (await repository.load()) {
    Success(:final value) => value,
    Failure(:final failure) => fail('$failure'),
  };

  test('a run comes back from the storage as it was measured', () async {
    await repository.save(
      TuningJournal.empty
          .recorded('a', _container, _run(1))
          .recorded('a', _container, _run(2, refusal: TuningRefusal.noneRose)),
    );

    final [latest, first] = (await stored()).of('a', _container);
    expect(latest.at, DateTime.utc(2026, 12, 2));
    expect(latest.refusal, TuningRefusal.noneRose);
    expect(latest.applied, isFalse);
    expect(first.applied, isTrue);
    expect(first.networkStamp, 'stamp');
    expect(first.networkName, 'Home');

    final [winner, current] = first.entries;
    expect(winner.kind, CandidateKind.preset);
    expect(winner.preset, AwgPreset.balanced);
    expect(winner.detail, 'Jc 4');
    expect(winner.rise, const Duration(milliseconds: 420));
    expect(winner.held, isTrue);
    expect(winner.speed, 87.5);
    expect(winner.overheadPerPacket, 12);
    expect(winner.overheadPerHandshake, 340);
    expect(winner.winner, isTrue);
    expect(current.rose, isFalse);
    expect(current.rise, isNull);
    expect(current.speed, isNull);
    expect(current.winner, isFalse);
  });

  test('only the latest runs of a container are kept', () {
    var journal = TuningJournal.empty;
    for (var day = 1; day <= TuningJournal.keptRuns + 2; day++) {
      journal = journal.recorded('a', _container, _run(day));
    }

    expect(
      [for (final run in journal.of('a', _container)) run.at.day],
      [7, 6, 5, 4, 3],
    );
  });

  test('clearing one container leaves the others', () {
    final journal = TuningJournal.empty
        .recorded('a', _container, _run(1))
        .recorded('b', _container, _run(2))
        .cleared('a', _container);

    expect(journal.of('a', _container), isEmpty);
    expect(journal.of('b', _container), hasLength(1));
    expect(journal.cleared('b', _container).isEmpty, isTrue);
  });

  test('what does not read is dropped alone', () {
    final journal = TuningJournal.fromJson({
      'a/$_container': [
        'not a run',
        {'at': 'never', 'entries': <Object?>[]},
        {
          'at': '2026-12-01T00:00:00.000Z',
          'refusal': 'of a later version',
          'entries': [
            {'kind': 'of a later version'},
            {'rose': true},
            {'kind': 'mimicry'},
          ],
        },
      ],
      'b/$_container': 'not a list',
    });

    final run = journal.of('a', _container).single;
    expect(run.refusal, isNull);
    expect(run.entries.single.kind, CandidateKind.mimicry);
    expect(run.entries.single.rose, isFalse);
    expect(journal.of('b', _container), isEmpty);
    expect(TuningJournal.fromJson('nothing').isEmpty, isTrue);
  });

  test(
    'a storage that does not open is a failure, not an empty journal',
    () async {
      store.loadFailure = const StorageFailure(StorageFailureReason.unreadable);

      expect(await repository.load(), isA<Failure<TuningJournal>>());
    },
  );
}
