import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/home/next_attempt_providers.dart';

import '../../data/desktop/test_service.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTunnelChannel channel;
  late ProviderContainer container;

  setUp(() {
    channel = FakeTunnelChannel();
    container = ProviderContainer(
      overrides: TestService(channel: channel).overrides,
    );
    container.listen(nextAttemptProvider, (_, _) {});
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  ServiceAttemptController service() =>
      container.read(serviceAttemptControllerProvider.notifier);
  WalkAttemptController walk() =>
      container.read(walkAttemptControllerProvider.notifier);
  NextAttempt? next() => container.read(nextAttemptProvider);

  test('the sooner of the service and the walk is the next try', () {
    service().report(
      const Duration(seconds: 45),
      wait: const Duration(minutes: 1),
    );
    expect(next()?.wait, const Duration(minutes: 1));

    walk().report(const Duration(seconds: 2));
    expect(next()?.wait, const Duration(seconds: 2));

    walk().report(null);
    service().report(null);
    expect(next(), isNull);
  });

  test('a window opened midway knows how much of the wait is gone', () {
    service().report(
      const Duration(seconds: 15),
      wait: const Duration(minutes: 1),
    );

    expect(next()?.share, closeTo(0.25, 0.01));
  });

  test('a pause and a tunnel on its way have no next try to show', () async {
    service().report(const Duration(seconds: 45));

    container
        .read(pausedUntilControllerProvider.notifier)
        .report(const Duration(minutes: 5));
    expect(next(), isNull);

    container.read(pausedUntilControllerProvider.notifier).report(null);
    channel.emitStatus(
      ConnectionStatus.connecting,
      retryLeft: const Duration(seconds: 45),
    );
    await pumpEventQueue();
    expect(next(), isNull);
  });

  test('a start the service tries again on the network it waited for has '
      'one', () async {
    channel.emitStatus(
      ConnectionStatus.connecting,
      stage: ConnectingStage.waitingForNetwork,
    );
    await pumpEventQueue();
    expect(next(), isNull);

    channel.emitStatus(
      ConnectionStatus.connecting,
      stage: ConnectingStage.waitingForNetwork,
      retryLeft: const Duration(seconds: 20),
      retryWait: const Duration(seconds: 30),
    );
    await pumpEventQueue();
    expect(next()?.wait, const Duration(seconds: 30));
  });
}
