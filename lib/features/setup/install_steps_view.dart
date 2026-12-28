import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/install/install_step.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_progress.dart';

String installStepLabel(InstallStep step, AppLocalizations l10n) =>
    switch (step) {
      InstallStep.checkAccess => l10n.installStepCheckAccess,
      InstallStep.checkServer => l10n.installStepCheckServer,
      InstallStep.installDocker => l10n.installStepInstallDocker,
      InstallStep.installPackages => l10n.installStepInstallPackages,
      InstallStep.checkPort => l10n.installStepCheckPort,
      InstallStep.prepareHost => l10n.installStepPrepareHost,
      InstallStep.buildContainer => l10n.installStepBuildContainer,
      InstallStep.runContainer => l10n.installStepRunContainer,
      InstallStep.configureContainer => l10n.installStepConfigureContainer,
      InstallStep.setupFirewall => l10n.installStepSetupFirewall,
      InstallStep.issueAccessKey => l10n.installStepIssueAccessKey,
      InstallStep.startContainer => l10n.installStepStartContainer,
      InstallStep.startTunnel => l10n.installStepStartTunnel,
      InstallStep.applyPatches => l10n.installStepApplyPatches,
      InstallStep.issueClientConfig => l10n.installStepIssueClientConfig,
    };

/// Every step at once: a bare spinner cannot tell a long step from a hang.
class InstallStepsView extends StatelessWidget {
  const InstallStepsView({
    required this.plan,
    required this.current,
    this.failed,
    super.key,
  });

  final List<InstallStep> plan;
  final InstallStep? current;
  final InstallStep? failed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final position = current == null ? plan.length : plan.indexOf(current!);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < plan.length; index++)
          Padding(
            padding: EdgeInsets.symmetric(vertical: spacing.sm),
            child: _StepRow(
              label: installStepLabel(plan[index], l10n),
              state: _stateOf(index, position),
            ),
          ),
        SizedBox(height: spacing.lg),
        AppProgress(
          value: plan.isEmpty
              ? 0
              : (position + (failed == null ? 1 : 0)) / plan.length,
          label: l10n.installProgress(
            failed == null ? position + 1 : position,
            plan.length,
          ),
        ),
      ],
    );
  }

  _StepState _stateOf(int index, int position) {
    if (failed != null && index == position) return _StepState.failed;
    if (index < position) return _StepState.done;
    if (index == position) return _StepState.running;
    return _StepState.pending;
  }
}

enum _StepState { done, running, failed, pending }

class _StepRow extends StatelessWidget {
  const _StepRow({required this.label, required this.state});

  final String label;
  final _StepState state;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typography = context.typography;

    final (color, text) = switch (state) {
      _StepState.done => (colors.success, colors.textSecondary),
      _StepState.running => (colors.accentText, colors.textPrimary),
      _StepState.failed => (colors.danger, colors.textPrimary),
      _StepState.pending => (colors.textMuted, colors.textMuted),
    };

    return Row(
      children: [
        SizedBox(
          width: AppIconSize.md,
          height: AppIconSize.md,
          child: switch (state) {
            _StepState.done => Icon(
              AppIcons.check,
              size: AppIconSize.md,
              color: color,
            ),
            _StepState.failed => Icon(
              AppIcons.close,
              size: AppIconSize.md,
              color: color,
            ),
            _StepState.running =>
              context.motion.isInstant
                  ? _Dot(color: color)
                  : Padding(
                      padding: EdgeInsets.all(context.spacing.xs / 2),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: color,
                      ),
                    ),
            _StepState.pending => _Dot(color: color),
          },
        ),
        SizedBox(width: context.spacing.md),
        Expanded(
          child: Text(label, style: typography.body.copyWith(color: text)),
        ),
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: context.spacing.sm,
      height: context.spacing.sm,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    ),
  );
}
