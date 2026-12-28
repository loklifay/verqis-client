import 'package:flutter_test/flutter_test.dart';

import '../../tool/full_check_due.dart';

void main() {
  Map<String, Object?> job(String name, String? conclusion) =>
      <String, Object?>{'name': name, 'conclusion': conclusion};

  test('a commit is checked until a run of it passed', () {
    expect(fullCheckAfter(const []), FullCheck.due);
    expect(fullCheckAfter(const ['success']), FullCheck.passed);
    expect(fullCheckAfter(const ['failure', 'success']), FullCheck.passed);
  });

  test('a failed or timed out run is repeated once', () {
    for (final conclusion in ['failure', 'cancelled', 'timed_out']) {
      expect(fullCheckAfter([conclusion]), FullCheck.due);
      expect(fullCheckAfter([conclusion, conclusion]), FullCheck.givenUp);
    }
  });

  test('a night that skipped the gate vouches for nothing', () {
    expect(fullCheckAfter(const ['skipped', 'skipped']), FullCheck.due);
  });

  test('the gate is found alone and under the job that called it', () {
    expect(
      gateConclusions({
        'jobs': [
          job('changed', 'success'),
          job('full / gate', 'cancelled'),
          job('gate', 'success'),
          job('gate', null),
        ],
      }),
      ['cancelled', 'success'],
    );
  });

  test('an answer of another shape is an error, not an empty history', () {
    expect(() => gateConclusions({'message': 'Not Found'}), throwsException);
    expect(() => runIds(const <Object?>[]), throwsException);
    expect(
      runIds({
        'workflow_runs': [
          {'id': 48985981921},
        ],
      }),
      [48985981921],
    );
  });
}
