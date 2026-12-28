import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/traffic/service_availability.dart';
import 'package:verqis_client/data/traffic/service_mark.dart';

void main() {
  test('marks come back as they were written', () {
    final marks = decodeServiceMarks(
      encodeServiceMarks({
        'a': ServiceMark(
          at: DateTime.utc(2026, 12, 24, 18),
          answers: const [
            (
              service: CheckedService.claude,
              reach: ServiceReach.unsupported,
              region: 'RU',
            ),
            (
              service: CheckedService.spotify,
              reach: ServiceReach.available,
              region: null,
            ),
          ],
        ),
      }),
    );

    final mark = marks['a'];
    expect(mark?.at, DateTime.utc(2026, 12, 24, 18));
    expect(mark?.answers, [
      (
        service: CheckedService.claude,
        reach: ServiceReach.unsupported,
        region: 'RU',
      ),
      (
        service: CheckedService.spotify,
        reach: ServiceReach.available,
        region: null,
      ),
    ]);
    expect(mark?.reachOf(CheckedService.gemini), isNull);
  });

  test('what does not read is dropped without the rest', () {
    expect(decodeServiceMarks('{'), isEmpty);
    expect(decodeServiceMarks('[]'), isEmpty);
    final marks = decodeServiceMarks(
      '{"a":{"at":"yesterday","answers":{}},'
      '"b":{"at":"2026-12-24T18:00:00Z",'
      '"answers":{"claude":["available","FI"],"gemini":["later"],"x":1}}}',
    );
    expect(marks.keys, ['b']);
    expect(marks['b']?.answers, hasLength(1));
  });
}
