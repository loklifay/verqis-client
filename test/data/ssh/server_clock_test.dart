import 'package:verqis_client/data/ssh/server_clock.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_ssh_session.dart';

void main() {
  late FakeSshSession session;

  setUp(() => session = FakeSshSession());

  test('the drift is taken against the middle of the round trip', () async {
    session.answer(serverClockCommand, stdout: '1764252000\n');
    final readings = [
      DateTime.utc(2025, 11, 27, 13, 59, 50),
      DateTime.utc(2025, 11, 27, 14, 0, 10),
    ];

    final skew = await readServerClockSkew(
      session,
      now: () => readings.removeAt(0),
    );

    expect(skew, Duration.zero);
  });

  test('a server ahead of the device reads as a positive drift', () async {
    session.answer(serverClockCommand, stdout: '1764259200\n');
    final device = DateTime.utc(2025, 11, 27, 14);

    expect(
      await readServerClockSkew(session, now: () => device),
      const Duration(hours: 2),
    );
  });

  test('a host that prints no number gives no drift', () async {
    session.answer(serverClockCommand, stdout: 'date: invalid option\n');

    expect(await readServerClockSkew(session), isNull);
  });
}
