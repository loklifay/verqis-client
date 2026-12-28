import 'dart:io';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/platform/host_capabilities.dart' as capabilities;
import '../../data/desktop/elevation.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/traffic/dpi_engine.dart';
import '../../domain/connection/connection_state.dart';

part 'dpi_engine_providers.g.dart';

/// Covers the UAC prompt and a ten-megabyte download on a slow link: the
/// helper returns when the service has answered. pkexec is waited out.
const Duration _installPatience = Duration(minutes: 12);

/// The desktop service holds zapret2, Android writes the handshakes in its own
/// router.
@Riverpod(keepAlive: true)
DpiEngine dpiEngine(Ref ref) => capabilities.hasDesktopService
    ? ServiceDpiEngine(
        ref.watch(serviceClientProvider),
        Platform.isLinux
            ? const PolkitElevator()
            : const WindowsElevator(patience: _installPatience),
      )
    : const UnsupportedDpiEngine();

/// Kept alive: the next connection's config is built from it on the way into
/// `start`, where nothing can wait for a rebuild.
@Riverpod(keepAlive: true)
class DpiEngineController extends _$DpiEngineController {
  @override
  Future<DpiEngineStatus> build() {
    ref.listen(desktopServiceStatusProvider, (previous, next) {
      if (previous?.value != next.value) ref.invalidateSelf();
    });
    final engine = ref.watch(dpiEngineProvider);
    final changes = engine.changes.listen((_) => ref.invalidateSelf());
    ref.onDispose(changes.cancel);
    return engine.status();
  }

  Future<Result<void>> install({bool acceptExposure = false}) =>
      _act((engine) => engine.install(acceptExposure: acceptExposure));

  Future<Result<void>> remove({bool acceptExposure = false}) =>
      _act((engine) => engine.remove(acceptExposure: acceptExposure));

  Future<Result<void>> _act(
    Future<Result<void>> Function(DpiEngine engine) action,
  ) async {
    final result = await action(ref.read(dpiEngineProvider));
    ref.invalidateSelf();
    return result;
  }
}

enum DpiEngineTask {
  install,
  remove;

  bool isDoneBy(DpiComponent component) => switch (this) {
    install => component == DpiComponent.installed,
    remove => component == DpiComponent.absent,
  };
}

sealed class DpiEngineWork {
  const DpiEngineWork();
}

final class DpiEngineWorking extends DpiEngineWork {
  const DpiEngineWorking(this.task);

  final DpiEngineTask task;
}

/// The helper is open to the account, and the person has to accept that.
final class DpiEngineExposed extends DpiEngineWork {
  const DpiEngineExposed(this.task);

  final DpiEngineTask task;
}

final class DpiEngineRefused extends DpiEngineWork {
  const DpiEngineRefused(this.task, this.failure);

  final DpiEngineTask task;
  final AppFailure failure;
}

/// Null while nothing was asked for. Kept alive, as the card that began it may
/// be left meanwhile. The outcome stays until the next task.
@Riverpod(keepAlive: true)
class DpiEngineWorkController extends _$DpiEngineWorkController {
  @override
  DpiEngineWork? build() => null;

  /// Does nothing while another task runs: each asks for rights.
  Future<void> begin(DpiEngineTask task, {bool acceptExposure = false}) async {
    if (state is DpiEngineWorking) return;
    state = DpiEngineWorking(task);
    final engine = ref.read(dpiEngineControllerProvider.notifier);
    final result = await switch (task) {
      DpiEngineTask.install => engine.install(acceptExposure: acceptExposure),
      DpiEngineTask.remove => engine.remove(acceptExposure: acceptExposure),
    };
    if (!ref.mounted) return;
    state = switch (result) {
      Success() => null,
      Failure(failure: DpiEngineFailure(reason: DpiEngineFailureReason.exposed))
          when !acceptExposure =>
        DpiEngineExposed(task),
      Failure(:final failure) => DpiEngineRefused(task, failure),
    };
  }

  DpiEngineTask? takeExposed() {
    final waiting = state;
    if (waiting is! DpiEngineExposed) return null;
    state = null;
    return waiting.task;
  }
}

/// What winws2 beside the live session is doing, as the service reports it.
@Riverpod(keepAlive: true)
class DpiEngineStateController extends _$DpiEngineStateController {
  @override
  DpiEngineState build() => DpiEngineState.off;

  void report(DpiEngineState engine) => state = engine;
}
