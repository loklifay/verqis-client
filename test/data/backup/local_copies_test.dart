import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/backup/local_copies.dart';
import 'package:flutter_test/flutter_test.dart';

import '../storage/in_memory_secure_store.dart';

LocalCopy _copyAt(int hour, String subject) => LocalCopy(
  takenAt: DateTime.utc(2026, 11, 13, hour),
  reason: LocalCopyReason.serverDeleted,
  subject: subject,
  entries: const {},
);

void main() {
  late InMemorySecureStore store;
  late LocalCopies copies;

  setUp(() {
    store = InMemorySecureStore();
    copies = LocalCopies(store);
  });

  Future<List<String?>> subjects() async => [
    for (final copy in (await copies.read() as Success<List<LocalCopy>>).value)
      copy.subject,
  ];

  test('two copies taken at once are both kept', () async {
    await Future.wait([
      copies.add(_copyAt(1, 'Берлин')),
      copies.add(_copyAt(2, 'Рига')),
    ]);

    expect(await subjects(), ['Рига', 'Берлин']);
  });

  test(
    'a copy deleted while another is taken leaves only the new one',
    () async {
      await copies.add(_copyAt(1, 'Берлин'));

      await Future.wait([
        copies.remove([_copyAt(1, 'Берлин')]),
        copies.add(_copyAt(2, 'Рига')),
      ]);

      expect(await subjects(), ['Рига']);
    },
  );

  test('only the newest five stay', () async {
    for (var hour = 1; hour <= LocalCopies.kept + 2; hour++) {
      await copies.add(_copyAt(hour, '$hour'));
    }

    expect(await subjects(), ['7', '6', '5', '4', '3']);
  });

  test(
    'several copies go in one write and come back in their places',
    () async {
      for (var hour = 1; hour <= 4; hour++) {
        await copies.add(_copyAt(hour, '$hour'));
      }
      final writes = store.saves;

      await copies.remove([_copyAt(1, '1'), _copyAt(3, '3')]);
      expect(store.saves, writes + 1);
      expect(await subjects(), ['4', '2']);

      await copies.putBack([_copyAt(1, '1'), _copyAt(3, '3')]);
      expect(await subjects(), ['4', '3', '2', '1']);
    },
  );

  test('a copy put back while still there is not doubled', () async {
    await copies.add(_copyAt(1, 'Берлин'));

    await copies.putBack([_copyAt(1, 'Берлин')]);

    expect(await subjects(), ['Берлин']);
  });

  test('a write that failed does not stop the next', () async {
    store.saveFailure = const StorageFailure(StorageFailureReason.writeFailed);
    expect(await copies.add(_copyAt(1, 'Берлин')), isA<Failure<void>>());

    store.saveFailure = null;
    expect(await copies.add(_copyAt(2, 'Рига')), isA<Success<void>>());
    expect(await subjects(), ['Рига']);
  });
}
