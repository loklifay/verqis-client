import '../../core/errors.dart';
import '../../core/result.dart';
import '../desktop/elevation.dart';
import '../desktop/service_client.dart';
import '../desktop/service_protocol.dart';
import 'dpi_engine_status.dart';

export 'dpi_engine_status.dart';

abstract interface class DpiEngine {
  Future<DpiEngineStatus> status();

  /// Emits when [status] may answer otherwise, whoever changed it.
  Stream<void> get changes;

  /// [acceptExposure]: the person agreed to run a helper from a folder this
  /// account can write to.
  Future<Result<void>> install({bool acceptExposure});

  Future<Result<void>> remove({bool acceptExposure});
}

/// Installing loads a kernel driver on first use, so the service demands the
/// elevated token of `verqis-service dpi-engine`, as for the split driver.
final class ServiceDpiEngine implements DpiEngine {
  const ServiceDpiEngine(this._client, this._elevator);

  final ServiceClient _client;

  /// Patient enough for a download over a slow link: the helper returns when
  /// the service has answered.
  final Elevator _elevator;

  @override
  Future<DpiEngineStatus> status() async {
    try {
      return DpiEngineStatus.fromJson(
        await _client.call(ServiceProtocol.methodDpiStatus),
      );
    } on AppFailure {
      return DpiEngineStatus.unknown;
    }
  }

  @override
  Stream<void> get changes => _client.notifications.where(
    (notification) => notification.method == ServiceProtocol.notifyDpi,
  );

  @override
  Future<Result<void>> install({bool acceptExposure = false}) => _elevated(
    'install',
    wanted: (status) => status.ready,
    acceptExposure: acceptExposure,
  );

  @override
  Future<Result<void>> remove({bool acceptExposure = false}) => _elevated(
    'remove',
    wanted: (status) => status.component == DpiComponent.absent,
    acceptExposure: acceptExposure,
  );

  Future<Result<void>> _elevated(
    String action, {
    required bool Function(DpiEngineStatus status) wanted,
    required bool acceptExposure,
  }) async {
    final failure = switch (await _elevator.run([
      'dpi-engine',
      action,
    ], acceptExposure: acceptExposure)) {
      ElevationOutcome.declined => DpiEngineFailureReason.declined,
      ElevationOutcome.exposed => DpiEngineFailureReason.exposed,
      ElevationOutcome.missing ||
      ElevationOutcome.failed => DpiEngineFailureReason.serviceUnavailable,
      ElevationOutcome.succeeded ||
      ElevationOutcome.refused ||
      ElevationOutcome.pending => null,
    };
    if (failure != null) return Result.failure(DpiEngineFailure(failure));

    final settled = await status();
    if (wanted(settled)) return const Result.success(null);
    return Result.failure(
      settled.failure ??
          const DpiEngineFailure(DpiEngineFailureReason.unresolved),
    );
  }
}

/// Answers rather than throws: the screen asks before it knows the platform.
final class UnsupportedDpiEngine implements DpiEngine {
  const UnsupportedDpiEngine();

  @override
  Future<DpiEngineStatus> status() async => const DpiEngineStatus();

  @override
  Stream<void> get changes => const Stream<void>.empty();

  @override
  Future<Result<void>> install({bool acceptExposure = false}) async =>
      const Result.failure(
        DpiEngineFailure(DpiEngineFailureReason.unsupported),
      );

  @override
  Future<Result<void>> remove({bool acceptExposure = false}) async =>
      const Result.failure(
        DpiEngineFailure(DpiEngineFailureReason.unsupported),
      );
}
