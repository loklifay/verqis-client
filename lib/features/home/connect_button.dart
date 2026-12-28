import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/haptics.dart';
import '../../data/platform/platform_providers.dart';
import '../../domain/connection/connection_fallback.dart';
import '../../domain/connection/connection_state.dart';
import '../../l10n/app_localizations.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../shared/format/connection_state_label.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/wallpaper_backing.dart';
import '../icons/icon_images_providers.dart';
import '../servers/servers_providers.dart';
import '../settings/connect_button_look_providers.dart';
import '../settings/settings_providers.dart';
import 'connect_button_face.dart';
import 'connect_readiness.dart';
import 'connection_fallback_providers.dart';
import '../traffic/traffic_providers.dart';
import 'connection_providers.dart';
import 'failure_look_providers.dart';
import 'failure_look_sheet.dart';
import 'fallback_notice.dart';
import 'home_cause_providers.dart';
import 'home_stage.dart';
import 'next_attempt_providers.dart';
import 'pause_control.dart';
import 'portal_pause.dart';

class ConnectButton extends ConsumerStatefulWidget {
  const ConnectButton({this.diameter = defaultDiameter, super.key});

  static const double defaultDiameter = ConnectButtonFace.defaultDiameter;

  final double diameter;

  @override
  ConsumerState<ConnectButton> createState() => _ConnectButtonState();
}

class _ConnectButtonState extends ConsumerState<ConnectButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final played = HomeStage.of(context);
    final live = played == null;
    final ConnectionStatus status =
        played?.status ?? ref.watch(displayedConnectionStatusProvider);
    final block = live ? ref.watch(connectBlockProvider) : null;
    final colors = context.colors;
    final spacing = context.spacing;
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(connectionFallbackControllerProvider.notifier);

    final paused = live && ref.watch(pausedUntilControllerProvider) != null;
    final retrying =
        live && ref.watch(nextAttemptProvider.select((next) => next != null));
    final failed = status == ConnectionStatus.failed && !retrying;
    final stateLabel = live
        ? liveStateLabel(ref, l10n)
        : connectionStateLabel(l10n, status);
    final actionLabel = switch (status) {
      _ when retrying => l10n.homeConnect,
      ConnectionStatus.disconnected when paused => l10n.homeResumeNow,
      ConnectionStatus.disconnected => l10n.homeConnect,
      ConnectionStatus.connecting => l10n.homeCancelConnecting,
      ConnectionStatus.connected ||
      ConnectionStatus.disconnecting => l10n.homeDisconnect,
      ConnectionStatus.failed => l10n.commonRetry,
    };

    final enabled = block == null && status != ConnectionStatus.disconnecting;

    void press() {
      if (!retrying) {
        unawaited(pressConnect(ref, l10n));
        return;
      }
      ref.read(hapticsControllerProvider.notifier).play(AppHaptic.press);
      unawaited(controller.retryNow());
    }

    final picture = ref.watch(connectButtonPictureControllerProvider);
    final ring = ConnectButtonFace(
      status: status,
      paused: paused,
      retrying: retrying,
      focused: _focused,
      skin: ref.watch(connectButtonSkinControllerProvider),
      picture: picture == null
          ? null
          : ref.watch(
              iconImagesControllerProvider.select(
                (state) => state.value?[picture.digest],
              ),
            ),
      elapsed: live ? null : HomeStage.elapsed,
      diameter: widget.diameter,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          enabled: enabled,
          label: '$stateLabel. $actionLabel',
          // Focusable while disabled too, or a remote is left holding nothing.
          child: FocusableActionDetector(
            autofocus: ref.watch(deviceTraitsControllerProvider).isTelevision,
            mouseCursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
            onShowFocusHighlight: (focused) =>
                setState(() => _focused = focused),
            actions: <Type, Action<Intent>>{
              if (enabled)
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) => press(),
                ),
            },
            child: GestureDetector(onTap: enabled ? press : null, child: ring),
          ),
        ),
        SizedBox(height: spacing.lg),
        WallpaperBacking(
          text: failed ? colors.danger : colors.textSecondary,
          child: Text(
            stateLabel,
            style: context.typography.subtitle.copyWith(
              color: failed ? colors.danger : colors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

/// Its own widget so a phone on its side can stand it beside the ring.
class ConnectActions extends ConsumerWidget {
  const ConnectActions({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final status = ref.watch(displayedConnectionStatusProvider);
    final block = ref.watch(connectBlockProvider);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const FallbackNotice(),
        if (ref.watch(failureLookOfferedProvider)) ...[
          SizedBox(height: spacing.xs),
          const FailureLookButton(),
        ],
        const OneWayInAdvice(),
        const PauseControl(),
        const PortalPause(),
        if (block != null && block != ConnectBlock.serviceUnavailable) ...[
          SizedBox(height: spacing.xs),
          _Blocked(block: block),
        ] else if (status == ConnectionStatus.failed) ...[
          SizedBox(height: spacing.xs),
          const _FailureReason(),
          if (ref.watch(loggingEnabledControllerProvider)) ...[
            SizedBox(height: spacing.sm),
            AppButton(
              label: l10n.homeShowLogs,
              icon: AppIcons.logs,
              variant: AppButtonVariant.text,
              onPressed: () => context.push(AppRoutes.logging),
            ),
          ],
        ],
      ],
    );
  }
}

/// The session in words: a pause and a cause outrank the bare state, as
/// «connected» over a server that keeps silent would be untrue.
String liveStateLabel(WidgetRef ref, AppLocalizations l10n) {
  final status = ref.watch(displayedConnectionStatusProvider);
  if (status == ConnectionStatus.disconnected &&
      ref.watch(pausedUntilControllerProvider) != null) {
    return _pausedLabel(ref, l10n);
  }
  if (ref.watch(nextAttemptProvider.select((next) => next != null))) {
    return l10n.homeStateReconnecting;
  }
  return _causeLabel(ref.watch(homeCauseControllerProvider), l10n) ??
      connectionStateLabel(
        l10n,
        status,
        stage: ref.watch(connectingStageControllerProvider),
      );
}

/// The causes that [HomeWarning.inRing] leaves to the line under the ring.
String? _causeLabel(HomeWarning? cause, AppLocalizations l10n) =>
    switch (cause) {
      HomeWarning.portal => l10n.failureTunnelCaptivePortal,
      HomeWarning.offline => l10n.failureTunnelNoInternet,
      HomeWarning.silence => l10n.multihopSilence,
      HomeWarning.unanswered => l10n.failureTunnelHandshake,
      HomeWarning.starved => l10n.homeServerAnswersInScraps,
      HomeWarning.service ||
      HomeWarning.killSwitchFailed ||
      HomeWarning.foreignTunnel ||
      HomeWarning.deadProxy ||
      HomeWarning.startGuard ||
      HomeWarning.proxyInUse ||
      HomeWarning.unsaved ||
      null => null,
    };

/// The network state is named only where a kill switch mode was chosen, and
/// read from the service: a portal pause opens it whatever the policy says.
String _pausedLabel(WidgetRef ref, AppLocalizations l10n) {
  final policy = ref.watch(activeTrafficPolicyProvider);
  if (policy.killSwitch == KillSwitchMode.off) return l10n.homeStatePaused;
  return ref.watch(killSwitchStateControllerProvider) ==
          KillSwitchState.blocking
      ? l10n.homeStatePausedClosed
      : l10n.homeStatePausedOpen;
}

class _FailureReason extends ConsumerWidget {
  const _FailureReason();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(connectionFallbackControllerProvider).phase ==
        FallbackPhase.exhausted) {
      return const SizedBox.shrink();
    }
    if (ref.watch(homeCauseControllerProvider)?.inRing ?? false) {
      return const SizedBox.shrink();
    }
    final failure = ref.watch(tunnelFailureControllerProvider);
    if (failure == null) return const SizedBox.shrink();

    return WallpaperBacking(
      text: context.colors.textMuted,
      child: Text(
        failure.localized(AppLocalizations.of(context)),
        style: context.typography.label.copyWith(
          color: context.colors.textMuted,
        ),
        textAlign: TextAlign.center,
      ),
    );
  }
}

