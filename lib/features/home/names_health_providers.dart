import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/connection/names_watch.dart';
import 'connection_providers.dart';

export '../../domain/connection/names_watch.dart';

part 'names_health_providers.g.dart';

const AppLogger _logger = AppLogger('names');

/// The resolver of the running session, watched while nobody looks: the
/// diagnostics hub shows it and the snapshot counts its episodes.
@Riverpod(keepAlive: true)
class NamesHealth extends _$NamesHealth {
  @override
  NamesWatch build() {
    ref.listen<TunnelStatistics>(
      tunnelStatisticsControllerProvider,
      (_, next) => _onSample(next, DateTime.now()),
    );
    ref.listen<ConnectionStatus>(connectionStateControllerProvider, (_, next) {
      if (next == ConnectionStatus.disconnected) state = const NamesWatch();
    });
    return const NamesWatch();
  }

  void _onSample(TunnelStatistics sample, DateTime now) {
    final next = state.withSample(sample, now);
    if (next.degraded && !state.degraded) {
      final recent = next.recent;
      _logger.warning(
        'Names stopped resolving while the tunnel carries traffic: '
        '${recent.failed} of ${recent.asked} unanswered in '
        '${namesWindow.inSeconds} s',
      );
    }
    state = next;
  }
}
