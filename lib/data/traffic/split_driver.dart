import '../../core/errors.dart';
import '../../core/poll.dart';
import '../../core/result.dart';
import '../config/json_read.dart';
import '../desktop/elevation.dart';
import '../desktop/service_client.dart';
import '../desktop/service_protocol.dart';
import '../platform/system_channel.dart';
import 'split_driver_status.dart';

export 'split_driver_status.dart';

abstract interface class SplitDriver {
  Future<SplitDriverStatus> status();

  /// [acceptExposure]: the person agreed to run a helper from a folder this
  /// account can write to.
  Future<Result<void>> install({bool acceptExposure});

  Future<Result<void>> uninstall({bool acceptExposure});

  /// Stops the original client for its driver. [manual] also keeps it from
  /// starting with Windows.
  Future<Result<void>> take({required bool manual, bool acceptExposure});

  /// Starts the original client again as it was before [take].
  Future<Result<void>> giveBack({bool acceptExposure});

  /// Asked of the SYSTEM service, which unlike the app sees other users' and
  /// elevated processes. Empty where there is no service.
  Future<List<InstalledApp>> runningPrograms();
}

final class ServiceSplitDriver implements SplitDriver {
  /// [settle] covers a UAC prompt and a service call, not an installation.
  const ServiceSplitDriver(
    this._client,
    this._elevator, {
    this.settle = const Duration(seconds: 30),
    this.poll = const Duration(milliseconds: 250),
  });

  final Duration settle;
  final Duration poll;

  final ServiceClient _client;
  final Elevator _elevator;

  @override
  Future<SplitDriverStatus> status() => askSplitDriver(_client);

  /// The service installs it, the UAC prompt only provides the elevated token
  /// it demands, since every interactive user may open its pipe.
  @override
  Future<Result<void>> install({bool acceptExposure = false}) => _elevated(
    'install',
    wanted: (status) => status.installed,
    acceptExposure: acceptExposure,
  );

  @override
  Future<Result<void>> uninstall({bool acceptExposure = false}) => _elevated(
    'uninstall',
    wanted: (status) => status.confirmed && !status.installed,
    acceptExposure: acceptExposure,
  );

  @override
  Future<Result<void>> take({
    required bool manual,
    bool acceptExposure = false,
  }) => _elevated(
    manual ? 'take-manual' : 'take',
    wanted: (status) => status.confirmed && status.usable,
    acceptExposure: acceptExposure,
  );

  @override
  Future<Result<void>> giveBack({bool acceptExposure = false}) => _elevated(
    'return',
    wanted: (status) => status.reason == SplitDriverReason.original,
    acceptExposure: acceptExposure,
  );

  @override
  Future<List<InstalledApp>> runningPrograms() async {
    final Map<String, Object?> answer;
    try {
      // Aside: listing every process and path takes seconds on a busy machine.
      answer = await _client.callAside(
        ServiceProtocol.methodSplitTunnelPrograms,
        const <String, Object?>{},
        deadline: const Duration(seconds: 30),
      );
    } on AppFailure {
      return const <InstalledApp>[];
    }

    return <InstalledApp>[
      for (final row in readObjectList(answer, 'programs'))
        if (readString(row, 'path') case final String path)
          InstalledApp(
            packageName: path,
            name: readString(row, 'name'),
            hasIcon: true,
            isLaunchable: true,
            isSystem: readBool(row, 'system') ?? false,
          ),
    ];
  }

  Future<Result<void>> _elevated(
    String action, {
    required bool Function(SplitDriverStatus status) wanted,
    required bool acceptExposure,
  }) async {
    switch (await _elevator.run([
      'split-tunnel',
      action,
    ], acceptExposure: acceptExposure)) {
      case ElevationOutcome.succeeded:
        break;
      case ElevationOutcome.declined:
        return const Result.failure(
          TunnelFailure(TunnelFailureReason.splitDriverDeclined),
        );
      case ElevationOutcome.refused:
        return const Result.failure(
          TunnelFailure(TunnelFailureReason.splitDriverFailed),
        );
      // The screen asks the person and calls again with [acceptExposure].
      case ElevationOutcome.exposed:
        return const Result.failure(
          TunnelFailure(TunnelFailureReason.splitDriverExposed),
        );
      case ElevationOutcome.missing:
      case ElevationOutcome.failed:
        return const Result.failure(
          TunnelFailure(TunnelFailureReason.serviceUnavailable),
        );
      case ElevationOutcome.pending:
        break;
    }

    // The helper only reports that the service accepted the call.
    final appeared = await pollUntil(
      settle,
      poll,
      () async => wanted(await status()),
      easeTo: const Duration(seconds: 2),
    );
    if (appeared) return const Result.success(null);
    return const Result.failure(
      TunnelFailure(TunnelFailureReason.splitDriverFailed),
    );
  }
}

/// Answers rather than throws: the screen asks before it knows the platform.
final class UnsupportedSplitDriver implements SplitDriver {
  const UnsupportedSplitDriver();

  @override
  Future<SplitDriverStatus> status() async => SplitDriverStatus.absent;

  @override
  Future<Result<void>> install({bool acceptExposure = false}) async =>
      const Result.failure(TunnelFailure(TunnelFailureReason.channelMissing));

  @override
  Future<Result<void>> uninstall({bool acceptExposure = false}) async =>
      const Result.failure(TunnelFailure(TunnelFailureReason.channelMissing));

  @override
  Future<Result<void>> take({
    required bool manual,
    bool acceptExposure = false,
  }) async =>
      const Result.failure(TunnelFailure(TunnelFailureReason.channelMissing));

  @override
  Future<Result<void>> giveBack({bool acceptExposure = false}) async =>
      const Result.failure(TunnelFailure(TunnelFailureReason.channelMissing));

  @override
  Future<List<InstalledApp>> runningPrograms() async => const <InstalledApp>[];
}
