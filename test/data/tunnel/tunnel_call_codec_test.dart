import 'package:verqis_client/data/tunnel/tunnel_call_codec.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/port_range.dart';
import 'package:verqis_client/domain/server/traffic_cover.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('what a running tunnel is told about its entrance', () {
    test('a plan travels in seconds under the names the service reads', () {
      expect(
        encodePortHoppingCall(
          const PortHoppingPlan(
            ports: PortRange(30000, 30100),
            minPeriod: Duration(seconds: 30),
            maxPeriod: Duration(minutes: 2),
            settleFor: Duration(seconds: 5),
          ),
        ),
        {
          'from': 30000,
          'to': 30100,
          'minPeriod': 30,
          'maxPeriod': 120,
          'settleFor': 5,
        },
      );
    });

    /// «Stop hopping» has no call of its own.
    test('no plan is an empty band rather than an absent key', () {
      expect(encodePortHoppingCall(null), {
        'from': 0,
        'to': 0,
        'minPeriod': 0,
        'maxPeriod': 0,
        'settleFor': 0,
      });
    });
  });

  group('what a running tunnel is told to send into the silence', () {
    test('a profile travels in milliseconds, targets as they were given', () {
      expect(
        encodeTrafficCoverCall(
          const TrafficCover(
            mode: CoverMode.quiet,
            minSize: 128,
            maxSize: 1024,
            minPeriod: Duration(milliseconds: 150),
            maxPeriod: Duration(milliseconds: 850),
            quietFor: Duration(seconds: 2),
          ),
          const ['10.8.1.1', '10.8.1.2'],
        ),
        {
          'mode': 'quiet',
          'minSize': 128,
          'maxSize': 1024,
          'minPeriod': 150,
          'maxPeriod': 850,
          'quietFor': 2000,
          'targets': ['10.8.1.1', '10.8.1.2'],
        },
      );
    });

    test('the quiet window travels whatever the mode', () {
      expect(
        encodeTrafficCoverCall(const TrafficCover(mode: CoverMode.steady), [
          '10.8.1.1',
        ])['quietFor'],
        TrafficCover.defaultQuietFor.inMilliseconds,
      );
    });

    test('no profile is an empty mode rather than an absent key', () {
      expect(encodeTrafficCoverCall(null, const []), {
        'mode': '',
        'minSize': 0,
        'maxSize': 0,
        'minPeriod': 0,
        'maxPeriod': 0,
        'quietFor': 0,
        'targets': <String>[],
      });
    });
  });
}
