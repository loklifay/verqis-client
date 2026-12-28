import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logging/app_logger.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/traffic/dpi_strategy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/message_kind.dart';
import '../home/connection_providers.dart';
import '../home/live_reconfigure_providers.dart';
import '../settings/experimental_confirm.dart';
import '../settings/settings_providers.dart';
import 'dpi_preset_labels.dart';
import 'dpi_strategy_return.dart';

const AppLogger _logger = AppLogger('dpi');

/// Longer than the settling of an edit and a core reload together.
const Duration _liveAnswerTimeout = Duration(seconds: 30);

/// Stores [strategy] unless it starts faking a stream and the person declines
/// the price. Answers whether it was stored. A refused write is reported here
/// for every caller.
Future<bool> adoptDpiStrategy(
  BuildContext context,
  WidgetRef ref,
  DpiStrategy strategy,
) async {
  if (strategy.fakesStream &&
      !ref.read(dpiStrategyControllerProvider).fakesStream) {
    final accepted = await confirmExperimental(
      context,
      ref,
      ExperimentalFeature.dpiFakeStream,
    );
    if (!accepted || !context.mounted) return false;
  }
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  if (await ref.read(dpiStrategyControllerProvider.notifier).set(strategy)) {
    return true;
  }
  toasts.error(l10n.dpiStrategyNotSaved);
  return false;
}

/// [adoptDpiStrategy] for a choice made on purpose, then what became of it and
/// the way back. [onStored] runs before the session answers.
Future<void> applyDpiStrategy(
  BuildContext context,
  WidgetRef ref,
  DpiStrategy strategy, {
  VoidCallback? onStored,
}) async {
  final l10n = AppLocalizations.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final before = ref.read(dpiStrategyControllerProvider);
  if (!await adoptDpiStrategy(context, ref, strategy) || !context.mounted) {
    return;
  }
  container
      .read(dpiStrategySwapControllerProvider.notifier)
      .chose(strategy, before: before);
  onStored?.call();
  await _reportStored(
    container,
    l10n,
    strategy,
    onUndo: strategy == before
        ? null
        : () {
            if (container.read(dpiStrategyControllerProvider) == strategy) {
              unawaited(returnDpiStrategy(container, l10n));
            }
          },
  );
}

/// Puts back the strategy the last choice replaced. It was in force before, so
/// its price is not asked again.
Future<void> returnDpiStrategy(
  ProviderContainer container,
  AppLocalizations l10n,
) async {
  final previous = container.read(previousDpiStrategyProvider);
  if (previous == null) return;
  if (!await container
      .read(dpiStrategyControllerProvider.notifier)
      .set(previous)) {
    container.read(toastQueueProvider.notifier).error(l10n.dpiStrategyNotSaved);
    return;
  }
  container.read(dpiStrategySwapControllerProvider.notifier).returned();
  await _reportStored(container, l10n, previous);
}

/// Says what became of a strategy just stored: left for the next connection,
/// or handed to the session and taken or refused there.
Future<void> _reportStored(
  ProviderContainer container,
  AppLocalizations l10n,
  DpiStrategy strategy, {
  VoidCallback? onUndo,
}) async {
  final toasts = container.read(toastQueueProvider.notifier);
  void say(AppMessageKind kind, String title, {String? description}) =>
      onUndo == null
      ? toasts.show(kind, title, description: description)
      : toasts.undoable(
          title,
          kind: kind,
          description: description,
          undoLabel: l10n.commonUndo,
          onUndo: onUndo,
        );
  if (container.read(connectionStateControllerProvider) !=
      ConnectionStatus.connected) {
    say(
      AppMessageKind.success,
      l10n.dpiStrategySaved,
      description: l10n.commonAppliesAfterReconnect,
    );
    return;
  }
  final which = dpiStrategyLabel(strategy, l10n);
  // The session's config does not carry it, as with the bypass turned off.
  if (container.read(unsentConfigDigestProvider) == null) {
    say(AppMessageKind.success, l10n.dpiStrategySaved, description: which);
    return;
  }
  final answer = container.read(liveReconfigureProvider.notifier).nextAnswer();
  final working = toasts.working(l10n.dpiStrategyApplying);
  final taken = await answer.timeout(
    _liveAnswerTimeout,
    onTimeout: () {
      _logger.warning('The session did not answer the new strategy in time');
      return null;
    },
  );
  toasts.dismiss(working);
  switch (taken) {
    case true:
      say(AppMessageKind.success, l10n.dpiProbeApplied, description: which);
    case false:
      say(AppMessageKind.warning, l10n.dpiStrategyRefusedLive);
    case null:
      say(
        AppMessageKind.success,
        l10n.dpiStrategySaved,
        description: l10n.commonAppliesAfterReconnect,
      );
  }
}
