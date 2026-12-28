import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/platform/haptics.dart';
import '../../domain/connection/connection_state.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_dialog.dart';
import '../../shared/widgets/app_duration_picker.dart';
import '../../shared/widgets/app_reveal.dart';
import '../settings/background_work_notice.dart';
import '../settings/settings_providers.dart';
import '../traffic/traffic_providers.dart';
import 'connection_fallback_providers.dart';
import 'connection_providers.dart';
import 'home_stage.dart';
import '../../shared/widgets/app_modal.dart';

const Duration defaultPause = Duration(minutes: 15);

/// A control of its own rather than a long press on the ring: an undrawn
/// gesture is never found.
class PauseControl extends ConsumerWidget {
  const PauseControl({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final played = HomeStage.of(context);
    final status =
        played?.status ?? ref.watch(connectionStateControllerProvider);
    final paused =
        played == null && ref.watch(pausedUntilControllerProvider) != null;
    final l10n = AppLocalizations.of(context);
    // The system restarts an always-on VPN within seconds, so a pause cannot hold.
    final refused =
        !paused &&
        ref.watch(
          systemAlwaysOnControllerProvider.select((it) => it.alwaysOn == true),
        );

    final offered = paused || status == ConnectionStatus.connected;

    return AppReveal(
      child: !offered
          ? null
          : Padding(
              padding: EdgeInsets.only(top: context.spacing.md),
              child: refused
                  ? Text(
                      l10n.homePauseAlwaysOn,
                      style: context.typography.label.copyWith(
                        color: context.colors.textMuted,
                      ),
                      textAlign: TextAlign.center,
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppButton(
                          label: paused ? l10n.homeResumeNow : l10n.homePause,
                          icon: AppIcons.pause,
                          variant: AppButtonVariant.text,
                          onPressed: paused
                              ? () => unawaited(resumeFromPause(ref, l10n))
                              : () => _offer(context, ref, l10n),
                        ),
                        if (paused) const _PauseBackgroundWork(),
                      ],
                    ),
            ),
    );
  }

  Future<void> _offer(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final duration = await showAppDurationPicker(
      context: context,
      title: l10n.homePause,
      confirmLabel: l10n.pausePickerStart,
      initial: defaultPause,
    );
    if (duration == null || !context.mounted) return;
    await _pause(context, ref, l10n, duration);
  }

  Future<void> _pause(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    Duration duration,
  ) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    final controller = ref.read(connectionStateControllerProvider.notifier);

    bool? opens;
    var remembered = true;
    if (ref.read(activeTrafficPolicyProvider).pauseNeedsAnswer) {
      opens = await _askPauseKillSwitch(context: context, l10n: l10n);
      if (opens == null) return;
      final saved = await ref
          .read(trafficPolicyControllerProvider.notifier)
          .setPauseOpensNetwork(opens: opens);
      remembered = saved is Success<void>;
    }

    ref.read(hapticsControllerProvider.notifier).play(AppHaptic.press);
    switch (await controller.pause(duration, openNetwork: opens)) {
      case Failure(:final failure):
        toasts.failure(failure, l10n);
      case Success():
        break;
    }
    if (!remembered) toasts.warning(l10n.pauseKillSwitchNotRemembered);
  }
}

/// Whether a press brings the paused session back: one coming up has left the
/// pause.
bool pressResumes(ConnectionStatus status, PauseEnd? pause) =>
    pause != null && status == ConnectionStatus.disconnected;

/// The press of the connect button, the same wherever it is made from.
Future<void> pressConnect(WidgetRef ref, AppLocalizations l10n) {
  if (pressResumes(
    ref.read(displayedConnectionStatusProvider),
    ref.read(pausedUntilControllerProvider),
  )) {
    return resumeFromPause(ref, l10n);
  }
  ref.read(hapticsControllerProvider.notifier).play(AppHaptic.press);
  return ref.read(connectionFallbackControllerProvider.notifier).toggle();
}

/// Raises the session the pause took down, whatever is chosen since.
Future<void> resumeFromPause(WidgetRef ref, AppLocalizations l10n) async {
  final toasts = ref.read(toastQueueProvider.notifier);
  ref.read(hapticsControllerProvider.notifier).play(AppHaptic.press);
  switch (await ref
      .read(connectionStateControllerProvider.notifier)
      .resumeNow()) {
    case Failure(:final failure):
      toasts.failure(failure, l10n);
    case Success():
      break;
  }
}

/// Battery optimisation stops a service waiting with no tunnel first.
class _PauseBackgroundWork extends ConsumerWidget {
  const _PauseBackgroundWork();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!backgroundWorkMissing(ref)) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.backgroundWorkPause,
          style: context.typography.label.copyWith(
            color: context.colors.textMuted,
          ),
          textAlign: TextAlign.center,
        ),
        AppButton(
          label: l10n.backgroundWorkAllow,
          variant: AppButtonVariant.text,
          onPressed: () => unawaited(askForBackgroundWork(ref, l10n)),
        ),
      ],
    );
  }
}

/// Asked once and remembered, with no default. Null is a dismissed dialog and
/// does not pause.
Future<bool?> _askPauseKillSwitch({
  required BuildContext context,
  required AppLocalizations l10n,
}) => showAppDialog<bool>(
  context: context,
  builder: (context) => AppDialog(
    icon: AppIcons.pause,
    title: l10n.pauseKillSwitchTitle,
    message: l10n.pauseKillSwitchMessage,
    answers: [
      AppAnswer.dismiss(
        label: l10n.pauseKillSwitchClosed,
        onPressed: () => Navigator.of(context).pop(false),
      ),
      AppAnswer(
        label: l10n.pauseKillSwitchOpen,
        onPressed: () => Navigator.of(context).pop(true),
      ),
    ],
  ),
);
