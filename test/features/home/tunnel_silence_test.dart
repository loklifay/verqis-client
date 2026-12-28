import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/home/tunnel_silence_providers.dart';
import 'package:flutter_test/flutter_test.dart';

const Duration _window = Duration(seconds: 20);
const Duration _tick = Duration(seconds: 5);

TunnelStatistics _sample({required int sent, required int received}) =>
    TunnelStatistics(
      sentBytes: sent,
      receivedBytes: received,
      lastHandshake: DateTime.utc(2026, 9, 6, 12),
    );

SilenceWatch _run(
  SilenceWatch watch, {
  required int ticks,
  required int sent,
  required int received,
  int fromSent = 0,
  int fromReceived = 0,
}) {
  var result = watch;
  for (var tick = 1; tick <= ticks; tick++) {
    result = result.withSample(
      _sample(
        sent: fromSent + sent * tick,
        received: fromReceived + received * tick,
      ),
      elapsed: _tick,
      window: _window,
    );
  }
  return result;
}

void main() {
  group('what the keepalive budget allows', () {
    /// `amneziawg-go` counts a passive keepalive as received bytes.
    test('two keepalives per ten seconds and no more', () {
      expect(keepaliveBudget(const Duration(seconds: 10)), 64);
      expect(keepaliveBudget(const Duration(seconds: 20)), 128);
      expect(keepaliveBudget(const Duration(minutes: 1)), 384);
    });
  });

  group('the tunnel that carries nothing back', () {
    test('a dead exit answering with keepalives is silence', () {
      final watch = _run(
        const SilenceWatch(),
        ticks: 6,
        sent: 4096,
        received: 32,
      );

      expect(watch.silent, isTrue);
    });

    test('traffic coming back is not silence', () {
      final watch = _run(
        const SilenceWatch(),
        ticks: 6,
        sent: 4096,
        received: 8192,
      );

      expect(watch.silent, isFalse);
    });

    test('an idle session is not silence, however long it lasts', () {
      final watch = _run(
        const SilenceWatch(),
        ticks: 20,
        sent: 64,
        received: 32,
      );

      expect(watch.silent, isFalse);
    });

    test('the window has to run out before anything is said', () {
      final watch = _run(
        const SilenceWatch(),
        ticks: 3,
        sent: 8192,
        received: 32,
      );

      expect(watch.silent, isFalse);
      expect(watch.since, const Duration(seconds: 15));
    });

    test('traffic coming back takes the verdict away again', () {
      final silent = _run(
        const SilenceWatch(),
        ticks: 6,
        sent: 4096,
        received: 32,
      );
      expect(silent.silent, isTrue);

      final answered = silent.withSample(
        _sample(sent: 4096 * 7, received: 32 * 6 + 100000),
        elapsed: _tick,
        window: _window,
      );

      expect(answered.silent, isFalse);
      expect(answered.sentAtAnchor, 4096 * 7);
    });

    test('counters that start over anchor the watch again', () {
      final silent = _run(
        const SilenceWatch(),
        ticks: 6,
        sent: 4096,
        received: 32,
      );

      final restarted = silent.withSample(
        _sample(sent: 0, received: 0),
        elapsed: _tick,
        window: _window,
      );

      expect(restarted.silent, isFalse);
      expect(restarted.since, Duration.zero);
    });
  });

  group('whether the far end answered', () {
    test('a handshake or a byte back is an answer outside a chain', () {
      expect(
        farEndAnswered(
          const TunnelStatistics(receivedBytes: 1),
          chained: false,
          window: _window,
        ),
        isTrue,
      );
      expect(
        farEndAnswered(
          TunnelStatistics(lastHandshake: DateTime.utc(2026, 9, 13)),
          chained: false,
          window: _window,
        ),
        isTrue,
      );
      expect(
        farEndAnswered(
          const TunnelStatistics(sentBytes: 4096),
          chained: false,
          window: _window,
        ),
        isFalse,
      );
    });

    test('what a selector carried is no answer of the far end', () {
      expect(
        farEndAnswered(
          const TunnelStatistics(
            receivedBytes: 500,
            selectorReceivedBytes: 500,
          ),
          chained: false,
          window: _window,
        ),
        isFalse,
      );
    });

    test('on a chain only more than the keepalives is an answer', () {
      expect(
        farEndAnswered(
          TunnelStatistics(
            receivedBytes: keepaliveBudget(_window),
            lastHandshake: DateTime.utc(2026, 9, 13),
          ),
          chained: true,
          window: _window,
        ),
        isFalse,
      );
      expect(
        farEndAnswered(
          const TunnelStatistics(receivedBytes: 4096),
          chained: true,
          window: _window,
        ),
        isTrue,
      );
    });
  });

  group('the session nothing ever answered', () {
    /// XRay has no handshake: bytes out and none back is its only «no answer».
    test('asked, silent and past the window', () {
      expect(
        neverAnswered(
          const TunnelStatistics(sentBytes: 2048),
          connectedFor: _window,
          window: _window,
        ),
        isTrue,
      );
    });

    test('the window has to run out first', () {
      expect(
        neverAnswered(
          const TunnelStatistics(sentBytes: 2048),
          connectedFor: _window - _tick,
          window: _window,
        ),
        isFalse,
      );
    });

    test('an idle session is not unanswered', () {
      expect(
        neverAnswered(
          const TunnelStatistics(),
          connectedFor: _window * 3,
          window: _window,
        ),
        isFalse,
      );
    });

    test('a session whose selector answers is not called unanswered', () {
      expect(
        neverAnswered(
          const TunnelStatistics(
            sentBytes: 4096,
            receivedBytes: 500,
            selectorSentBytes: 2048,
            selectorReceivedBytes: 500,
          ),
          connectedFor: _window * 3,
          window: _window,
        ),
        isFalse,
      );
    });

    test('one answer holds for the rest of the session', () {
      expect(
        neverAnswered(
          const TunnelStatistics(sentBytes: 1 << 20, receivedBytes: 40),
          connectedFor: _window * 3,
          window: _window,
        ),
        isFalse,
      );
    });
  });
}
