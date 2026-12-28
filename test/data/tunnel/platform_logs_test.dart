import 'package:verqis_client/data/tunnel/platform_logs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the log as one text', () {
    test('reads as the header, the own lines and then the system buffer', () {
      const logs = PlatformLogs(
        header: 'Model: SM-S938B',
        own: 'the router is up',
        system: 'GoLog: panic: runtime error',
      );

      expect(
        logs.text,
        'Model: SM-S938B\nthe router is up\nLOGCAT:\nGoLog: panic: runtime error',
      );
    });

    test('leaves out what is empty', () {
      expect(const PlatformLogs(own: 'service is up').text, 'service is up');
      expect(PlatformLogs.none.text, isEmpty);
    });
  });
}
