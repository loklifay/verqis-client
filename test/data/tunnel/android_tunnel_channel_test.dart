import 'dart:async';
import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/platform/pigeon/tunnel.g.dart';
import 'package:verqis_client/data/tunnel/android_tunnel_channel.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/xray_probe_answers.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel.dart';
import 'package:verqis_client/data/tunnel/xray_rejection.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/failure_layers.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/port_range.dart';
import 'package:verqis_client/domain/server/traffic_cover.dart';
import 'package:verqis_client/domain/traffic/dns_transport.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/domain/traffic/resolver_check.dart';
import 'package:verqis_client/domain/traffic/resolver_comparison.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const EventChannel _statusEvents = EventChannel(
  'io.verqis.client/tunnel/state',
);
const EventChannel _statisticsEvents = EventChannel(
  'io.verqis.client/tunnel/stats',
);

const Map<String, Object?> _config = <String, Object?>{'protocol': 'awg'};

/// The plugin's side of the command channel: what it got, and what it answers.
final class _TunnelHost extends TunnelHostApi {
  final List<Object?> calls = <Object?>[];
  String probeAnswers = '[]';
  String? validationAnswer;
  Object? failure;

  Future<void> _take(Object? call) async {
    calls.add(call);
    final thrown = failure;
    if (thrown != null) throw thrown;
  }

  @override
  Future<void> start(String config) => _take(config);

  @override
  Future<void> stop(bool switching) => _take(('stop', switching));

  @override
  Future<void> setPortHopping(PortHoppingCall? plan) => _take(plan);

  @override
  Future<void> setTrafficCover(TrafficCoverCall? cover) => _take(cover);

  @override
  Future<String> probeXray(
    List<String> documents,
    int timeoutMillis,
    int atOnce,
    bool aroundTunnel,
    String? freezeHost,
    int batch,
  ) async {
    await _take((documents, timeoutMillis, atOnce, aroundTunnel));
    freezeHosts.add(freezeHost);
    batches.add(batch);
    await heldProbes;
    return answering?.call(documents) ?? probeAnswers;
  }

  @override
  Future<String> reachServer(
    List<String> doors,
    String? document,
    int timeoutMillis,
    bool aroundTunnel,
  ) async {
    await _take((doors, document, timeoutMillis, aroundTunnel));
    return reachAnswer;
  }

  String reachAnswer = '{}';

  /// What each probe call waits on before it answers.
  Future<void>? heldProbes;

  final List<int> batches = <int>[];
  final List<int> cancelled = <int>[];

  @override
  Future<void> cancelXrayProbe(int batch) async => cancelled.add(batch);

  /// Answers each call by what it carried, where set.
  String Function(List<String> documents)? answering;

  final List<String?> freezeHosts = <String?>[];

  @override
  Future<String?> validateXray(String document) async {
    await _take(document);
    return validationAnswer;
  }

  String? checkAnswer;

  @override
  Future<String?> checkResolver(String address, String transport) async {
    await _take((address, transport));
    return checkAnswer;
  }

  @override
  Future<bool> admitProxyGuest(ProxyGuestCall guest) async {
    await _take(guest);
    return true;
  }

  String? comparisonAnswer;

  @override
  Future<String?> compareResolvers(String name, String tunnelResolver) async {
    await _take((name, tunnelResolver));
    return comparisonAnswer;
  }

  @override
  Future<void> clearLogs() => _take('clearLogs');

