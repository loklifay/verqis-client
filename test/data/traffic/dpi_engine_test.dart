import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/elevation.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/traffic/dpi_engine.dart';
import 'package:verqis_client/data/traffic/dpi_engine_plan.dart';
import 'package:verqis_client/data/traffic/dpi_probe.dart';
import 'package:verqis_client/data/traffic/dpi_probe_candidates.dart';
import 'package:verqis_client/data/traffic/dpi_strategy_codec.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:flutter_test/flutter_test.dart';

import '../desktop/fake_service.dart';
import 'split_driver_test.dart' show FakeElevator;

void main() {
  late FakeService service;
  late ServiceClient client;

  setUp(() {
    service = FakeService();
    client = ServiceClient(service.connect);
  });

  tearDown(() => client.dispose());

  ServiceDpiEngine engineWith(
    ElevationOutcome outcome, {
    Map<String, Object?>? afterwards,
  }) => ServiceDpiEngine(
    client,
    FakeElevator(
      outcome,
      onRun: () {
        if (afterwards != null) service.dpiEngine = afterwards;
      },
    ),
  );

  group('what the service holds', () {
    test('is read with its version', () async {
      final status = await engineWith(ElevationOutcome.succeeded).status();

      expect(status.component, DpiComponent.absent);
      expect(status.version, '1.0.5.2');
      expect(status.ready, isFalse);
    });

    test('is unknown rather than absent when the service is gone', () async {
      service.die();

      final status = await engineWith(ElevationOutcome.succeeded).status();

      expect(status.component, DpiComponent.unknown);
    });

    test('carries why the last install failed', () async {
      service.dpiEngine = <String, Object?>{
        'component': 'blocked',
        'failure': 'blocked',
      };

      final status = await engineWith(ElevationOutcome.succeeded).status();

      expect(status.component, DpiComponent.blocked);
      expect(
        status.failure,
        const DpiEngineFailure(DpiEngineFailureReason.blocked),
      );
    });
  });

  group('installing', () {
    test(
      'asks the elevated helper and settles on what the service holds',
      () async {
        final elevator = FakeElevator(
          ElevationOutcome.succeeded,
          onRun: () => service.dpiEngine = <String, Object?>{
            'component': 'installed',
            'version': '1.0.5.2',
          },
        );

        final result = await ServiceDpiEngine(client, elevator).install();

        expect(result, isA<Success<void>>());
        expect(elevator.commands.single, ['dpi-engine', 'install']);
      },
    );

    test('names the antivirus when the helper was refused', () async {
      final result = await engineWith(
        ElevationOutcome.refused,
        afterwards: <String, Object?>{
          'component': 'blocked',
          'failure': 'blocked',
        },
      ).install();

      expect(
        (result as Failure<void>).failure,
        const DpiEngineFailure(DpiEngineFailureReason.blocked),
      );
    });

    test('names a download that did not arrive', () async {
      final result = await engineWith(
        ElevationOutcome.refused,
        afterwards: <String, Object?>{
          'component': 'absent',
          'failure': 'download_failed',
        },
      ).install();

      expect(
        (result as Failure<void>).failure,
        const DpiEngineFailure(DpiEngineFailureReason.unreachable),
      );
    });

    test('tells a declined prompt from an exposed helper', () async {
      for (final entry in <ElevationOutcome, DpiEngineFailureReason>{
        ElevationOutcome.declined: DpiEngineFailureReason.declined,
        ElevationOutcome.exposed: DpiEngineFailureReason.exposed,
        ElevationOutcome.missing: DpiEngineFailureReason.serviceUnavailable,
      }.entries) {
        final result = await engineWith(entry.key).install();

        expect(
          (result as Failure<void>).failure,
          DpiEngineFailure(entry.value),
          reason: '${entry.key}',
        );
      }
    });
  });

  test('removing settles on nothing held', () async {
    service.dpiEngine = <String, Object?>{'component': 'installed'};

    final result = await engineWith(
      ElevationOutcome.succeeded,
      afterwards: <String, Object?>{'component': 'absent'},
    ).remove();

    expect(result, isA<Success<void>>());
  });

  test('every word of the service reaches the screen as itself', () {
    for (final entry in <String, DpiEngineFailureReason>{
      'unsupported': DpiEngineFailureReason.unsupported,
      'download_failed': DpiEngineFailureReason.unreachable,
      'digest_mismatch': DpiEngineFailureReason.digestMismatch,
      'blocked': DpiEngineFailureReason.blocked,
      'not_installed': DpiEngineFailureReason.notInstalled,
      'busy': DpiEngineFailureReason.busy,
      'no_interface': DpiEngineFailureReason.noInterface,
      'remove_failed': DpiEngineFailureReason.removeFailed,
      'something new': DpiEngineFailureReason.unresolved,
    }.entries) {
      expect(
        ServiceError(ServiceErrorCode.dpiEngine, entry.key).failure,
        DpiEngineFailure(entry.value),
        reason: entry.key,
      );
    }
  });

  group('the search through the service', () {
    test('sends the candidates and reads the answers by index', () async {
      service.dpiProbe = <String, Object?>{
        'results': <Object?>[
          <String, Object?>{'index': 0, 'ok': false, 'error': 'reset'},
          <String, Object?>{'index': 1, 'ok': true, 'millis': 120},
        ],
      };
      final probe = ServiceDpiProbe(client);
      final candidates = probe.candidates.take(2).toList();
      final run = (await probe.begin() as Success<DpiProbeRun>).value;

      final answer = await probe.probe(
        run,
        name: 'blocked.example',
        candidates: candidates,
        timeout: const Duration(seconds: 5),
        budget: dpiProbeBudget,
        firstOnly: true,
      );

      final outcomes = (answer as Success<DpiProbeAnswer>).value.outcomes;
      expect(outcomes.first.problem, 'reset');
      expect(outcomes.last.answered, isTrue);
      expect(outcomes.last.strategy, candidates.last);
      final params = service.requests.last['params']! as Map<String, Object?>;
      expect(params['name'], 'blocked.example');
      expect(params['timeout'], 5000);
      expect(
        params['budget'],
        const Duration(seconds: 10 + 2 * (25 + 3 * 5)).inMilliseconds,
      );
      expect(params['candidates'], [
        for (final candidate in candidates) encodeDpiStrategy(candidate),
      ]);
      expect(params['run'], run.id);
      expect(params['firstOnly'], isTrue);
    });

    test('a run is numbered apart from those of a window before', () async {
      final opened = DateTime.now().microsecondsSinceEpoch;
      final probe = ServiceDpiProbe(client);

      final first = (await probe.begin() as Success<DpiProbeRun>).value;
      final second = (await probe.begin() as Success<DpiProbeRun>).value;

      expect(first.id, greaterThanOrEqualTo(opened));
      expect(second.id, greaterThan(first.id));
    });

    test('a run spends its budget by the time gone, not the hour', () {
      var elapsed = const Duration(seconds: 30);
      final run = DpiProbeRun(
        1,
        const Duration(minutes: 2),
        elapsed: () => elapsed,
      );

      expect(run.remaining, const Duration(seconds: 90));
      elapsed = const Duration(minutes: 2);
      expect(run.remaining, Duration.zero);
    });

    test('a run out of time asks the service nothing', () async {
      final answer = await ServiceDpiProbe(client).probe(
        DpiProbeRun(9, Duration.zero),
        name: 'blocked.example',
        candidates: const [DpiStrategy.none],
        timeout: const Duration(seconds: 5),
        budget: Duration.zero,
      );

      expect((answer as Success<DpiProbeAnswer>).value.over, isTrue);
      expect(
        service.requests.where(
          (request) => request['method'] == ServiceProtocol.methodDpiProbe,
        ),
        isEmpty,
      );
    });

    test('a call is given no more than its own budget', () async {
      service.dpiProbe = <String, Object?>{'results': <Object?>[]};

      await ServiceDpiProbe(client).probe(
        DpiProbeRun(9, dpiProbeBudget),
        name: 'blocked.example',
        candidates: const [DpiStrategy.none],
        timeout: const Duration(seconds: 5),
        budget: const Duration(seconds: 7),
      );

      final params = service.requests.last['params']! as Map<String, Object?>;
      expect(params['budget'], 7000);
    });

    test('ending a run stops that run alone', () async {
      await ServiceDpiProbe(client).end(DpiProbeRun(4, dpiProbeBudget));

      final request = service.requests.last;
      expect(request['method'], ServiceProtocol.methodDpiProbeStop);
      expect(request['params'], {'run': 4});
    });

    test('reads a failure that is the name\'s', () async {
      service.dpiProbe = <String, Object?>{
        'results': <Object?>[
          <String, Object?>{
            'index': 0,
            'ok': false,
            'error': 'IPv4: no connection was made',
            'unreachable': true,
          },
        ],
        'over': true,
      };

      final answer = await ServiceDpiProbe(client).probe(
        DpiProbeRun(5, dpiProbeBudget),
        name: 'gone.example',
        candidates: const [DpiStrategy.none],
        timeout: const Duration(seconds: 5),
        budget: dpiProbeBudget,
      );

      final value = (answer as Success<DpiProbeAnswer>).value;
      expect(value.outcomes.single.unreachable, isTrue);
      expect(value.over, isTrue);
    });

    test('asks one QUIC Initial of a name and reads the answer', () async {
      service.dpiProbeQuic = <String, Object?>{
        'ok': false,
        'error': 'IPv4: nothing answered the QUIC Initial',
        'v2': true,
        'prelude': false,
      };

      final answer = await ServiceDpiProbe(client).probeQuic(
        DpiProbeRun(1, dpiProbeBudget),
        name: 'blocked.example',
        timeout: const Duration(seconds: 4),
      );

      final outcome = (answer as Success<DpiQuicOutcome>).value;
      expect(outcome.answered, isFalse);
      expect(outcome.problem, startsWith('IPv4: '));
      expect(outcome.versionTwo, isTrue);
      expect(outcome.prelude, isFalse);
      expect(outcome.answer, isNull);
      final request = service.requests.last;
      expect(request['method'], ServiceProtocol.methodDpiProbeQuic);
      expect(request['params'], {
        'name': 'blocked.example',
        'timeout': 4000,
        'budget': const Duration(seconds: 10 + 5 * 4).inMilliseconds,
        'run': 1,
      });
    });

    test(
      'a QUIC probe is given no more than what is left of its run',
      () async {
        service.dpiProbeQuic = <String, Object?>{'ok': false, 'over': true};

        final answer = await ServiceDpiProbe(client).probeQuic(
          DpiProbeRun(6, const Duration(seconds: 10)),
          name: 'blocked.example',
          timeout: const Duration(seconds: 4),
        );

        expect((answer as Success<DpiQuicOutcome>).value.over, isTrue);
        final params = service.requests.last['params'] as Map<String, Object?>;
        expect(params['run'], 6);
        expect(params['budget'], inInclusiveRange(9000, 10000));
      },
    );

    test('tries only what winws2 can write', () {
      expect(ServiceDpiProbe(client).candidates, dpiEngineCandidates);
      expect(DpiProbeChannel().candidates.length, greaterThan(0));
    });

    test('says why the service would not search', () async {
      await client.call(ServiceProtocol.methodDpiStatus);
      service.nextError = const ServiceError(
        ServiceErrorCode.dpiEngine,
        'not_installed',
      );

      final answer = await ServiceDpiProbe(client).probe(
        DpiProbeRun(1, dpiProbeBudget),
        name: 'blocked.example',
        candidates: const [DpiStrategy.none],
        timeout: const Duration(seconds: 5),
        budget: dpiProbeBudget,
      );

      expect(
        (answer as Failure<DpiProbeAnswer>).failure,
        const DpiEngineFailure(DpiEngineFailureReason.notInstalled),
      );
    });
  });
}
