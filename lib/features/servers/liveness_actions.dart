import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/tunnel/probe_result.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/screen_bar.dart';
import '../home/connection_providers.dart';
import 'liveness_providers.dart';
import 'servers_list.dart';

/// A measurement asked for by hand, of [only] or of the list's own servers.
/// A silence among its answers is explained once it is in.
Future<void> measureLiveness(BuildContext context, {Set<String>? only}) async {
  final l10n = AppLocalizations.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final toasts = container.read(toastQueueProvider.notifier);
  if (!container.read(connectionStateControllerProvider).isDown) {
    toasts.info(l10n.serverLivenessTunnelUp);
    return;
  }
  final liveness = container.read(serverLivenessControllerProvider.notifier);
  if (!await liveness.refresh(force: true, only: only)) return;
  final state = container.read(serverLivenessControllerProvider);
  final silent = only == null
      ? state.results.values.any((result) => result is ProbeSilence)
      : only.any((id) => state.ofServer(id) is ProbeSilence);
  if (silent) toasts.info(l10n.serverLivenessNote);
}

/// Measures, or stops the run under way, whoever started it. A list
/// narrowed by [shown] has only what it left measured.
AppScreenAction livenessAction(
  BuildContext context,
  WidgetRef ref, {
  required String tooltip,
  Set<String>? only,
  ShownServers? shown,
}) {
  final running = ref.watch(
    serverLivenessControllerProvider.select((state) => state.running),
  );
  if (running) {
    return AppScreenAction(
      icon: AppIcons.stop,
      tooltip: AppLocalizations.of(context).serverLivenessStop,
      onPressed: ref.read(serverLivenessControllerProvider.notifier).cancel,
    );
  }
  return AppScreenAction(
    icon: AppIcons.measure,
    tooltip: tooltip,
    onPressed: () =>
        unawaited(measureLiveness(context, only: shown?.narrowed ?? only)),
  );
}
