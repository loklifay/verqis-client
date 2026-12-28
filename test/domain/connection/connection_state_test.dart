import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';

void main() {
  group('the post-quantum code the platforms report', () {
    test('the preshared key keeps its codes', () {
      expect(PostQuantumState.fromCode(0), PostQuantumState.off);
      expect(PostQuantumState.fromCode(1), PostQuantumState.negotiating);
      expect(PostQuantumState.fromCode(2), PostQuantumState.active);
      expect(PostQuantumState.fromCode(3), PostQuantumState.fallback);
    });

    test('the key share of REALITY follows them', () {
      expect(PostQuantumState.fromCode(4), PostQuantumState.keyShareHybrid);
      expect(PostQuantumState.fromCode(5), PostQuantumState.keyShareClassical);
    });

    test('a number nobody defined is nothing to say', () {
      expect(PostQuantumState.fromCode(9), PostQuantumState.off);
    });
  });

  group('what the second link shows of itself', () {
    final now = DateTime(2026, 10, 25, 12);

    test('a link nothing went over is only attached', () {
      expect(
        const TunnelStatistics().secondChannelTrafficAt(now),
        SecondChannelTraffic.attached,
      );
    });

    test('copies sent and nothing heard is sending, not a fault', () {
      const statistics = TunnelStatistics(secondChannelSentBytes: 4096);

      expect(
        statistics.secondChannelTrafficAt(now),
        SecondChannelTraffic.sending,
      );
    });

    test('an answer heard lately is answered, an old one is not', () {
      TunnelStatistics heard(Duration ago) => TunnelStatistics(
        secondChannelSentBytes: 4096,
        secondChannelLastReceived: now.subtract(ago),
      );

      expect(
        heard(const Duration(seconds: 5)).secondChannelTrafficAt(now),
        SecondChannelTraffic.answered,
      );
      expect(
        heard(const Duration(minutes: 5)).secondChannelTrafficAt(now),
        SecondChannelTraffic.sending,
      );
    });
  });
}
