import 'dart:async';

import 'package:dartssh2/src/ssh_keepalive.dart';
import 'package:test/test.dart';

void main() {
  group('SSHKeepAlive', () {
    test('calls ping at specified interval', () async {
      var pingCount = 0;
      final completer = Completer<void>();

      final keepAlive = SSHKeepAlive(
        interval: const Duration(milliseconds: 10),
        ping: () async {
          pingCount++;
          if (pingCount >= 3) {
            completer.complete();
          }
        },
      );

      keepAlive.start();
      await completer.future;
      keepAlive.stop();

      expect(pingCount, greaterThanOrEqualTo(3));
    });

    test('prevents overlapping pings', () async {
      final pings = <Completer<void>>[];
      final keepAlive = SSHKeepAlive(
        interval: const Duration(seconds: 10),
        ping: () {
          pings.add(Completer<void>());
          return pings.last.future;
        },
      );
      final timers = <_ManualTimer>[];
      runZoned(
        keepAlive.start,
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer: (self, parent, zone, interval, callback) {
            timers.add(_ManualTimer(interval, callback));
            return timers.last;
          },
        ),
      );
      final timer = timers.single;
      expect(timer.interval, const Duration(seconds: 10));

      timer.fire();
      timer.fire();
      timer.fire();
      expect(pings, hasLength(1));

      pings.single.complete();
      await pumpEventQueue();
      expect(pings, hasLength(1));
      timer.fire();
      expect(pings, hasLength(2));

      pings.last.complete();
      await pumpEventQueue();
      keepAlive.stop();
      timer.fire();
      expect(pings, hasLength(2));
    });

    test('handles ping errors and resets isPinging status', () async {
      var pingCount = 0;
      final completer = Completer<void>();

      final keepAlive = SSHKeepAlive(
        interval: const Duration(milliseconds: 10),
        ping: () async {
          pingCount++;
          if (pingCount == 1) {
            throw Exception('ping failed');
          }
          if (pingCount == 2) {
            completer.complete();
          }
        },
      );

      keepAlive.start();
      await completer.future;
      keepAlive.stop();

      expect(pingCount, equals(2));
    });
  });
}

/// A periodic timer that goes off only when the test says so.
class _ManualTimer implements Timer {
  _ManualTimer(this.interval, this._callback);

  final Duration interval;
  final void Function(Timer timer) _callback;

  @override
  bool isActive = true;

  @override
  int tick = 0;

  void fire() {
    if (!isActive) return;
    tick++;
    _callback(this);
  }

  @override
  void cancel() => isActive = false;
}
