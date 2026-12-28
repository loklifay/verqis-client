import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/elevation.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/traffic/split_driver.dart';
import 'package:flutter_test/flutter_test.dart';

import '../desktop/fake_service.dart';

/// Stands in for the UAC prompt and the elevated helper, which asks the same service.
final class FakeElevator implements Elevator {
  FakeElevator(this.outcome, {this.onRun});

  final ElevationOutcome outcome;
  final void Function()? onRun;

  final List<List<String>> commands = [];

  @override
  Future<ElevationOutcome> run(
    List<String> arguments, {
    bool acceptExposure = false,
    bool untilEnded = false,
  }) async {
    commands.add(arguments);
    onRun?.call();
    return outcome;
  }
}

/// How long a driver is given to turn up after the helper says it is done.
const Duration settle = Duration(milliseconds: 200);

void main() {
  late FakeService service;
  late ServiceClient client;
  late ServiceSplitDriver driver;

  ServiceSplitDriver driverWith(
    Elevator elevator, {
    Duration settle = settle,
  }) => ServiceSplitDriver(
    client,
    elevator,
    settle: settle,
    poll: const Duration(milliseconds: 10),
  );

  setUp(() {
    service = FakeService();
    client = ServiceClient(service.connect);
    driver = driverWith(FakeElevator(ElevationOutcome.succeeded));
  });

  tearDown(() => client.dispose());

  test('a clean machine is usable and not installed', () async {
    final status = await driver.status();

    expect(status.usable, isTrue);
    expect(status.installed, isFalse);
    expect(status.ready, isFalse);
  });

  test('an installed driver is ready', () async {
    service.splitTunnel = <String, Object?>{'installed': true, 'active': true};

    final status = await driver.status();

    expect(status.ready, isTrue);
    expect(status.active, isTrue);
  });

  test('a split the service follows only in part says so', () async {
    service.splitTunnel = <String, Object?>{
      'installed': true,
      'active': true,
      'partial': true,
    };

    final status = await driver.status();

    expect(status.partial, isTrue);
  });

  test('the adapters out of reach arrive by name, or by driver', () async {
    service.splitTunnel = <String, Object?>{
      'installed': true,
      'unreached': [
        {'name': 'NetBird', 'description': 'WireGuard Tunnel'},
        {'name': '', 'description': 'Tailscale Tunnel'},
        {'description': ''},
      ],
    };

    final status = await driver.status();

    expect(status.unreached, ['NetBird', 'Tailscale Tunnel']);
  });

  test('a chosen folder arrives with what the service found in it', () async {
    service.splitTunnel = <String, Object?>{
      'installed': true,
      'programLimit': 2048,
      'folders': [
        {'path': r'C:\Games\', 'programs': 2048, 'truncated': true},
        {'path': r'C:\Gone\', 'programs': 0},
        {'programs': 3},
      ],
    };

    final status = await driver.status();

    expect(status.folders, const [
      SplitFolder(path: r'C:\Games\', programs: 2048, truncated: true),
      SplitFolder(path: r'C:\Gone\', programs: 0),
    ]);
    expect(status.programLimit, 2048);
  });

  test('every reason the service names arrives as itself', () async {
    for (final entry in <String, SplitDriverReason>{
      'mullvad': SplitDriverReason.mullvad,
      'original': SplitDriverReason.original,
      'original_driver': SplitDriverReason.originalDriver,
      'foreign': SplitDriverReason.foreign,
      'unloading': SplitDriverReason.unloading,
      'unsupported_kernel': SplitDriverReason.unsupportedKernel,
    }.entries) {
      service.splitTunnel = <String, Object?>{'reason': entry.key};

      final status = await driver.status();

      expect(status.reason, entry.value, reason: entry.key);
      expect(status.usable, isFalse, reason: entry.key);
      expect(status.ready, isFalse, reason: entry.key);
    }
  });

  // The service refuses a policy the driver will not take, so it must stay in.
  test('a service that could not read the SCM leaves the policy in', () async {
    service.splitTunnel = <String, Object?>{'reason': 'no_access'};

    final status = await driver.status();

    expect(status.reason, SplitDriverReason.noAccess);
    expect(status.usable, isFalse);
    expect(status.confirmed, isFalse);
    expect(status.ready, isTrue);
  });

  test('a word this build does not know is not a reason to stop', () async {
    service.splitTunnel = <String, Object?>{'reason': 'something-new'};

    expect((await driver.status()).reason, SplitDriverReason.none);
  });

  test('an unanswered status leaves the policy in', () async {
    service.die();

    final status = await driver.status();

    expect(status.reason, SplitDriverReason.none);
    expect(status.installed, isFalse);
    expect(status.confirmed, isFalse);
    expect(status.ready, isTrue);
  });

  // Every interactive user may open the pipe, so the elevated helper asks.
  test('installing goes through the elevated helper', () async {
    final elevator = FakeElevator(
      ElevationOutcome.succeeded,
      onRun: () => service.splitTunnel = <String, Object?>{'installed': true},
    );

    final result = await driverWith(elevator).install();

    expect(result, isA<Success<void>>());
    expect(elevator.commands, [
      ['split-tunnel', 'install'],
    ]);
  });

  test('uninstalling waits for the driver to be gone', () async {
    service.splitTunnel = <String, Object?>{'installed': true};
    final elevator = FakeElevator(
      ElevationOutcome.succeeded,
      onRun: () => service.splitTunnel = <String, Object?>{},
    );

    final result = await driverWith(elevator).uninstall();

    expect(result, isA<Success<void>>());
    expect(elevator.commands, [
      ['split-tunnel', 'uninstall'],
    ]);
  });

  test('taking the driver waits for the original to let it go', () async {
    for (final (manual, action) in [(false, 'take'), (true, 'take-manual')]) {
      service.splitTunnel = <String, Object?>{'reason': 'original'};
      final elevator = FakeElevator(
        ElevationOutcome.succeeded,
        onRun: () =>
            service.splitTunnel = <String, Object?>{'returnable': true},
      );

      final result = await driverWith(elevator).take(manual: manual);

      expect(result, isA<Success<void>>());
      expect(elevator.commands, [
        ['split-tunnel', action],
      ]);
      expect((await driver.status()).returnable, isTrue);
    }
  });

  test('a driver stuck unloading is not one taken', () async {
    service.splitTunnel = <String, Object?>{'reason': 'original'};
    final elevator = FakeElevator(
      ElevationOutcome.succeeded,
      onRun: () =>
          service.splitTunnel = <String, Object?>{'reason': 'unloading'},
    );

    final result = await driverWith(elevator).take(manual: false);

    expect(
      (result as Failure<void>).failure,
      const TunnelFailure(TunnelFailureReason.splitDriverFailed),
    );
  });

  test('giving it back waits for the original to hold it', () async {
    service.splitTunnel = <String, Object?>{'returnable': true};
    final elevator = FakeElevator(
      ElevationOutcome.succeeded,
      onRun: () =>
          service.splitTunnel = <String, Object?>{'reason': 'original'},
    );

    final result = await driverWith(elevator).giveBack();

    expect(result, isA<Success<void>>());
    expect(elevator.commands, [
      ['split-tunnel', 'return'],
    ]);
  });

  test('an unanswered status is not a driver gone', () async {
    service.splitTunnel = <String, Object?>{'installed': true};
    final elevator = FakeElevator(
      ElevationOutcome.succeeded,
      onRun: () => service.running = false,
    );

    final result = await driverWith(elevator).uninstall();

    expect(
      (result as Failure<void>).failure,
      const TunnelFailure(TunnelFailureReason.splitDriverFailed),
    );
  });

  test('a declined prompt is its own answer', () async {
    final result = await driverWith(FakeElevator(ElevationOutcome.declined))
        .install();

    expect(
      (result as Failure<void>).failure,
      const TunnelFailure(TunnelFailureReason.splitDriverDeclined),
    );
  });

  test('a helper that refused is not waited out', () async {
    const patience = Duration(seconds: 10);
    final started = DateTime.now();

    final result = await driverWith(
      FakeElevator(ElevationOutcome.refused),
      settle: patience,
    ).install();

    expect(
      (result as Failure<void>).failure,
      const TunnelFailure(TunnelFailureReason.splitDriverFailed),
    );
    expect(DateTime.now().difference(started), lessThan(patience));
  });

  test('a helper that has not finished is answered by the status', () async {
    service.splitTunnel = <String, Object?>{'installed': true};

    final result = await driverWith(FakeElevator(ElevationOutcome.pending))
        .install();

    expect(result, isA<Success<void>>());
  });

  test('a driver that never appears comes back as a failure', () async {
    final result = await driverWith(FakeElevator(ElevationOutcome.succeeded))
        .install();

    expect(
      (result as Failure<void>).failure,
      const TunnelFailure(TunnelFailureReason.splitDriverFailed),
    );
  });

  group('the programs the machine is running', () {
    test('come back as the picker shows them', () async {
      service.programs = <String, Object?>{
        'programs': <Object?>[
          <String, Object?>{
            'path': r'C:\Program Files\Mozilla Firefox\firefox.exe',
            'name': 'firefox.exe',
          },
          <String, Object?>{
            'path': r'C:\Windows\System32\svchost.exe',
            'name': 'svchost.exe',
            'system': true,
          },
        ],
      };

      final programs = await driver.runningPrograms();

      expect(programs, hasLength(2));
      expect(
        programs.first.packageName,
        r'C:\Program Files\Mozilla Firefox\firefox.exe',
      );
      expect(programs.first.label, 'firefox.exe');
      expect(programs.first.isSystem, isFalse);
      expect(programs.last.isSystem, isTrue);
    });

    test('a row without a path is not a program', () async {
      service.programs = <String, Object?>{
        'programs': <Object?>[
          <String, Object?>{'name': 'nameless.exe'},
          'not an object',
        ],
      };

      expect(await driver.runningPrograms(), isEmpty);
    });

    test('a service that will not answer gives an empty list', () async {
      service.running = false;

      expect(await driver.runningPrograms(), isEmpty);
    });
  });
}
