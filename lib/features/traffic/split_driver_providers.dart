import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/result.dart';
import '../../app/desktop/desktop_providers.dart';
import '../../data/desktop/service_providers.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/traffic/split_driver.dart';

part 'split_driver_providers.g.dart';

/// The desktop service. Android uses `VpnService.Builder`.
@Riverpod(keepAlive: true)
SplitDriver splitDriver(Ref ref) => hasDesktopService
    ? ServiceSplitDriver(
        ref.watch(serviceClientProvider),
        ref.watch(elevatorProvider),
      )
    : const UnsupportedSplitDriver();

/// Kept alive: the next connection's config is built from it on the way into
/// `start`, where nothing can wait for a rebuild.
@Riverpod(keepAlive: true)
class SplitDriverController extends _$SplitDriverController {
  @override
  Future<SplitDriverStatus> build() {
    // Both directions, since a dead service may leave «taken by another client» shown.
    ref.listen(desktopServiceStatusProvider, (previous, next) {
      if (previous?.value != next.value) ref.invalidateSelf();
    });
    return ref.watch(splitDriverProvider).status();
  }

  Future<Result<void>> install({bool acceptExposure = false}) =>
      _act((driver) => driver.install(acceptExposure: acceptExposure));

  Future<Result<void>> uninstall({bool acceptExposure = false}) =>
      _act((driver) => driver.uninstall(acceptExposure: acceptExposure));

  Future<Result<void>> take({
    required bool manual,
    bool acceptExposure = false,
  }) => _act(
    (driver) => driver.take(manual: manual, acceptExposure: acceptExposure),
  );

  Future<Result<void>> giveBack({bool acceptExposure = false}) =>
      _act((driver) => driver.giveBack(acceptExposure: acceptExposure));

  Future<Result<void>> _act(
    Future<Result<void>> Function(SplitDriver driver) action,
  ) async {
    final result = await action(ref.read(splitDriverProvider));
    ref.invalidateSelf();
    return result;
  }
}