class _Blocked extends ConsumerWidget {
  const _Blocked({required this.block});

  final ConnectBlock block;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final server = ref.watch(activeServerProvider);

    final (message, action, route) = switch (block) {
      ConnectBlock.noServer => (
        l10n.homeNoServer,
        l10n.homeNoServerAction,
        AppRoutes.setupSource,
      ),
      ConnectBlock.needsInstall => (
        l10n.homeNeedsInstall,
        l10n.homeNeedsInstallAction,
        server == null ? null : '${AppRoutes.serverDetails}?id=${server.id}',
      ),
      ConnectBlock.unsupportedProtocol => (
        l10n.homeUnsupportedProtocol,
        null,
        null,
      ),
      ConnectBlock.noProtocol => (
        l10n.homeNoProtocol,
        l10n.serverAddProtocol,
        server == null ? null : '${AppRoutes.serverDetails}?id=${server.id}',
      ),
      ConnectBlock.serviceUnavailable => (null, null, null),
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (message != null)
          Text(
            message,
            style: context.typography.label.copyWith(
              color: context.colors.textMuted,
            ),
            textAlign: TextAlign.center,
          ),
        if (action != null && route != null) ...[
          SizedBox(height: context.spacing.sm),
          AppButton(
            label: action,
            variant: AppButtonVariant.text,
            onPressed: () => context.push(route),
          ),
        ],
      ],
    );
  }
}
