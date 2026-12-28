import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/logging/app_logger.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../home/connection_providers.dart';

part 'stalled_names_providers.g.dart';

const AppLogger _logger = AppLogger('stalled-names');

/// The sites the running session moved into the tunnel, gone with it.
@riverpod
List<String> stalledNames(Ref ref) => ref
    .watch(
      tunnelStatisticsControllerProvider.select(
        (statistics) => statistics.stalledNames.join('\n'),
      ),
    )
    .split('\n')
    .where((name) => name.isNotEmpty)
    .toList(growable: false);

/// The row goes with the next sample: the session is the one holding the list.
Future<void> forgetStalledName(WidgetRef ref, String name) async {
  try {
    await ref.read(tunnelChannelProvider).forgetAutoBypassName(name);
  } on Exception catch (error, stackTrace) {
    _logger.warning('A moved site was not let go', error, stackTrace);
  }
}