  @override
  Future<PlatformLogsMessage> getLogs() async {
    await _take('getLogs');
    return PlatformLogsMessage(
      header: 'Model: SM-S938B',
      own: 'the router is up',
      ownBytes: 16,
      system: 'GoLog: panic: runtime error',
      cutOlder: true,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late _TunnelHost host;
  late AndroidTunnelChannel channel;

  setUp(() {
    host = _TunnelHost();
    channel = AndroidTunnelChannel(api: host);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(MethodChannel(_statusEvents.name), null);
    messenger.setMockMethodCallHandler(
      MethodChannel(_statisticsEvents.name),
      null,
    );
  });

  Future<void> emitStatus(Object? event) => messenger.handlePlatformMessage(
    _statusEvents.name,
    const StandardMethodCodec().encodeSuccessEnvelope(event),
    (_) {},
  );

  Future<void> emitStatistics(int receivedBytes) async {
    await messenger.handlePlatformMessage(
      _statisticsEvents.name,
      const StandardMethodCodec().encodeSuccessEnvelope(<String, Object?>{
        'rxBytes': receivedBytes,
        'txBytes': 0,
      }),
      (_) {},
    );
    // The sample crosses one more broadcast controller on its way up.
    await Future<void>.delayed(Duration.zero);
  }

  Future<void> emitError(String code, String message) =>
      messenger.handlePlatformMessage(
        _statusEvents.name,
        const StandardMethodCodec().encodeErrorEnvelope(
          code: code,
          message: message,
        ),
        (_) {},
      );

  group('method calls', () {
    test('the config crosses the boundary as a JSON string', () async {
      await channel.start(_config);

      expect(host.calls, [jsonEncode(_config)]);
    });

    test('a stop before a start into another server says so', () async {
      await channel.stop(switching: true);
      await channel.stop(openNetwork: true);

      expect(host.calls, [('stop', true), ('stop', false)]);
    });

    test('a platform error code becomes a domain failure', () async {
      host.failure = PlatformException(code: 'permission_denied');

      expect(
        () => channel.start(_config),
        throwsA(const TunnelFailure(TunnelFailureReason.permissionDenied)),
      );
    });

    test(
      'a second start while the VPN prompt is open is not «already up»',
      () async {
        host.failure = PlatformException(code: 'already_running');

        expect(
          () => channel.start(_config),
          throwsA(const TunnelFailure(TunnelFailureReason.permissionPending)),
        );
      },
    );

    test('a server name found nowhere is its own failure', () async {
      host.failure = PlatformException(code: 'server_unresolved');

      expect(
        () => channel.start(_config),
        throwsA(const TunnelFailure(TunnelFailureReason.serverUnresolved)),
      );
    });

    test('a log file that outlived its clear is a failed delete', () async {
      host.failure = PlatformException(code: 'log_not_cleared');

      expect(
        channel.clearLogs,
        throwsA(const StorageFailure(StorageFailureReason.deleteFailed)),
      );
    });

    test('a config too long to hand to the service says so', () async {
      host.failure = PlatformException(code: 'request_too_large');

      expect(
        () => channel.start(_config),
        throwsA(const TunnelFailure(TunnelFailureReason.requestTooLarge)),
      );
    });

    test('an unknown code falls back to a start failure', () async {
      host.failure = PlatformException(code: 'something_new');

      expect(
        () => channel.stop(),
        throwsA(const TunnelFailure(TunnelFailureReason.startFailed)),
      );
    });

    test('a build without the plugin reports a missing channel', () async {
      expect(
        () => AndroidTunnelChannel().start(_config),
        throwsA(const TunnelFailure(TunnelFailureReason.channelMissing)),
      );
    });
  });

  group('a live session told', () {
    test('about a band, gets every figure of the plan', () async {
      await channel.setPortHopping(
        const PortHoppingPlan(
          ports: PortRange(30000, 30100),
          minPeriod: Duration(seconds: 30),
          maxPeriod: Duration(minutes: 2),
          settleFor: Duration(seconds: 5),
        ),
      );

      expect(host.calls, [
        isA<PortHoppingCall>()
            .having((plan) => plan.from, 'from', 30000)
            .having((plan) => plan.to, 'to', 30100)
            .having((plan) => plan.minPeriodSeconds, 'minPeriodSeconds', 30)
            .having((plan) => plan.maxPeriodSeconds, 'maxPeriodSeconds', 120)
            .having((plan) => plan.settleForSeconds, 'settleForSeconds', 5),
      ]);
    });

    test('to stay where it entered, gets no band at all', () async {
      await channel.setPortHopping(null);

      expect(host.calls, [null]);
    });

    test('about cover, gets the profile and where to echo off', () async {
      await channel.setTrafficCover(
        const TrafficCover(
          mode: CoverMode.quiet,
          minSize: 200,
          maxSize: 900,
          minPeriod: Duration(milliseconds: 100),
          maxPeriod: Duration(milliseconds: 700),
          quietFor: Duration(seconds: 3),
        ),
        const ['10.8.1.1', '1.1.1.1'],
      );

      expect(host.calls, [
        isA<TrafficCoverCall>()
            .having((cover) => cover.mode, 'mode', 'quiet')
            .having((cover) => cover.minSize, 'minSize', 200)
            .having((cover) => cover.maxSize, 'maxSize', 900)
            .having((cover) => cover.minPeriodMillis, 'minPeriodMillis', 100)
            .having((cover) => cover.maxPeriodMillis, 'maxPeriodMillis', 700)
            .having((cover) => cover.quietForMillis, 'quietForMillis', 3000)
            .having((cover) => cover.targets, 'targets', [
              '10.8.1.1',
              '1.1.1.1',
            ]),
      ]);
    });

    test('to cover nothing, gets no profile at all', () async {
      await channel.setTrafficCover(null, const ['10.8.1.1']);

      expect(host.calls, [null]);
    });
  });

  group('a look at a server', () {
    test('sends the doors and the document and reads what they said', () async {
      const doors = ['203.0.113.20:443', '203.0.113.20:22'];
      host.reachAnswer =
          '{"doors":["open","refused"],"greeting":{"own":"stranger"}}';

      final reach = await channel.reachServer(
        doors: doors,
        document: '{}',
        timeout: const Duration(seconds: 5),
        aroundTunnel: true,
      );

      expect(reach.doors, [ServerDoor.open, ServerDoor.refused]);
      expect(
        reach.greeting,
        const ServerGreeting(own: GreetingAnswer.stranger),
      );
      expect(host.calls, [(doors, '{}', 5000, true)]);
    });
  });

  group('an XRay probe', () {
    const documents = ['{"outbounds":[1]}', '{"outbounds":[2]}', '{}'];

    test('sends the documents and reads one answer for each back', () async {
      host.probeAnswers =
          '[{"answered":true,"roundTrip":412},{"answered":false},'
          '{"answered":false,"unaskable":"document"}]';

      final answers = await channel.probeXray(
        documents,
        timeout: const Duration(seconds: 8),
      );

      expect(answers, [
        const ProbeAnswered(Duration(milliseconds: 412)),
        isA<ProbeSilence>(),
        isA<ProbeUnaskable>().having((it) => it.reason, 'reason', 'document'),
      ]);
      expect(host.calls, [(documents, 8000, documents.length, false)]);
    });

    test('once revoked cancels its call by number and sends no more', () async {
      final held = Completer<void>();
      final until = Completer<void>();
      host.heldProbes = held.future;
      final wide = [for (var index = 0; index < 3; index++) 'x' * 20000];

      final answers = channel.probeXray(
        wide,
        timeout: const Duration(seconds: 8),
        until: until.future,
      );
      await pumpEventQueue();
      until.complete();

      expect(
        await answers,
        everyElement(
          isA<ProbeUnaskable>().having(
            (it) => it.reason,
            'reason',
            'cancelled',
          ),
        ),
      );
      expect(host.batches, hasLength(1));
      expect(host.cancelled, host.batches);
      held.complete();
    });

    test('past a live session is asked of the session', () async {
      host.probeAnswers =
          '[{"answered":false},{"answered":false},{"answered":false}]';

      await channel.probeXray(
        documents,
        timeout: const Duration(seconds: 8),
        aroundTunnel: true,
      );

      expect(host.calls, [(documents, 8000, documents.length, true)]);
      expect(host.freezeHosts, [null]);
    });

    test('a freeze check names its host and reads the frozen answer', () async {
      host.probeAnswers =
          '[{"answered":false,"frozen":true},{"answered":true,"roundTrip":9},'
          '{"answered":false}]';

      final verdicts = await channel.checkXrayFreeze(
        documents,
        host: 'speed.cloudflare.com',
        timeout: const Duration(seconds: 12),
        aroundTunnel: true,
      );

      expect(verdicts, [
        FreezeVerdict.frozen,
        FreezeVerdict.held,
        FreezeVerdict.unknown,
      ]);
      expect(host.calls, [(documents, 12000, documents.length, true)]);
      expect(host.freezeHosts, ['speed.cloudflare.com']);
    });

    test('documents past what one call carries go in further calls', () async {
      final sized = [
        for (final kilo in [20, 10, 25]) 'x' * (kilo * 1000),
      ];
      host.answering = (asked) => jsonEncode([
        for (final document in asked)
          {'answered': true, 'roundTrip': document.length ~/ 1000},
      ]);

      final answers = await channel.probeXray(
        sized,
        timeout: const Duration(seconds: 8),
      );

      expect(answers, [
        const ProbeAnswered(Duration(milliseconds: 20)),
        const ProbeAnswered(Duration(milliseconds: 10)),
        const ProbeAnswered(Duration(milliseconds: 25)),
      ]);
      final calls = host.calls.cast<(List<String>, int, int, bool)>();
      expect(calls.map((call) => call.$1), [
        [sized[0], sized[1]],
        [sized[2]],
      ]);
      expect(calls.map((call) => call.$3), [2, 1]);
    });

    group('of calls one of which fails', () {
      final sized = [
        for (final kilo in [20, 21, 22]) 'x' * (kilo * 1000),
      ];

      test('the others keep their answers', () async {
        host.answering = (asked) {
          if (asked.single.length == 21000) {
            throw PlatformException(code: 'tunnel_error');
          }
          return jsonEncode([
            {'answered': true, 'roundTrip': asked.single.length ~/ 1000},
          ]);
        };

        final answers = await channel.probeXray(
          sized,
          timeout: const Duration(seconds: 8),
        );

        expect(answers, [
          const ProbeAnswered(Duration(milliseconds: 20)),
          isA<ProbeUnaskable>(),
          const ProbeAnswered(Duration(milliseconds: 22)),
        ]);
        expect(host.calls, hasLength(3));
      });

      test('a probe process gone ends the asking with what came', () async {
        host.answering = (asked) {
          if (asked.single.length == 21000) {
            throw PlatformException(code: 'service_unavailable');
          }
          return jsonEncode([
            {'answered': true, 'roundTrip': asked.single.length ~/ 1000},
          ]);
        };

        final answers = await channel.probeXray(
          sized,
          timeout: const Duration(seconds: 8),
        );

        expect(answers, [
          const ProbeAnswered(Duration(milliseconds: 20)),
          isA<ProbeUnaskable>(),
          isA<ProbeUnaskable>(),
        ]);
        expect(host.calls, hasLength(2));
      });

      test('a freeze check keeps each verdict in its place', () async {
        host.answering = (asked) {
          if (asked.single.length == 21000) {
            throw PlatformException(code: 'tunnel_error');
          }
          return jsonEncode([
            {'answered': false, 'frozen': asked.single.length == 22000},
          ]);
        };

        final verdicts = await channel.checkXrayFreeze(
          sized,
          host: 'speed.cloudflare.com',
          timeout: const Duration(seconds: 12),
        );

        expect(verdicts, [
          FreezeVerdict.unknown,
          FreezeVerdict.unknown,
          FreezeVerdict.frozen,
        ]);
      });

      test('none answered is still a failure', () async {
        host.answering = (_) => throw PlatformException(code: 'tunnel_error');

        expect(
          () => channel.probeXray(sized, timeout: const Duration(seconds: 8)),
          throwsA(const TunnelFailure(TunnelFailureReason.startFailed)),
        );
      });
    });

    test('a document too large for any call is not sent', () async {
      host.answering = (asked) => jsonEncode([
        for (final _ in asked) {'answered': false},
      ]);
      final huge = 'x' * 130000;

      final answers = await channel.probeXray([
        '{}',
        huge,
      ], timeout: const Duration(seconds: 8));

      expect(answers, [
        isA<ProbeSilence>(),
        isA<ProbeUnaskable>().having((it) => it.reason, 'reason', 'size'),
      ]);
      final calls = host.calls.cast<(List<String>, int, int, bool)>();
      expect(calls.map((call) => call.$1), [
        ['{}'],
      ]);
    });

    test('an answer of the wrong length answers nothing', () async {
      host.probeAnswers = '[{"answered":true,"roundTrip":412}]';

      expect(
        await channel.probeXray(documents, timeout: const Duration(seconds: 8)),
        everyElement(isA<ProbeUnaskable>()),
      );
    });

    test('a probe process that could not be reached is a failure', () async {
      host.failure = PlatformException(code: 'service_unavailable');

      expect(
        () => channel.probeXray(documents, timeout: const Duration(seconds: 8)),
        throwsA(const TunnelFailure(TunnelFailureReason.serviceUnavailable)),
      );
    });
  });

  group('an XRay document asked about', () {
    test('sends the document and reads the refused part back', () async {
      host.validationAnswer = jsonEncode(<String, Object?>{
        'section': 'outbounds',
        'tag': 'proxy',
        'message': 'failed to build outbound config',
      });

      expect(
        await channel.validateXray('{"outbounds":[]}'),
        const XrayRejection(
          section: 'outbounds',
          tag: 'proxy',
          message: 'failed to build outbound config',
        ),
      );
      expect(host.calls, ['{"outbounds":[]}']);
    });

    test('a document the core builds is null', () async {
      expect(await channel.validateXray('{"outbounds":[]}'), isNull);
    });

    test('a plugin without the method is a missing channel', () async {
      host.failure = PlatformException(code: 'channel-error');

      expect(
        () => channel.validateXray('{"outbounds":[]}'),
        throwsA(const TunnelFailure(TunnelFailureReason.channelMissing)),
      );
    });
  });

  group('a resolver checked', () {
    test('sends the address and the transport and reads the verdict', () async {
      host.checkAnswer = '{"stage":"tls","reason":"silent"}';

      expect(
        await channel.checkResolver('192.0.2.53', DnsTransport.https),
        const ResolverCheck(
          failedAt: ResolverStage.tls,
          failure: ResolverStageFailure.silent,
        ),
      );
      expect(host.calls, [('192.0.2.53', 'https')]);
    });

    test('an engine that cannot ask answers nothing', () async {
      expect(
        await channel.checkResolver('192.0.2.53', DnsTransport.tls),
        isNull,
      );
    });
  });

  group('resolvers compared', () {
    test('send the name and the tunnel resolver and read both sides', () async {
      host.comparisonAnswer = jsonEncode(<String, Object?>{
        'tunnel': <String, Object?>{
          'resolver': '1.1.1.1',
          'status': 'answered',
          'rcode': 0,
          'addresses': <Object?>['104.16.0.1'],
        },
        'network': <String, Object?>{'status': 'silent', 'rcode': 0},
      });

      final comparison = await channel.compareResolvers(
        'example.com',
        '1.1.1.1',
      );

      expect(comparison?.verdict, ResolverVerdict.networkSilent);
      expect(host.calls, [('example.com', '1.1.1.1')]);
    });

    test('an engine that cannot ask answers nothing', () async {
      expect(await channel.compareResolvers('example.com', '1.1.1.1'), isNull);
    });
  });

  test('a guest until disconnected goes over with no lifetime', () async {
    const invitation = ProxyInvitation(
      id: '1',
      user: 'anna',
      password: 'guest',
      term: ProxyGuestTerm.untilDisconnected,
      localNetwork: true,
    );

    expect(await channel.admitProxyGuest(invitation), isTrue);

    expect(host.calls, [
      ProxyGuestCall(
        id: '1',
        user: 'anna',
        password: 'guest',
        lifetimeMillis: 0,
        localNetwork: true,
      ),
    ]);
  });

  group('the log', () {
    test('arrives with its parts kept apart', () async {
      final logs = await channel.logs();

      expect(logs.header, 'Model: SM-S938B');
      expect(logs.own, 'the router is up');
      expect(logs.ownBytes, 16);
      expect(logs.system, 'GoLog: panic: runtime error');
      expect(logs.cutOlder, isTrue);
    });
  });

  group('status stream', () {
    test('reports the state and how long the tunnel has been up', () async {
      final statuses = <TunnelStatus>[];
      final subscription = channel.status.listen(statuses.add);
      addTearDown(subscription.cancel);

      await emitStatus(<String, Object?>{
        'state': 'connected',
        'connectedForMillis': 65000,
      });

      expect(statuses.single.status, ConnectionStatus.connected);
      expect(statuses.single.connectedFor, const Duration(seconds: 65));
    });

    test('reconnecting reads as connecting and keeps its reason', () async {
      final statuses = <TunnelStatus>[];
      final subscription = channel.status.listen(statuses.add);
      addTearDown(subscription.cancel);

      await emitStatus(<String, Object?>{'state': 'reconnecting'});
      await emitStatus(<String, Object?>{'state': 'connecting'});

      expect(statuses.first.status, ConnectionStatus.connecting);
      expect(statuses.first.stage, ConnectingStage.reconnecting);
      expect(statuses.last.stage, ConnectingStage.initial);
    });

    test('a service error arrives as a domain failure', () async {
      final failures = <Object>[];
      final subscription = channel.status.listen((_) {}, onError: failures.add);
      addTearDown(subscription.cancel);

      await emitError('tunnel_error', 'Wireguard tunnel creation error');

      expect(
        failures.single,
        const TunnelFailure(TunnelFailureReason.startFailed),
      );
    });

    test('a dead engine arrives as a failure of its own', () async {
      final failures = <Object>[];
      final subscription = channel.status.listen((_) {}, onError: failures.add);
      addTearDown(subscription.cancel);

      await emitError('engine_stopped', 'The engine process died');

      expect(
        failures.single,
        const TunnelFailure(TunnelFailureReason.engineStopped),
      );
    });

    test('a proxy port somebody else holds arrives by name', () async {
      final failures = <Object>[];
      final subscription = channel.status.listen((_) {}, onError: failures.add);
      addTearDown(subscription.cancel);

      await emitError('port_unavailable', 'The proxy port 1080 is taken');

      expect(
        failures.single,
        const TunnelFailure(TunnelFailureReason.proxyPortUnavailable),
      );
    });
  });

  group('statistics stream', () {
    late List<String> statisticsCalls;

    setUp(() {
      statisticsCalls = <String>[];
      messenger.setMockMethodCallHandler(
        MethodChannel(_statisticsEvents.name),
        (call) async {
          statisticsCalls.add(call.method);
          return null;
        },
      );
    });

    test('samples reach whoever listens', () async {
      final samples = <TunnelStatistics>[];
      final subscription = channel.statistics.listen(samples.add);
      addTearDown(subscription.cancel);

      await emitStatistics(4000);

      expect(samples.single.receivedBytes, 4000);
    });

    /// The plugin turns this `cancel` into the flag that stops the service's pushes.
    test('the last listener leaving stops the platform stream', () async {
      final subscription = channel.statistics.listen((_) {});
      expect(statisticsCalls, <String>['listen']);

      await subscription.cancel();

      expect(statisticsCalls, <String>['listen', 'cancel']);
    });

    test('a new listener starts it again', () async {
      await channel.statistics.listen((_) {}).cancel();

      final samples = <TunnelStatistics>[];
      final subscription = channel.statistics.listen(samples.add);
      addTearDown(subscription.cancel);
      await emitStatistics(9000);

      expect(statisticsCalls, <String>['listen', 'cancel', 'listen']);
      expect(samples.single.receivedBytes, 9000);
    });
  });
}
