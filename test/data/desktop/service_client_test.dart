import 'dart:async';
import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

import '../until.dart';
import 'fake_service.dart';

const Duration _retry = Duration(milliseconds: 20);

/// Shortened so a silent service costs the suite milliseconds.
const Duration _deadline = Duration(milliseconds: 50);

const Duration _patience = Duration(seconds: 10);

void main() {
  late FakeService service;

  setUp(() => service = FakeService());

  ServiceClient clientOf(FakeService service) =>
      ServiceClient(service.connect, _retry);

  Future<void> settle(ServiceClient client, ServiceStatus expected) async {
    await client.statuses
        .firstWhere((status) => status == expected)
        .timeout(
          _patience,
          onTimeout: () =>
              fail('The client stayed ${client.status}, expected $expected'),
        );
    expect(client.status, expected);
  }

  group('finding the service', () {
    test('an absent service is asked for less and less often', () async {
      var attempts = 0;
      final elapsed = Stopwatch()..start();
      final client = ServiceClient(() async {
        attempts++;
        throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
      }, _retry);
      addTearDown(client.dispose);

      await until('the fourth attempt', () => attempts >= 4);

      expect(elapsed.elapsed, greaterThanOrEqualTo(_retry * 6));
    });

    test('a service that answers makes the client ready', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);

      await settle(client, ServiceStatus.ready);
      expect(service.sockets, hasLength(2));
    });

    test('the events socket subscribes, the call socket does not', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);

      expect(service.sockets.map((socket) => socket.subscribed), <bool>[
        false,
        true,
      ]);
    });

    test('a service with an older protocol is outdated, not ready', () async {
      service = FakeService(protocol: ServiceProtocol.version - 1);
      final client = clientOf(service);
      addTearDown(client.dispose);

      await settle(client, ServiceStatus.outdated);
      await expectLater(
        client.call(ServiceProtocol.methodStatus),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceOutdated)),
      );
    });

    // An installer replaces both files under a running window.
    test(
      'a service with a newer protocol says the window is the old one',
      () async {
        service = FakeService(protocol: ServiceProtocol.version + 1);
        final client = clientOf(service);
        addTearDown(client.dispose);

        await settle(client, ServiceStatus.newer);
        await expectLater(
          client.call(ServiceProtocol.methodStatus),
          throwsA(const TunnelFailure(TunnelFailureReason.applicationOutdated)),
        );
      },
    );

    test('a subscription the service does not answer is not ready', () async {
      service.unanswered.add(ServiceProtocol.methodSubscribe);
      final client = ServiceClient(service.connect, _retry, _deadline);
      addTearDown(client.dispose);
      final statuses = <ServiceStatus>[];
      client.statuses.listen(statuses.add);

      await service.heard(ServiceProtocol.methodSubscribe);
      await Future<void>.delayed(_deadline * 2);
      expect(statuses, isNot(contains(ServiceStatus.ready)));

      service.unanswered.clear();
      await settle(client, ServiceStatus.ready);
    });

    test('a subscription the service refuses is not ready until it is taken '
        'again', () async {
      service.refuseNextSubscription = true;
      final client = clientOf(service);
      addTearDown(client.dispose);
      final statuses = <ServiceStatus>[];
      client.statuses.listen(statuses.add);

      await settle(client, ServiceStatus.ready);

      expect(
        service.requests.where(
          (request) => request['method'] == ServiceProtocol.methodSubscribe,
        ),
        hasLength(2),
      );
      expect(service.sockets.where((socket) => !socket.closed), hasLength(2));
    });

    test('a wish changed while the first subscription is on its way reaches '
        'the service', () async {
      service.unanswered.add(ServiceProtocol.methodSubscribe);
      final client = clientOf(service);
      addTearDown(client.dispose);
      await service.heard(ServiceProtocol.methodSubscribe);

      final wish = client.wantStatistics(wanted: true);
      service.release();
      await settle(client, ServiceStatus.ready);
      await wish;
      await until('the samples', () => service.wantsStatistics);

      expect(service.wantsStatistics, isTrue);
      expect(
        service.sockets.where((socket) => socket.subscribed && !socket.closed),
        hasLength(1),
      );
    });

    test('a service installed while the app runs is picked up', () async {
      service.running = false;
      var refused = 0;
      final client = ServiceClient(() {
        if (!service.running) refused++;
        return service.connect();
      }, _retry);
      addTearDown(client.dispose);
      await until('a refused connection', () => refused > 0);
      expect(client.status, ServiceStatus.unavailable);

      service.running = true;

      await settle(client, ServiceStatus.ready);
    });

    test('the status stream repeats what the client says', () async {
      service.running = false;
      final client = clientOf(service);
      addTearDown(client.dispose);
      final seen = <ServiceStatus>[];
      client.statuses.listen(seen.add);

      service.running = true;
      await settle(client, ServiceStatus.ready);

      expect(seen, [ServiceStatus.unavailable, ServiceStatus.ready]);
    });
  });

  group('a service replaced under the window', () {
    test('a subscription is not taken from a service that was not asked its '
        'protocol', () async {
      final replacing = FakeService(protocol: ServiceProtocol.version + 1);
      var opened = 0;
      final client = ServiceClient(
        () => opened++ == 0 ? service.connect() : replacing.connect(),
        _retry,
      );
      addTearDown(client.dispose);
      final statuses = <ServiceStatus>[];
      client.statuses.listen(statuses.add);

      await settle(client, ServiceStatus.newer);

      expect(statuses, isNot(contains(ServiceStatus.ready)));
      expect(
        replacing.requests.map((request) => request['method']),
        isNot(contains(ServiceProtocol.methodSubscribe)),
      );
    });

    test('a call aside does not reach a service that speaks another '
        'protocol', () async {
      final replacing = FakeService(protocol: ServiceProtocol.version + 1);
      var current = service;
      final client = ServiceClient(() => current.connect(), _retry);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      current = replacing;

      await expectLater(
        client.callAside(
          ServiceProtocol.methodStart,
          const <String, Object?>{},
          deadline: const Duration(seconds: 5),
        ),
        throwsA(const TunnelFailure(TunnelFailureReason.applicationOutdated)),
      );

      expect(
        replacing.requests.map((request) => request['method']),
        isNot(contains(ServiceProtocol.methodStart)),
      );
      await settle(client, ServiceStatus.newer);
    });

    /// A call waits behind a replacement of the call socket while both
    /// connections move on to [replacing].
    Future<void> movedOnto(
      FakeService replacing,
      ServiceStatus expected,
    ) async {
      final replacement = Completer<void>();
      var connects = 0;
      final client = ServiceClient(() async {
        final number = ++connects;
        if (number == 3) await replacement.future;
        return (number <= 3 ? service : replacing).connect();
      }, _retry);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      service.sockets.first.die();
      final failed = expectLater(
        client.call(ServiceProtocol.methodStatus),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );
      final waiting = expectLater(
        client.call(ServiceProtocol.methodPause),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );
      await until('connection 3', () => connects == 3);

      service.sockets[1].die();
      await until('connection 4', () => connects >= 4);
      replacement.complete();
      await failed;
      await waiting;
      await settle(client, expected);

      expect(
        replacing.requests.map((request) => request['method']),
        isNot(contains(ServiceProtocol.methodPause)),
      );
    }

    test('a call still waiting for its turn does not reach a service that '
        'speaks another protocol', () async {
      await movedOnto(
        FakeService(protocol: ServiceProtocol.version + 1),
        ServiceStatus.newer,
      );
    });

    test('a call still waiting for its turn does not reach the service that '
        'came after', () async {
      await movedOnto(FakeService(), ServiceStatus.ready);
    });
  });

  group('calls', () {
    test('a result comes back to the caller that asked for it', () async {
      service.state = <String, Object?>{
        'state': 'connected',
        'connectedForMillis': 4200,
      };
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);

      expect(await client.call(ServiceProtocol.methodStatus), <String, Object?>{
        'state': 'connected',
        'connectedForMillis': 4200,
      });
    });

    test('calls are answered in order and never mixed up', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);

      await Future.wait(<Future<void>>[
        client.call(ServiceProtocol.methodStop),
        client.call(ServiceProtocol.methodStop),
        client.call(ServiceProtocol.methodStatus),
      ]);

      final identifiers = service.requests
          .map((request) => request['id'])
          .toList();
      expect(identifiers, identifiers.toSet().toList());
    });

    test('an error code becomes the failure it stands for', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);

      service.nextError = const ServiceError(
        ServiceErrorCode.invalidConfig,
        'invalid_config',
      );

      await expectLater(
        client.call(ServiceProtocol.methodStart),
        throwsA(const ConfigFailure(ConfigFailureReason.malformed)),
      );
    });

    test('a code this build does not know means an outdated service', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);

      service.nextError = const ServiceError(99, 'from_the_future');

      await expectLater(
        client.call(ServiceProtocol.methodStart),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceOutdated)),
      );
    });

    test('a call that is never answered gives up and lets the next one '
        'through', () async {
      final client = ServiceClient(service.connect, _retry, _deadline);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      service.silent = true;

      await expectLater(
        client.call(ServiceProtocol.methodStop),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );

      service.silent = false;
      await settle(client, ServiceStatus.ready);
      expect(await client.call(ServiceProtocol.methodStatus), isNotNull);
    });

    test('a call that is never answered keeps the service ready', () async {
      final client = ServiceClient(service.connect, _retry, _deadline);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      final statuses = <ServiceStatus>[];
      final listening = client.statuses.listen(statuses.add);
      addTearDown(listening.cancel);
      service.silent = true;

      await expectLater(
        client.call(ServiceProtocol.methodStop),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );

      expect(statuses, isNot(contains(ServiceStatus.unavailable)));
      service.silent = false;
      expect(await client.call(ServiceProtocol.methodStatus), isNotNull);
    });

    test('a call socket that takes no write is replaced while the events '
        'socket lives', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      service.sockets.first.die();

      await expectLater(
        client.call(ServiceProtocol.methodStatus),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );

      expect(client.status, ServiceStatus.ready);
      expect(await client.call(ServiceProtocol.methodStatus), isNotNull);
      expect(service.sockets, hasLength(3));
      expect(service.sockets[1].closed, isFalse);
      expect(
        service.requests.where(
          (request) => request['method'] == ServiceProtocol.methodStatus,
        ),
        hasLength(1),
        reason: 'the failed call is not sent again',
      );
    });

    test('a call socket that takes no write and cannot be replaced makes the '
        'service unavailable', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      service.sockets.first.die();
      service.running = false;

      await expectLater(
        client.call(ServiceProtocol.methodStatus),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );

      expect(client.status, ServiceStatus.unavailable);
      service.running = true;
      await settle(client, ServiceStatus.ready);
      expect(await client.call(ServiceProtocol.methodStatus), isNotNull);
    });

    test('a replacement that fails after the events socket ended leaves the '
        'reconnection alone', () async {
      final replacement = Completer<void>();
      var connects = 0;
      final client = ServiceClient(() async {
        if (++connects == 3) await replacement.future;
        return service.connect();
      }, _retry);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      service.sockets.first.die();

      final failed = client.call(ServiceProtocol.methodStatus);
      await until('connection 3', () => connects == 3);
      service.sockets[1].die();
      await until('connection 4', () => connects >= 4);
      replacement.completeError(
        const TunnelFailure(TunnelFailureReason.serviceUnavailable),
      );

      await expectLater(
        failed,
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );
      await settle(client, ServiceStatus.ready);
      expect(connects, 5, reason: 'the reconnection under way went through');
      expect(await client.call(ServiceProtocol.methodStatus), isNotNull);
    });

    test('a call aside goes on a connection of its own', () async {
      service.state = <String, Object?>{'state': 'disconnected'};
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      final opened = service.sockets.length;

      expect(
        await client.callAside(
          ServiceProtocol.methodStatus,
          const <String, Object?>{},
          deadline: const Duration(seconds: 5),
        ),
        <String, Object?>{'state': 'disconnected'},
      );
      expect(service.sockets, hasLength(opened + 1));
      expect(
        service.sockets.first.written,
        isNot(contains(contains(ServiceProtocol.methodStatus))),
        reason: 'the shared connection carried nothing of it',
      );
    });

    test('a call aside that is never answered leaves the shared one '
        'alone', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      service.silent = true;

      await expectLater(
        client.callAside(
          ServiceProtocol.methodStatus,
          const <String, Object?>{},
          deadline: _deadline,
        ),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );
      expect(client.status, ServiceStatus.ready);

      service.silent = false;
      expect(await client.call(ServiceProtocol.methodStatus), isNotNull);
    });

    test('a call aside its caller ends hangs up at once', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      service.silent = true;
      final until = Completer<void>();

      final answer = client.callAside(
        ServiceProtocol.methodStatus,
        const <String, Object?>{},
        deadline: const Duration(seconds: 30),
        until: until.future,
      );
      await pumpEventQueue();
      until.complete();

      expect(await answer, isEmpty);
      expect(service.sockets.last.closed, isTrue);
      expect(client.status, ServiceStatus.ready);
    });

    test('a request past the line the service reads is refused unwritten, '
        'counted in bytes', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      final room =
          ServiceProtocol.maxMessageBytes -
          1 -
          utf8
              .encode(
                encodeServiceRequest(1, ServiceProtocol.methodStart, {
                  'rules': '',
                }),
              )
              .length;
      Future<Map<String, Object?>> startAside(String rules) => client.callAside(
        ServiceProtocol.methodStart,
        {'rules': rules},
        deadline: const Duration(seconds: 5),
      );

      expect(await startAside('x' * room), isNotNull);
      expect(
        service.sockets.last.written.last,
        contains(ServiceProtocol.methodStart),
      );

      await expectLater(
        startAside('${'x' * (room - 1)}ж'),
        throwsA(const TunnelFailure(TunnelFailureReason.requestTooLarge)),
      );
      expect(
        service.sockets.last.written,
        isNot(contains(contains(ServiceProtocol.methodStart))),
      );
    });

    test('a request past the line the service reads keeps the connections '
        'there are', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      final opened = service.sockets.length;

      await expectLater(
        client.call(ServiceProtocol.methodStart, {
          'rules': 'x' * ServiceProtocol.maxMessageBytes,
        }),
        throwsA(const TunnelFailure(TunnelFailureReason.requestTooLarge)),
      );
      await pumpEventQueue();

      expect(client.status, ServiceStatus.ready);
      expect(service.sockets, hasLength(opened));
      expect(service.sockets.where((socket) => socket.closed), isEmpty);
      expect(await client.call(ServiceProtocol.methodStatus), isNotNull);
    });

    test('a call aside its caller ends while the connection opens is never '
        'written', () async {
      Completer<void>? opening;
      final client = ServiceClient(() async {
        await opening?.future;
        return service.connect();
      }, _retry);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      final held = opening = Completer<void>();
      final until = Completer<void>();

      final answer = client.callAside(
        ServiceProtocol.methodStatus,
        const <String, Object?>{},
        deadline: const Duration(seconds: 30),
        until: until.future,
      );
      await pumpEventQueue();
      until.complete();

      expect(await answer, isEmpty);
      held.complete();
      await pumpEventQueue();

      expect(service.sockets.last.written, isEmpty);
      expect(service.sockets.last.closed, isTrue);
    });

    test('a call aside whose connection opens past its deadline is never '
        'written', () async {
      Completer<void>? opening;
      final client = ServiceClient(() async {
        await opening?.future;
        return service.connect();
      }, _retry);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      final held = opening = Completer<void>();

      await expectLater(
        client.callAside(
          ServiceProtocol.methodStatus,
          const <String, Object?>{},
          deadline: _deadline,
        ),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );
      held.complete();
      await pumpEventQueue();

      expect(service.sockets.last.written, isEmpty);
      expect(service.sockets.last.closed, isTrue);
    });

    test('a call without a service fails instead of hanging', () async {
      service.running = false;
      final client = clientOf(service);
      addTearDown(client.dispose);

      await expectLater(
        client.call(ServiceProtocol.methodStop),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );
    });

    test('a call whose connection ends before the answer fails at once and '
        'the client finds the service again', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      service.unanswered.add(ServiceProtocol.methodStop);

      final stopping = client.call(ServiceProtocol.methodStop);
      await service.heard(ServiceProtocol.methodStop);
      service.die();

      await expectLater(
        stopping.timeout(const Duration(seconds: 2)),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );

      service.running = true;
      await settle(client, ServiceStatus.ready);
      expect(await client.call(ServiceProtocol.methodStatus), isNotNull);
    });
  });

  group('events', () {
    test('a notification reaches the stream', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);

      final notifications = <ServiceNotification>[];
      client.notifications.listen(notifications.add);
      service.notify(ServiceProtocol.notifyStatistics, <String, Object?>{
        'rxBytes': 10,
        'txBytes': 20,
      });
      await until('the notification', () => notifications.isNotEmpty);

      expect(notifications.single.method, ServiceProtocol.notifyStatistics);
      expect(notifications.single.params['rxBytes'], 10);
    });

    test(
      'a service that dies mid session leaves the client unavailable',
      () async {
        final client = clientOf(service);
        addTearDown(client.dispose);
        await settle(client, ServiceStatus.ready);
        final seen = <ServiceStatus>[];
        client.statuses.listen(seen.add);
        await pumpEventQueue();
        expect(seen, [ServiceStatus.ready]);

        service.die();
        await settle(client, ServiceStatus.unavailable);

        expect(seen, [ServiceStatus.ready, ServiceStatus.unavailable]);
      },
    );

    test('the samples are turned on while the session runs', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      expect(service.wantsStatistics, isFalse);

      await client.wantStatistics(wanted: true);

      expect(service.wantsStatistics, isTrue);
    });

    test('the samples reach the stream once they are asked for', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);

      final notifications = <ServiceNotification>[];
      client.notifications.listen(notifications.add);
      await client.wantStatistics(wanted: true);
      service.notify(ServiceProtocol.notifyStatistics, <String, Object?>{
        'rxBytes': 1,
        'txBytes': 2,
      });
      await until('the samples', () => notifications.isNotEmpty);
      await pumpEventQueue();

      expect(
        notifications
            .where(
              (notification) =>
                  notification.method == ServiceProtocol.notifyStatistics,
            )
            .length,
        1,
      );
    });

    test('an error still unread when the samples are asked for reaches the '
        'stream once', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      final errors = <ServiceNotification>[];
      client.notifications
          .where((notification) {
            return notification.method == ServiceProtocol.notifyError;
          })
          .listen(errors.add);

      final events = service.sockets[1]..holdReads();
      service.notify(ServiceProtocol.notifyError, <String, Object?>{
        'reason': 'start_failed',
      });
      await client.wantStatistics(wanted: true);
      events.releaseReads();
      await until('the error', () => errors.isNotEmpty);
      await pumpEventQueue();

      expect(service.wantsStatistics, isTrue);
      expect(errors, hasLength(1));
    });

    test('the samples are asked for on the call connection, the events one '
        'staying open', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);

      await client.wantStatistics(wanted: true);

      expect(service.wantsStatistics, isTrue);
      expect(service.sockets, hasLength(2));
      expect(service.sockets.where((socket) => socket.closed), isEmpty);
      expect(
        service.sockets[0].written.map(
          (line) => (jsonDecode(line) as Map<String, Object?>)['method'],
        ),
        contains(ServiceProtocol.methodSubscriptionStatistics),
      );
    });

    test('a change the service refused is tried again by itself', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);

      service.nextError = const ServiceError(-32602, 'invalid_params');
      await client.wantStatistics(wanted: true);
      expect(service.wantsStatistics, isFalse);
      await until('the samples', () => service.wantsStatistics);

      expect(service.wantsStatistics, isTrue);
      expect(client.status, ServiceStatus.ready);
    });

    for (final wanted in [true, false]) {
      test(
        'a change made to samples ${wanted ? 'on' : 'off'} without an answer '
        'is taken back once unwanted',
        () async {
          final client = ServiceClient(service.connect, _retry, _deadline);
          addTearDown(client.dispose);
          await settle(client, ServiceStatus.ready);
          await client.wantStatistics(wanted: !wanted);
          service.unanswered.add(ServiceProtocol.methodSubscriptionStatistics);

          final lost = client.wantStatistics(wanted: wanted);
          await until(
            'the change',
            () => service.requests.any(
              (request) => switch (request) {
                {
                  'method': ServiceProtocol.methodSubscriptionStatistics,
                  'params': {'statistics': final bool asked},
                } =>
                  asked == wanted,
                _ => false,
              },
            ),
          );
          service
            ..wantsStatistics = wanted
            ..unanswered.clear();
          await Future.wait([lost, client.wantStatistics(wanted: !wanted)]);

          expect(service.wantsStatistics, !wanted);
          expect(client.status, ServiceStatus.ready);
          expect(
            service.sockets.where((socket) => socket.subscribed),
            hasLength(1),
          );
        },
      );
    }

    group('a service that predates changing a subscription in place', () {
      setUp(() => service = FakeService(changesStatistics: false));

      test('a subscription that could not be written keeps the connection there was', () async {
        final client = clientOf(service);
        addTearDown(client.dispose);
        await settle(client, ServiceStatus.ready);
        final statuses = <ServiceStatus>[];
        client.statuses.listen(statuses.add);

        service.refuseNextWrite = true;
        await client.wantStatistics(wanted: true);
        service.die();
        await settle(client, ServiceStatus.unavailable);

        expect(statuses.first, ServiceStatus.ready);
        expect(
          statuses.where((status) => status == ServiceStatus.unavailable),
          hasLength(1),
          reason: 'only the service going away, not the failed swap',
        );
      });

      test(
        'a subscription that could not be written is tried again by itself',
        () async {
          final client = clientOf(service);
          addTearDown(client.dispose);
          await settle(client, ServiceStatus.ready);
          final statuses = <ServiceStatus>[];
          client.statuses.listen(statuses.add);

          service.refuseNextWrite = true;
          await client.wantStatistics(wanted: true);
          await until('the samples', () => service.wantsStatistics);

          expect(service.wantsStatistics, isTrue);
          expect(statuses, isNot(contains(ServiceStatus.unavailable)));
        },
      );

      test('a subscription whose connection ends before the answer keeps the '
          'connection there was', () async {
        final client = clientOf(service);
        addTearDown(client.dispose);
        await settle(client, ServiceStatus.ready);
        final statuses = <ServiceStatus>[];
        client.statuses.listen(statuses.add);
        final notifications = <ServiceNotification>[];
        client.notifications.listen(notifications.add);

        service.endNextSubscription = true;
        await client.wantStatistics(wanted: true);
        service.notify(ServiceProtocol.notifyStatistics, <String, Object?>{
          'rxBytes': 1,
          'txBytes': 2,
        });
        await until(
          'the samples',
          () => notifications.any(
            (notification) =>
                notification.method == ServiceProtocol.notifyStatistics,
          ),
        );
        await pumpEventQueue();

        expect(statuses, isNot(contains(ServiceStatus.unavailable)));
      });

      test('a subscription the service does not answer keeps the connection '
          'there was', () async {
        final client = ServiceClient(service.connect, _retry, _deadline);
        addTearDown(client.dispose);
        await settle(client, ServiceStatus.ready);
        final statuses = <ServiceStatus>[];
        client.statuses.listen(statuses.add);

        service.silent = true;
        await client.wantStatistics(wanted: true);
        service.silent = false;
        final answer = await client.call(ServiceProtocol.methodStatus);

        expect(answer['state'], 'disconnected');
        expect(statuses, isNot(contains(ServiceStatus.unavailable)));
      });

      test(
        'the state sent with a new subscription reaches the stream',
        () async {
          final client = clientOf(service);
          addTearDown(client.dispose);
          await settle(client, ServiceStatus.ready);
          final notifications = <ServiceNotification>[];
          client.notifications.listen(notifications.add);

          await client.wantStatistics(wanted: true);
          await until(
            'the state',
            () => notifications.any(
              (notification) =>
                  notification.method == ServiceProtocol.notifyState,
            ),
          );
        },
      );

      test('a state the old subscription brought during a swap is not followed '
          'by the older one the new subscription started with', () async {
        final client = clientOf(service);
        addTearDown(client.dispose);
        await settle(client, ServiceStatus.ready);
        final states = <Object?>[];
        client.notifications
            .where((notification) {
              return notification.method == ServiceProtocol.notifyState;
            })
            .listen((notification) => states.add(notification.params['state']));

        service.unanswered.add(ServiceProtocol.methodSubscribe);
        final wish = client.wantStatistics(wanted: true);
        await until(
          'the second subscription',
          () => service.sockets.length == 3 && service.sockets[2].subscribed,
        );
        service.sockets[2].push(
          jsonEncode(<String, Object?>{
            'jsonrpc': '2.0',
            'method': ServiceProtocol.notifyState,
            'params': <String, Object?>{'state': 'connecting'},
          }),
        );
        service.notify(ServiceProtocol.notifyState, <String, Object?>{
          'state': 'connected',
        });
        await pumpEventQueue();
        service.release();
        await wish;
        await pumpEventQueue();

        expect(states.last, 'connected');
        expect(
          states.skipWhile((state) => state != 'connected'),
          isNot(contains('connecting')),
        );
      });

      test('a state the connection lost during a swap brought is not followed '
          'after the next connection told its own', () async {
        final client = clientOf(service);
        addTearDown(client.dispose);
        await settle(client, ServiceStatus.ready);
        final states = <Object?>[];
        client.notifications
            .where((notification) {
              return notification.method == ServiceProtocol.notifyState;
            })
            .listen((notification) => states.add(notification.params['state']));

        service.unanswered.add(ServiceProtocol.methodSubscribe);
        final wish = client.wantStatistics(wanted: true);
        await until(
          'the second subscription',
          () => service.sockets.length == 3 && service.sockets[2].subscribed,
        );
        service.sockets[1].push(
          jsonEncode(<String, Object?>{
            'jsonrpc': '2.0',
            'method': ServiceProtocol.notifyState,
            'params': <String, Object?>{'state': 'connecting'},
          }),
        );
        await pumpEventQueue();
        service.unanswered.remove(ServiceProtocol.methodSubscribe);
        service.state = <String, Object?>{'state': 'connected'};
        service.sockets[0].die();
        service.sockets[1].die();
        await settle(client, ServiceStatus.unavailable);
        await settle(client, ServiceStatus.ready);
        await pumpEventQueue();
        expect(states.last, 'connected');

        service.release();
        await wish;
        await pumpEventQueue();

        expect(states.last, 'connected');
      });

      test('an error both subscriptions brought during a swap reaches the '
          'stream once', () async {
        final client = clientOf(service);
        addTearDown(client.dispose);
        await settle(client, ServiceStatus.ready);
        final errors = <ServiceNotification>[];
        client.notifications
            .where((notification) {
              return notification.method == ServiceProtocol.notifyError;
            })
            .listen(errors.add);

        service.unanswered.add(ServiceProtocol.methodSubscribe);
        final wish = client.wantStatistics(wanted: true);
        await until(
          'the second subscription',
          () => service.sockets.length == 3 && service.sockets[2].subscribed,
        );
        service.notify(ServiceProtocol.notifyError, <String, Object?>{
          'reason': 'start_failed',
        });
        await pumpEventQueue();
        service.release();
        await wish;
        await pumpEventQueue();

        expect(errors, hasLength(1));
      });

      test('the same wish again retries a subscription that failed', () async {
        final client = clientOf(service);
        addTearDown(client.dispose);
        await settle(client, ServiceStatus.ready);

        service.refuseNextWrite = true;
        await client.wantStatistics(wanted: true);
        await client.wantStatistics(wanted: true);

        expect(service.wantsStatistics, isTrue);
      });
    });

    test('hiding and showing at once leaves the later wish', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      await client.wantStatistics(wanted: true);

      await Future.wait([
        client.wantStatistics(wanted: false),
        client.wantStatistics(wanted: true),
      ]);

      expect(client.status, ServiceStatus.ready);
      expect(service.wantsStatistics, isTrue);
      expect(
        service.sockets.where((socket) => socket.subscribed && !socket.closed),
        hasLength(1),
      );
    });

    test('turning the samples off says so and stays connected', () async {
      final client = clientOf(service);
      addTearDown(client.dispose);
      await settle(client, ServiceStatus.ready);
      await client.wantStatistics(wanted: true);

      await client.wantStatistics(wanted: false);

      expect(service.wantsStatistics, isFalse);
      expect(client.status, ServiceStatus.ready);
    });
  });

  group('the wire format', () {
    test('a request carries the protocol, the id and the params', () {
      final encoded = jsonDecode(
        encodeServiceRequest(7, ServiceProtocol.methodStart, <String, Object?>{
          'config': <String, Object?>{'protocol': 'awg'},
        }),
      ) as Map<String, Object?>;

      expect(encoded['jsonrpc'], '2.0');
      expect(encoded['id'], 7);
      expect(encoded['method'], ServiceProtocol.methodStart);
      expect(encoded['params'], <String, Object?>{
        'config': <String, Object?>{'protocol': 'awg'},
      });
    });

    test('a request without params carries none', () {
      final encoded = jsonDecode(
        encodeServiceRequest(1, ServiceProtocol.methodStop),
      ) as Map<String, Object?>;

      expect(encoded.containsKey('params'), isFalse);
    });

    test('a result, an error and a notification are told apart', () {
      expect(
        decodeServiceMessage(
          '{"jsonrpc":"2.0","id":1,"result":{"state":"idle"}}',
        ),
        isA<ServiceResponse>().having((message) => message.id, 'id', 1).having(
          (message) => message.result,
          'result',
          <String, Object?>{'state': 'idle'},
        ),
      );
      expect(
        decodeServiceMessage(
          '{"jsonrpc":"2.0","id":2,"error":{"code":3,"message":"driver_missing",'
          '"data":{"reason":"driver_missing"}}}',
        ),
        isA<ServiceResponse>().having(
          (message) => message.error?.reason,
          'reason',
          'driver_missing',
        ),
      );
      expect(
        decodeServiceMessage(
          '{"jsonrpc":"2.0","method":"tunnel.state","params":{"state":"connected"},'
          '"seq":7}',
        ),
        isA<ServiceNotification>()
            .having(
              (message) => message.method,
              'method',
              ServiceProtocol.notifyState,
            )
            .having((message) => message.seq, 'seq', 7),
      );
    });

    test('an unreadable line is skipped rather than believed', () {
      expect(decodeServiceMessage('not json'), isNull);
      expect(decodeServiceMessage('{"jsonrpc":"2.0"}'), isNull);
      expect(decodeServiceMessage('[]'), isNull);
    });
  });
}
