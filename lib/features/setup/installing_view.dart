import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/install/install_step.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import 'install_output_panel.dart';
import 'install_steps_view.dart';
import 'setup_providers.dart';

/// The same for a protocol and a service: only the plan differs.
class InstallingView extends ConsumerStatefulWidget {
  const InstallingView({
    required this.title,
    required this.doneLabel,
    required this.start,
    required this.onSucceeded,
    this.lead,
    super.key,
  });

  final String title;

  /// Above the progress, whatever its state.
  final Widget? lead;

  final String doneLabel;
  final Future<void> Function(WidgetRef ref) start;
  final void Function(BuildContext context, WidgetRef ref, Server server)
  onSucceeded;

  @override
  ConsumerState<InstallingView> createState() => _InstallingViewState();
}

class _InstallingViewState extends ConsumerState<InstallingView> {
  @override
  void initState() {
    super.initState();
    // The installation outlives this screen, so returning must not start another.
    if (ref.read(installControllerProvider).job == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _start());
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final progress = ref.watch(
      installControllerProvider.select((activity) => activity.progress),
    );

    ref.listen<InstallProgress>(
      installControllerProvider.select((activity) => activity.progress),
      _onProgress,
    );

    return AppScreen(
      title: widget.title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.lead case final lead?) ...[
            lead,
            SizedBox(height: spacing.lg),
          ],
          ...switch (progress) {
            InstallPending() => [
              AppStage(
                title: l10n.installStageTitle,
                status: l10n.installConnecting,
              ),
            ],
            InstallRunning(:final plan, :final step, :final isServerBusy) => [
              AppStage(
                title: l10n.installStageTitle,
                status: isServerBusy
                    ? l10n.installServerBusy
                    : installStepLabel(step, l10n),
                tone: isServerBusy
                    ? AppStatusTone.warning
                    : AppStatusTone.neutral,
                child: InstallStepsView(plan: plan, current: step),
              ),
              SizedBox(height: spacing.sm),
              AppHint(title: l10n.installTakesMinutes),
              SizedBox(height: spacing.lg),
              const InstallOutputPanel(),
              SizedBox(height: spacing.xl),
              AppHoldButton(
                label: l10n.installCancelConfirm,
                icon: AppIcons.stop,
                confirmTitle: l10n.installCancelTitle,
                confirmMessage: l10n.installCancelMessage,
                onConfirmed: ref
                    .read(installControllerProvider.notifier)
                    .cancel,
              ),
              SizedBox(height: spacing.xs),
              AppHint(title: l10n.installCancelMessage),
            ],
            InstallFailed(:final plan, :final step, :final failure) => [
              AppStage(
                title: l10n.installStageTitle,
                status: installStepLabel(step, l10n),
                tone: AppStatusTone.danger,
                child: InstallStepsView(
                  plan: plan,
                  current: step,
                  failed: step,
                ),
              ),
              SizedBox(height: spacing.lg),
              AppBanner(
                kind: AppMessageKind.error,
                title: l10n.installFailedTitle,
                message:
                    '${installStepLabel(step, l10n)} — '
                    '${failure.localized(l10n)}',
                action: AppButton(
                  label: l10n.commonRetry,
                  variant: AppButtonVariant.text,
                  onPressed: _start,
                ),
              ),
              SizedBox(height: spacing.lg),
              const InstallOutputPanel(),
              SizedBox(height: spacing.xl),
              AppButton(
                label: l10n.commonClose,
                variant: AppButtonVariant.tonal,
                expand: true,
                onPressed: _close,
              ),
            ],
            InstallCancelled() => [
              AppBanner(
                kind: AppMessageKind.info,
                title: l10n.installCancelled,
                message: l10n.installCancelMessage,
              ),
              SizedBox(height: spacing.xl),
              AppButton(
                label: l10n.commonClose,
                variant: AppButtonVariant.tonal,
                expand: true,
                onPressed: _close,
              ),
            ],
            // Only after a run the process did not survive.
            InstallInterrupted() => [
              AppBanner(
                kind: AppMessageKind.warning,
                message: l10n.installInterrupted,
              ),
            ],
            InstallSucceeded() => [
              AppBanner(
                kind: AppMessageKind.success,
                message: widget.doneLabel,
              ),
            ],
          },
        ],
      ),
    );
  }

  /// A retry runs what the controller holds: the draft's screen may be gone.
  Future<void> _start() {
    final controller = ref.read(installControllerProvider.notifier);
    if (ref.read(installControllerProvider).job != null) {
      return controller.retry();
    }
    return widget.start(ref);
  }

  void _close() {
    ref.read(installControllerProvider.notifier).dismiss();
    Navigator.of(context).pop();
  }

  void _onProgress(InstallProgress? previous, InstallProgress next) {
    if (next case InstallSucceeded(:final server, :final accessKeyFailure)) {
      // A toast, since this screen leaves the moment this returns.
      if (accessKeyFailure != null) {
        final l10n = AppLocalizations.of(context);
        ref
            .read(toastQueueProvider.notifier)
            .warning(
              l10n.installAccessKeyFailed,
              description: accessKeyFailure.localized(l10n),
            );
      }
      widget.onSucceeded(context, ref, server);
    }
  }
}
