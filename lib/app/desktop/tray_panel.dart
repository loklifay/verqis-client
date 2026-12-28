import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/connection/connection_state.dart';
import '../../features/home/connection_fallback_providers.dart';
import '../../features/home/connection_providers.dart';
import '../../features/home/next_attempt_providers.dart';
import '../../features/home/pause_control.dart';
import '../../features/servers/foreign_session_line.dart';
import '../../features/servers/server_labels.dart';
import '../../features/servers/servers_providers.dart';
import '../../shared/format/connection_state_label.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/byte_rate.dart';
import '../../shared/format/session_duration.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/private_text.dart';
import '../theme/tokens/tokens.dart';
import 'hover_target.dart';

/// Replaces the native context menu, which on Windows stays up until clicked
/// and cannot show a running clock.
class TrayPanel extends StatelessWidget {
  const TrayPanel({
    required this.onOpen,
    required this.onQuit,
    this.onHeight,
    super.key,
  });

  /// The height is a first guess, [onHeight] reports the real one.
  static const Size size = Size(304, 240);

  final VoidCallback onOpen;
  final VoidCallback onQuit;
  final ValueChanged<double>? onHeight;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;
    final report = onHeight;

    return Material(
      color: colors.surface,
      // The border and rounded corners are drawn by the native window.
      child: Padding(
        padding: EdgeInsets.all(spacing.lg),
        child: SingleChildScrollView(
          child: _Measured(
            onHeight: report == null
                ? null
                : (height) => report(height + spacing.lg * 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const _PanelHeader(),
                SizedBox(height: spacing.md),
                const _PanelTraffic(),
                SizedBox(height: spacing.lg),
                const _PanelToggle(),
                SizedBox(height: spacing.sm),
                const _PanelGiveUp(),
                _PanelActions(onOpen: onOpen, onQuit: onQuit),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The tray window is resized to fit, so long translations are not cut off.
class _Measured extends StatefulWidget {
  const _Measured({required this.child, this.onHeight});

  final Widget child;
  final ValueChanged<double>? onHeight;

  @override
  State<_Measured> createState() => _MeasuredState();
}

class _MeasuredState extends State<_Measured> {
  final GlobalKey _key = GlobalKey();

  double? _reported;

  @override
  Widget build(BuildContext context) {
    _reportAfterFrame();
    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _reportAfterFrame();
        return true;
      },
      child: SizeChangedLayoutNotifier(
        child: KeyedSubtree(key: _key, child: widget.child),
      ),
    );
  }

  void _reportAfterFrame() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _report());

  void _report() {
    final report = widget.onHeight;
    if (!mounted || report == null) return;
    if (_key.currentContext?.findRenderObject() case final RenderBox box) {
      final height = box.size.height;
      final reported = _reported;
      if (reported != null && (reported - height).abs() < 1) return;
      _reported = height;
      report(height);
    }
  }
}

class _PanelHeader extends ConsumerWidget {
  const _PanelHeader();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final status = ref.watch(displayedConnectionStatusProvider);
    final server = ref.watch(activeServerProvider);
    final foreign = ref.watch(foreignSessionProvider) != null;

    return Row(
      children: [
        Icon(
          AppIcons.connect,
          size: AppIconSize.md,
          color: status == ConnectionStatus.connected
              ? colors.success
              : colors.textMuted,
        ),
        SizedBox(width: context.spacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const _PanelState(),
              if (foreign)
                const ForeignSessionLine()
              else
                PrivateText(
                  server?.name ?? l10n.homeNoServer,
                  category: server == null
                      ? null
                      : ref.serverNamePrivacyOf(server),
                  style: context.typography.label.copyWith(
                    color: colors.textMuted,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
        SizedBox(width: context.spacing.sm),
        const _PanelClock(),
      ],
    );
  }
}

class _PanelState extends ConsumerWidget {
  const _PanelState();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(displayedConnectionStatusProvider);
    final next = ref.watch(nextAttemptProvider);
    if (next != null) ref.watch(nextAttemptCountdownProvider);
    final paused = pressResumes(
      status,
      ref.watch(pausedUntilControllerProvider),
    );
    return Text(
      trayStateLabel(
        AppLocalizations.of(context),
        status,
        stage: ref.watch(connectingStageControllerProvider),
        next: next,
        pauseLeft: paused ? ref.watch(pauseCountdownControllerProvider) : null,
      ),
      style: context.typography.body.copyWith(
        color: status == ConnectionStatus.failed && next == null
            ? context.colors.danger
            : context.colors.textPrimary,
      ),
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _PanelClock extends ConsumerWidget {
  const _PanelClock();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final elapsed = ref.watch(connectionDurationControllerProvider);
    return Text(
      formatSessionDuration(elapsed),
      style: context.typography.mono.copyWith(
        color: elapsed == Duration.zero
            ? context.colors.textMuted
            : context.colors.textPrimary,
      ),
    );
  }
}

class _PanelTraffic extends StatelessWidget {
  const _PanelTraffic();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      children: [
        _TrafficLine(
          icon: AppIcons.download,
          semanticLabel: l10n.homeDownload,
          received: true,
        ),
        SizedBox(height: context.spacing.xs),
        _TrafficLine(
          icon: AppIcons.upload,
          semanticLabel: l10n.homeUpload,
          received: false,
        ),
      ],
    );
  }
}

class _TrafficLine extends ConsumerWidget {
  const _TrafficLine({
    required this.icon,
    required this.semanticLabel,
    required this.received,
  });

  final IconData icon;
  final String semanticLabel;
  final bool received;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final statistics = ref.watch(tunnelStatisticsControllerProvider);
    final rate = received
        ? statistics.receivedBytesPerSecond
        : statistics.sentBytesPerSecond;
    final total = received ? statistics.receivedBytes : statistics.sentBytes;

    return Semantics(
      label: semanticLabel,
      child: Row(
        children: [
          Icon(icon, size: AppIconSize.sm, color: colors.textMuted),
          SizedBox(width: context.spacing.sm),
          Expanded(
            child: Text(
              formatByteRate(rate, l10n),
              style: context.typography.mono.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ),
          Text(
            formatByteAmount(total, l10n),
            style: context.typography.mono.copyWith(color: colors.textMuted),
          ),
        ],
      ),
    );
  }
}

class _PanelToggle extends ConsumerWidget {
  const _PanelToggle();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final status = ref.watch(displayedConnectionStatusProvider);
    final controller = ref.read(connectionFallbackControllerProvider.notifier);
    final retrying = ref.watch(
      nextAttemptProvider.select((next) => next != null),
    );

    final paused = pressResumes(
      status,
      ref.watch(pausedUntilControllerProvider),
    );

    return _PanelButton(
      icon: AppIcons.connect,
      label: retrying
          ? l10n.homeConnect
          : trayToggleLabel(l10n, status, paused: paused),
      emphasis: true,
      onPressed: switch (status) {
        _ when retrying => controller.retryNow,
        _ when paused => () => unawaited(resumeFromPause(ref, l10n)),
        ConnectionStatus.disconnecting => null,
        _ => controller.toggle,
      },
    );
  }
}

class _PanelGiveUp extends ConsumerWidget {
  const _PanelGiveUp();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final opens = ref.watch(networkOpensByStopProvider);
    if (!opens && ref.watch(nextAttemptProvider) == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.only(bottom: context.spacing.sm),
      child: _PanelButton(
        icon: opens ? AppIcons.networkOpen : AppIcons.close,
        label: opens ? l10n.homeOpenNetwork : l10n.homeCancelConnecting,
        onPressed: ref
            .read(connectionFallbackControllerProvider.notifier)
            .giveUp,
      ),
    );
  }
}

class _PanelActions extends StatelessWidget {
  const _PanelActions({required this.onOpen, required this.onQuit});

  final VoidCallback onOpen;
  final VoidCallback onQuit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      children: [
        Expanded(
          child: _PanelButton(
            icon: AppIcons.application,
            label: l10n.trayOpen,
            onPressed: onOpen,
          ),
        ),
        SizedBox(width: context.spacing.sm),
        Expanded(
          child: _PanelButton(
            icon: AppIcons.close,
            label: l10n.trayQuit,
            onPressed: onQuit,
          ),
        ),
      ],
    );
  }
}

