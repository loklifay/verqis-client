import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/diagnostics/platform_diagnostics.dart';
import 'package:verqis_client/data/diagnostics/platform_half.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tunnel/fake_tunnel_channel.dart';

void main() {
  test('the log is read even when the platform half does not answer', () async {
    final channel = FakeTunnelChannel()
      ..diagnosticsError = StateError('no service')
      ..logText = 'engine up';

    final native = await readPlatformHalf(channel, logging: true);

    expect(native.platform, same(PlatformDiagnostics.none));
    expect(native.logs?.own, 'engine up');
  });

  test('a log that could not be read is told from an empty one', () async {
    final channel = FakeTunnelChannel();
    final empty = await readPlatformHalf(channel, logging: true);
    channel.logsFailure = const TunnelFailure(
      TunnelFailureReason.serviceUnavailable,
    );
    final refused = await readPlatformHalf(channel, logging: true);

    expect(empty.logs?.own, isEmpty);
    expect(refused.logs, isNull);
  });

  test('the log is left alone while logging is off', () async {
    final channel = FakeTunnelChannel()..logText = 'engine up';

    final native = await readPlatformHalf(channel, logging: false);

    expect(native.logs?.own, isEmpty);
  });
}
