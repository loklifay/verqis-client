import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/settings/start_record_codec.dart';
import 'package:verqis_client/domain/connection/start_guard.dart';

void main() {
  group('the start record on disk', () {
    test('survives a round trip whole', () {
      final record = StartRecord(
        failures: 1,
        serverId: 'a',
        raisingSince: DateTime.utc(2026, 9, 12, 9, 30, 15, 250),
      );

      expect(decodeStartRecord(encodeStartRecord(record)), record);
    });

    test('keeps a record with nothing under way', () {
      const record = StartRecord(failures: 2, serverId: 'a');

      expect(decodeStartRecord(encodeStartRecord(record)), record);
    });

    test('reads nothing stored as a clean record', () {
      expect(decodeStartRecord(null), StartRecord.clean);
    });

    test('reads a damaged record as a clean one', () {
      expect(decodeStartRecord('{"failures":'), StartRecord.clean);
      expect(decodeStartRecord('[2]'), StartRecord.clean);
    });
  });
}
