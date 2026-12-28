import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/install/install_step.dart';
import '../../features/setup/install_labels.dart';
import '../../features/setup/setup_providers.dart';
import '../../l10n/app_localizations.dart';
import '../icons/app_icons.dart';
import 'focus_ring.dart';

/// Shows an installation from anywhere but its own screen. A failure stays
/// until answered: a server in an unknown state is behind it.
class InstallBubble extends ConsumerWidget {
  const InstallBubble({super.key});

  static const double diameter = 52;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    ref.listen<InstallActivity>(installControllerProvider, (previous, next) {
      if (next.progress is InstallCancelled && next.job != null) {
        ref.read(installControllerProvider.notifier).dismiss();
      }
    });
    final activity = ref.watch(installControllerProvider);
    final job = activity.job;
    if (job == null) return const SizedBox.shrink();

    if (GoRouterState.of(context).uri.path == Uri.parse(job.route).path) {
      return const SizedBox.shrink();
    }

    final progress = activity.progress;
    final failed = progress is InstallFailed;
    // The server carried on alone after the process died: state unknown.
    final interrupted = progress is InstallInterrupted;
    final name = installTargetName(job.target, l10n);
    final colors = context.colors;

    return Padding(
      padding: EdgeInsets.all(context.spacing.lg),
      child: Semantics(
        button: true,
        label:
            '${switch (progress) {
              InstallFailed() => l10n.installFailedTitle,
              InstallInterrupted() => l10n.installInterrupted,
              _ => l10n.installOngoing,
            }} · $name',
        child: FocusRing(
          circle: true,
          child: Material(
            color: switch (progress) {
              InstallFailed() => colors.danger,
              InstallInterrupted() => colors.warning,
              _ => colors.surfaceRaised,
            },
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            elevation: 6,
            shadowColor: colors.scrim,
            child: InkWell(
              onTap: () {
                if (interrupted) {
                  ref.read(installControllerProvider.notifier).dismiss();
                }
                unawaited(context.push(job.route));
              },
              child: SizedBox.square(
                dimension: diameter,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (!failed && !interrupted) _Ring(progress: progress),
                    Icon(
                      switch (progress) {
                        InstallFailed() => AppIcons.error,
                        InstallInterrupted() => AppIcons.warning,
                        _ => AppIcons.install,
                      },
                      size: AppIconSize.md,
                      color: failed || interrupted
                          ? colors.onAccent
                          : colors.textPrimary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Empty before the first step rather than a spinner, which in a small disc
/// reads as a second control.
class _Ring extends StatelessWidget {
  const _Ring({required this.progress});

  final InstallProgress progress;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: InstallBubble.diameter - 8,
    child: CircularProgressIndicator(
      value: switch (progress) {
        InstallRunning(:final plan, :final position) => position / plan.length,
        _ => null,
      },
      strokeWidth: 3,
      color: context.colors.accentText,
      backgroundColor: context.colors.surface,
    ),
  );
}
