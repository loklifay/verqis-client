import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../domain/traffic/dpi_strategy.dart';
import '../settings/settings_providers.dart';

part 'dpi_strategy_return.g.dart';

typedef DpiStrategySwap = ({DpiStrategy before, DpiStrategy chosen});

/// The last strategy chosen on purpose and the one it took the place of, held
/// until the application closes.
@Riverpod(keepAlive: true)
class DpiStrategySwapController extends _$DpiStrategySwapController {
  @override
  DpiStrategySwap? build() => null;

  void chose(DpiStrategy chosen, {required DpiStrategy before}) {
    if (chosen != before) state = (before: before, chosen: chosen);
  }

  void returned() => state = null;
}

/// The strategy to return to, null once the chosen one was edited or reset.
@Riverpod(keepAlive: true)
DpiStrategy? previousDpiStrategy(Ref ref) =>
    switch (ref.watch(dpiStrategySwapControllerProvider)) {
      (:final before, :final chosen)
          when chosen == ref.watch(dpiStrategyControllerProvider) =>
        before,
      _ => null,
    };
