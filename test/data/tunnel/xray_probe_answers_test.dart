import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/xray_probe_answers.dart';

void main() {
  group('xrayProbeAnswers', () {
    test('a silence keeps the reason its probe gave', () {
      final answers = xrayProbeAnswers(<Object?>[
        <String, Object?>{
          'answered': false,
          'silence': 'name=timeout address=closed',
        },
        <String, Object?>{'answered': false},
      ], 2);

      expect(
        [
          for (final answer in answers)
            if (answer case ProbeSilence(:final reason)) reason,
        ],
        ['name=timeout address=closed', null],
      );
    });
  });

  group('xrayFreezeVerdicts', () {
    test('a frozen answer, a whole one and silence read apart', () {
      expect(
        xrayFreezeVerdicts(<Object?>[
          <String, Object?>{'answered': false, 'frozen': true},
          <String, Object?>{'answered': true, 'roundTrip': 900},
          <String, Object?>{'answered': false},
          <String, Object?>{'answered': false, 'unaskable': 'core'},
        ], 4),
        [
          FreezeVerdict.frozen,
          FreezeVerdict.held,
          FreezeVerdict.unknown,
          FreezeVerdict.unknown,
        ],
      );
    });

    test('a list of another length judges nothing', () {
      expect(
        xrayFreezeVerdicts(<Object?>[
          <String, Object?>{'frozen': true},
        ], 2),
        [FreezeVerdict.unknown, FreezeVerdict.unknown],
      );
    });
  });
}
