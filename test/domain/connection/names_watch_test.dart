import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/names_watch.dart';
import 'package:flutter_test/flutter_test.dart';

final DateTime _start = DateTime(2026, 12, 12, 12);

TunnelStatistics _sample({
  required int asked,
  required int failed,
  required int received,
}) => TunnelStatistics(
  resolverQueries: asked,
  resolverFailed: failed,
  receivedBytes: received,
);

NamesWatch _after(
  List<(int seconds, int asked, int failed, int received)> samples,
) {
  var watch = const NamesWatch();
  for (final (seconds, asked, failed, received) in samples) {
    watch = watch.withSample(
      _sample(asked: asked, failed: failed, received: received),
      _start.add(Duration(seconds: seconds)),
    );
  }
  return watch;
}

void main() {
  group('NamesWatch', () {
    test('names failing while the tunnel carries are degraded', () {
      final watch = _after([(0, 10, 0, 1000), (10, 20, 4, 5000)]);

      expect(watch.degraded, isTrue);
      expect(watch.recent, (asked: 10, failed: 4));
      expect(watch.episodes, 1);
    });

    test('failures with nothing arriving are the tunnel, not the resolver', () {
      final watch = _after([(0, 10, 0, 1000), (10, 20, 6, 1000)]);

      expect(watch.degraded, isFalse);
    });

    test('a few failures or a small share of them are not degraded', () {
      expect(_after([(0, 0, 0, 0), (10, 10, 2, 900)]).degraded, isFalse);
      expect(_after([(0, 0, 0, 0), (10, 100, 3, 900)]).degraded, isFalse);
    });

    test('failures older than the window stop counting', () {
      final watch = _after([
        (0, 10, 0, 1000),
        (10, 20, 5, 2000),
        (45, 40, 5, 9000),
      ]);

      expect(watch.degraded, isFalse);
      expect(watch.episodes, 1);
    });

    test('counters that start over begin a new watch', () {
      final watch = _after([(0, 50, 20, 9000), (5, 2, 0, 100)]);

      expect(watch.degraded, isFalse);
      expect(watch.recent, (asked: 0, failed: 0));
    });

    test('each turn to degraded is one more episode', () {
      final watch = _after([
        (0, 10, 0, 1000),
        (10, 20, 5, 2000),
        (12, 22, 6, 2500),
        (60, 40, 6, 9000),
        (70, 50, 12, 9500),
      ]);

      expect(watch.degraded, isTrue);
      expect(watch.episodes, 2);
    });
  });
}
