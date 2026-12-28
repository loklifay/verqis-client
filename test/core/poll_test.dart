import 'package:verqis_client/core/poll.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a question answered at once costs one asking', () async {
    var asked = 0;

    final answered = await pollUntil(
      const Duration(seconds: 5),
      const Duration(milliseconds: 10),
      () {
        asked++;
        return true;
      },
    );

    expect(answered, isTrue);
    expect(asked, 1);
  });

  test('an answer that comes later is still an answer', () async {
    var asked = 0;

    final answered = await pollUntil(
      const Duration(seconds: 5),
      const Duration(milliseconds: 5),
      () => ++asked >= 3,
    );

    expect(answered, isTrue);
    expect(asked, 3);
  });

  test('nothing within the time is no', () async {
    final answered = await pollUntil(
      const Duration(milliseconds: 30),
      const Duration(milliseconds: 5),
      () => false,
    );

    expect(answered, isFalse);
  });

  test('the step widens up to the ceiling it was given', () async {
    var asked = 0;

    await pollUntil(
      const Duration(milliseconds: 120),
      const Duration(milliseconds: 5),
      () {
        asked++;
        return false;
      },
      easeTo: const Duration(milliseconds: 40),
    );

    // 5, 10, 20, 40, 40: six askings at most, against twenty-four at a fixed step.
    expect(asked, lessThan(10));
  });
}