class _PanelButton extends StatelessWidget {
  const _PanelButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.emphasis = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final enabled = onPressed != null;

    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: HoverTarget(
        onPressed: onPressed,
        builder: (context, highlighted) => AnimatedContainer(
          duration: context.motion.menu,
          padding: EdgeInsets.symmetric(
            horizontal: context.spacing.md,
            vertical: context.spacing.sm,
          ),
          decoration: BoxDecoration(
            color: switch ((emphasis, highlighted)) {
              (_, true) => colors.surfaceRaised,
              (true, false) => colors.surfaceSunken,
              (false, false) => Colors.transparent,
            },
            borderRadius: context.radii.smAll,
          ),
          child: Opacity(
            opacity: enabled ? 1 : 0.4,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: AppIconSize.sm, color: colors.textSecondary),
                SizedBox(width: context.spacing.sm),
                Flexible(
                  child: Text(
                    label,
                    style: context.typography.label.copyWith(
                      color: colors.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Shared by the panel and the icon's tooltip.
String trayStateLabel(
  AppLocalizations l10n,
  ConnectionStatus status, {
  required ConnectingStage stage,
  required NextAttempt? next,
  required Duration? pauseLeft,
}) {
  if (next != null) {
    return l10n.homeStateReconnectingIn(formatCountdown(next.secondsLeft));
  }
  if (pauseLeft != null) {
    return '${l10n.homeStatePaused} · ${formatCountdown(pauseLeft)}';
  }
  return connectionStateLabel(l10n, status, stage: stage);
}

/// The panel's button and the tray menu's item say the same.
String trayToggleLabel(
  AppLocalizations l10n,
  ConnectionStatus status, {
  required bool paused,
}) => switch (status) {
  _ when paused => l10n.homeResumeNow,
  ConnectionStatus.connected ||
  ConnectionStatus.disconnecting => l10n.homeDisconnect,
  ConnectionStatus.connecting => l10n.homeCancelConnecting,
  ConnectionStatus.failed => l10n.commonRetry,
  ConnectionStatus.disconnected => l10n.homeConnect,
};
