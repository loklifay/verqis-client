import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'telegram_community_providers.dart';
import 'traffic_providers.dart';

part 'list_upkeep.g.dart';

/// A desktop runs for days, and a daily list would otherwise arrive once. The
/// rule sources and the shared Telegram list each keep their own interval and
/// are asked apart, so one that fails leaves the other to arrive.
@Riverpod(keepAlive: true)
class ListUpkeep extends _$ListUpkeep {
  Timer? _timer;

  @override
  void build() {
    ref.onDispose(() => _timer?.cancel());
  }

  /// Called once, from the composition root.
  void start() {
    final every = ref.read(ruleSourceTickProvider);
    _timer?.cancel();
    _timer = every == null ? null : Timer.periodic(every, (_) => _check());
    _check();
  }

  void _check() {
    unawaited(
      ref.read(trafficPolicyControllerProvider.notifier).refreshStaleSources(),
    );
    unawaited(
      ref
          .read(telegramCommunityDomainsControllerProvider.notifier)
          .refreshIfDue(),
    );
  }
}
