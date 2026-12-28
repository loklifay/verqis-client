import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/parallel.dart';

void main() {
  group('bothOf', () {
    test('answers both values in order', () async {
      expect(await bothOf(Future.value(1), Future.value('two')), (1, 'two'));
    });

    test('a failure arrives as itself', () async {
      await expectLater(
        bothOf(
          Future.value(1),
          Future<String>.error(const SshFailure(SshFailureReason.timeout)),
        ),
        throwsA(const SshFailure(SshFailureReason.timeout)),
      );
    });
  });
}
