import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/desktop/leak_probe.dart';

void main() {
  group('the hops together', () {
    test('one request out outweighs refusals and silence', () {
      expect(
        leakOutcomeOf([
          LeakProbeOutcome.refused,
          LeakProbeOutcome.unanswered,
          LeakProbeOutcome.left,
        ]),
        LeakProbeOutcome.left,
      );
    });

    test('a refusal holds only when every hop was refused', () {
      expect(
        leakOutcomeOf([LeakProbeOutcome.refused, LeakProbeOutcome.refused]),
        LeakProbeOutcome.refused,
      );
      expect(
        leakOutcomeOf([LeakProbeOutcome.refused, LeakProbeOutcome.unanswered]),
        LeakProbeOutcome.unanswered,
      );
      expect(leakOutcomeOf(const []), LeakProbeOutcome.unavailable);
    });
  });
}
