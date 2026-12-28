// Talks to the real service over the real named pipe. Start the service first
// (`verqis-service.exe install` or `run`), then:
//   flutter test integration_test/service_pipe_test.dart

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

const Duration _patience = Duration(seconds: 5);

void main() {
  late ServiceClient client;
  late List<ServiceNotification> told;

  Future<void> ready(ServiceClient client) => client.statuses
      .firstWhere((status) => status == ServiceStatus.ready)
      .timeout(
        _patience,
        onTimeout: () =>
            fail('Start verqis-service.exe first, it is ${client.status}'),
      );

  setUp(() async {
    client = ServiceClient();
    told = <ServiceNotification>[];
    // Before any wait: the service sends the state as it takes a subscription.
    final listening = client.notifications.listen(told.add);
    addTearDown(listening.cancel);
    await ready(client);
  });

  tearDown(() => client.dispose());

  test('the service is reachable and speaks this protocol', () async {
    final version = await client.call(ServiceProtocol.methodVersion);
    expect(version['protocol'], ServiceProtocol.version);
    expect(version['service'], isNotEmpty);
  });

  test('the tunnel reports a state', () async {
    final status = await client.call(ServiceProtocol.methodStatus);

    expect(status['state'], isIn(_states));
    expect(status['connectedForMillis'], isA<int>());
  });

  test('a config with nothing in it is refused, not accepted', () async {
    await expectLater(
      client.call(ServiceProtocol.methodStart, <String, Object?>{
        'config': <String, Object?>{'protocol': 'awg'},
      }),
      throwsA(const ConfigFailure(ConfigFailureReason.malformed)),
    );
  });

  test('a subscriber is told the state without asking', () {
    final states = told.where(
      (notification) => notification.method == ServiceProtocol.notifyState,
    );

    expect(states, isNotEmpty, reason: 'the client was ready without a state');
    expect(states.first.params['state'], isIn(_states));
    expect(states.first.params['connectedForMillis'], isA<int>());
  });

  // Only administrators can read the log directory.
  test('the service hands over its own log', () async {
    final log = await client.call(ServiceProtocol.methodLog);

    expect(log['lines'], isA<List<Object?>>());
  });

  test('a second client is let in beside the first', () async {
    final second = ServiceClient();
    addTearDown(second.dispose);
    await ready(second);

    expect(await second.call(ServiceProtocol.methodStatus), isNotEmpty);
    expect(client.status, ServiceStatus.ready);
  });
}

/// What the service's `tunnel.State` can read.
const Set<String> _states = <String>{
  'disconnected',
  'connecting',
  'connected',
  'disconnecting',
  'reconnecting',
  'waiting',
};
