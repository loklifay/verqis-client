import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/router.dart';
import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/theme_providers.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/backup/local_copies.dart';
import '../../data/storage/storage_providers.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/byte_rate.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_menu.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/brand_mark.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/breakpoints.dart';
import '../../shared/widgets/private_text.dart';
import '../../shared/widgets/wallpaper_backdrop.dart';
import '../servers/server_dropdown.dart';
import '../servers/server_shortcuts.dart';
import '../servers/servers_providers.dart';
import '../setup/setup_paths.dart';
import '../settings/proxy_providers.dart';
import 'connect_button.dart';
import 'connection_providers.dart';
import 'give_up_control.dart';
import 'home_cause_banner.dart';
import 'home_features.dart';
import 'home_stage.dart';
import 'pause_control.dart';
import 'retracted_line.dart';
import 'traffic_sparkline.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  static const double contentWidth = 520;

  static const double splitContentWidth = 840;

  /// No server and no local session: the welcome stands where the ring would.
  static bool welcomes(WidgetRef ref) {
    final servers = ref.watch(serversControllerProvider).value;
    return servers != null &&
        servers.servers.isEmpty &&
        !ref.watch(localSessionActiveProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final layout = AppLayout.of(context);
    final played = HomeStage.of(context) != null;
    final empty = !played && welcomes(ref);
    // The ring's height is a setting of the upright layout alone.
    final split = !played && _sideBySide(context, layout) && !empty;
    final upright = !split && !empty;

    return ServerShortcuts(
      child: AppScreen(
        title: layout == AppLayout.compact ? l10n.screenHome : null,
        leading: layout == AppLayout.compact ? const BrandMark() : null,
        maxContentWidth: split ? splitContentWidth : contentWidth,
        showBack: false,
        bottom: upright ? const _Foot() : null,
        scrollable: empty,
        backdrop: const WallpaperBackdrop(),
        child: switch ((empty, split)) {
          (true, _) => const _Welcome(),
          (_, true) => const _SplitBody(),
          _ => const _UprightBody(),
        },
      ),
    );
  }
}

/// A window at least twice as wide as tall leaves the upright column a strip
/// in the middle of empty sides.
bool _sideBySide(BuildContext context, AppLayout layout) {
  if (layout == AppLayout.landscape) return true;
  final size = MediaQuery.sizeOf(context);
  return layout.hasSidebar && size.width >= size.height * 2;
}

/// Only the size: the ring is centred in what the header and the foot leave,
/// so it rises on its own once the traffic appears.
double _uprightRing(double windowHeight) {
  // Everything in the upright layout whose height does not depend on the ring.
  const double surroundings = 230;
  const double floor = 140;

  return math.max(
    floor,
    math.min(ConnectButton.defaultDiameter, windowHeight - surroundings),
  );
}

/// The offset depends on the tunnel because what surrounds the ring does.
class _UprightBody extends ConsumerWidget {
  const _UprightBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final played = HomeStage.of(context);
    final connected =
        played?.connected ??
        ref.watch(connectionStateControllerProvider) ==
            ConnectionStatus.connected;
    final int offset =
        played?.offset ??
        (connected
            ? ref.watch(connectedButtonOffsetControllerProvider)
            : ref.watch(connectButtonOffsetControllerProvider));
    final ring = _uprightRing(MediaQuery.sizeOf(context).height);

    return _Centred(
      bias: offset / 100,
      onFreeRoom: played?.onFreeRoom,
      child: played == null
          ? _Upright(ring: ring)
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConnectButton(diameter: ring),
                const PauseControl(),
              ],
            ),
    );
  }
}

class _Upright extends StatelessWidget {
  const _Upright({required this.ring});

  final double ring;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const HomeCauseBanner(),
      ConnectButton(diameter: ring),
      const RetractedLine(),
      const ConnectActions(),
      const HomeFeatureRow(),
      const _ProxyMark(),
      const _SystemTunnelMark(),
      const _KillSwitchMark(),
      const GiveUpControl(),
      const _TrustedNetworkMark(),
    ],
  );
}

class _Foot extends StatelessWidget {
  const _Foot();

  @override
  Widget build(BuildContext context) => const Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [_TrafficSection(), ServerDropdown(openUpwards: true)],
  );
}

class _SplitBody extends StatelessWidget {
  const _SplitBody();

  static double ringFor(double height) =>
      math.max(120, math.min(ConnectButton.defaultDiameter, height - 160));

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: _Centred(
          child: ConnectButton(
            diameter: ringFor(MediaQuery.sizeOf(context).height),
          ),
        ),
      ),
      SizedBox(width: context.spacing.lg),
      Expanded(
        // Pinned to the foot: opening upwards from mid-screen has no room.
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Expanded(
              child: _Centred(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    HomeCauseBanner(),
                    RetractedLine(),
                    ConnectActions(),
                    HomeFeatureRow(),
                    _ProxyMark(),
                    _SystemTunnelMark(),
                    _KillSwitchMark(),
                    GiveUpControl(),
                    _TrustedNetworkMark(),
                    _TrafficSection(),
                  ],
                ),
              ),
            ),
            SizedBox(height: context.spacing.sm),
            const ServerDropdown(openUpwards: true),
          ],
        ),
      ),
    ],
  );
}

/// Centred while it fits, scrolled once it does not. A negative [bias] moves
/// it up, as a share of the room left over.
class _Centred extends StatelessWidget {
  const _Centred({required this.child, this.bias = 0, this.onFreeRoom});

  final Widget child;
  final double bias;

  /// Set on a played home, which follows a finger and so moves at once.
  final ValueSetter<double>? onFreeRoom;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final alignment = Alignment(0, bias);
      final onFreeRoom = this.onFreeRoom;
      return SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: onFreeRoom == null
              ? AnimatedAlign(
                  alignment: alignment,
                  duration: context.motion.connect,
                  curve: context.motion.standard,
                  child: child,
                )
              : Align(
                  alignment: alignment,
                  child: _FreeRoomGauge(
                    room: constraints.maxHeight,
                    onFreeRoom: onFreeRoom,
                    child: child,
                  ),
                ),
        ),
      );
    },
  );
}

class _FreeRoomGauge extends SingleChildRenderObjectWidget {
  const _FreeRoomGauge({
    required this.room,
    required this.onFreeRoom,
    super.child,
  });

  final double room;
  final ValueSetter<double> onFreeRoom;

  @override
  _RenderFreeRoomGauge createRenderObject(BuildContext context) =>
      _RenderFreeRoomGauge(room: room, onFreeRoom: onFreeRoom);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFreeRoomGauge renderObject,
  ) {
    renderObject
      ..room = room
      ..onFreeRoom = onFreeRoom;
  }
}

class _RenderFreeRoomGauge extends RenderProxyBox {
  _RenderFreeRoomGauge({required this.room, required this.onFreeRoom});

  double room;
  ValueSetter<double> onFreeRoom;

  @override
  void performLayout() {
    super.performLayout();
    onFreeRoom(math.max(0, room - size.height));
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return Padding(
      padding: EdgeInsets.only(top: spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const HomeCauseBanner(),
          const RetractedLine(),
          SizedBox(height: spacing.xl),
          AppEmptyState(
            icon: AppIcons.server,
            title: l10n.homeWelcomeTitle,
            message: l10n.homeWelcomeMessage,
          ),
          SizedBox(height: spacing.lg),
          const SetupPaths(),
          const _LocalCopyHint(),
          SizedBox(height: spacing.sm),
          AppButton(
            label: l10n.screenIntro,
            icon: AppIcons.info,
            variant: AppButtonVariant.text,
            expand: true,
            onPressed: () => context.push(AppRoutes.intro),
          ),
        ],
      ),
    );
  }
}

/// Right after a server was deleted is when somebody looks for the way back.
class _LocalCopyHint extends ConsumerWidget {
  const _LocalCopyHint();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copies = switch (ref.watch(localCopiesProvider).value) {
      Success(:final value) => value,
      Failure() || null => const <LocalCopy>[],
    };
    if (copies.isEmpty) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final date = DateFormat.yMMMd(Localizations.localeOf(context).toString())
        .add_Hm()
        .format(copies.first.takenAt.toLocal());
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.homeLocalCopy(date),
            textAlign: TextAlign.center,
            style: context.typography.body.copyWith(
              color: context.colors.textMuted,
            ),
          ),
          AppButton(
            label: l10n.homeLocalCopyOpen,
            icon: AppIcons.backup,
            variant: AppButtonVariant.text,
            expand: true,
            onPressed: () =>
                GoRouter.of(context).openSetting(SettingLink.backupLocalCopies),
          ),
        ],
      ),
    );
  }
}

/// What the button will raise when that is not the tunnel, and once the port
/// is open, its address.
class _ProxyMark extends ConsumerWidget {
  const _ProxyMark();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final session = ref.watch(proxySessionControllerProvider);
    final profile = ref.watch(activeProxyProfileProvider);
    final color = context.colors.textMuted;

    final line = session.running
        ? 'socks5h://${ref.watch(proxyAddressProvider)}'
        : profile.enabled
        ? l10n.homeProxyNotice
        : null;

    return AppReveal(
      child: line == null
          ? null
          : Padding(
              padding: EdgeInsets.only(top: context.spacing.md),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.connection, size: AppIconSize.sm, color: color),
                  SizedBox(width: context.spacing.sm),
                  Flexible(
                    child: session.running
                        ? GestureDetector(
                            onTap: () => unawaited(copyText(ref, l10n, line)),
                            child: PrivateText(
                              line,
                              category: PrivacyCategory.addresses,
                              style: context.typography.label.copyWith(
                                color: color,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          )
                        : Text(
                            line,
                            style: context.typography.label.copyWith(
                              color: color,
                            ),
                            textAlign: TextAlign.center,
                          ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// Said before the connect, not after: what does not act is the whole policy.
class _SystemTunnelMark extends ConsumerWidget {
  const _SystemTunnelMark();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shown = ref.watch(sessionRunsInSystemProvider);
    final color = context.colors.textMuted;

    return AppReveal(
      child: !shown
          ? null
          : Padding(
              padding: EdgeInsets.only(top: context.spacing.md),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.protocol, size: AppIconSize.sm, color: color),
                  SizedBox(width: context.spacing.sm),
                  Flexible(
                    child: Text(
                      AppLocalizations.of(context).homeIkev2Notice,
                      style: context.typography.label.copyWith(color: color),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// A strict mode with no tunnel blocks everything, which otherwise looks like
/// a broken router.
class _KillSwitchMark extends ConsumerWidget {
  const _KillSwitchMark();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blocking =
        ref.watch(killSwitchStateControllerProvider) ==
            KillSwitchState.blocking &&
        ref.watch(pausedUntilControllerProvider) == null &&
        ref.watch(connectionStateControllerProvider) !=
            ConnectionStatus.connected;
    final message = blocking
        ? AppLocalizations.of(context).homeKillSwitchBlocking
        : null;
    final color = context.colors.warning;

    return AppReveal(
      child: message == null
          ? null
          : Padding(
              padding: EdgeInsets.only(top: context.spacing.md),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.killSwitch, size: AppIconSize.sm, color: color),
                  SizedBox(width: context.spacing.sm),
                  Flexible(
                    child: Text(
                      message,
                      style: context.typography.label.copyWith(color: color),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// Why the tunnel is down when a trusted-network rule or the sign-in page of
/// the network put it there.
class _TrustedNetworkMark extends ConsumerWidget {
  const _TrustedNetworkMark();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final portal = ref.watch(portalHoldControllerProvider);
    final held = portal || ref.watch(trustedNetworkHoldControllerProvider);
    final color = context.colors.textMuted;

    return AppReveal(
      child: !held
          ? null
          : Padding(
              padding: EdgeInsets.only(top: context.spacing.md),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    portal ? AppIcons.dns : AppIcons.trustedNetworks,
                    size: AppIconSize.sm,
                    color: color,
                  ),
                  SizedBox(width: context.spacing.sm),
                  Flexible(
                    child: Text(
                      portal ? l10n.homePortalHold : l10n.homeTrustedNetwork,
                      style: context.typography.label.copyWith(color: color),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _TrafficSection extends ConsumerWidget {
  const _TrafficSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status =
        HomeStage.of(context)?.status ??
        ref.watch(connectionStateControllerProvider);
    final counted = !ref.watch(sessionRunsInSystemProvider);
    final spacing = context.spacing;
    final section = Column(
      children: [
        const TrafficSparkline(),
        SizedBox(height: spacing.lg),
        const _RateRow(),
        SizedBox(height: spacing.sm),
        const _SessionTotal(),
        const _SecondChannel(),
        SizedBox(height: spacing.lg),
      ],
    );

    // Only while connected: a cancelled connect passes through `disconnecting` too.
    return AppReveal(
      child: status != ConnectionStatus.connected || !counted
          ? null
          : appTrafficSupported
          ? Semantics(
              button: true,
              label: AppLocalizations.of(context).appMonitorTitle,
              child: AppMenuAnchor(
                entries: const <AppMenuEntry>[],
                onTap: () => unawaited(context.push(AppRoutes.appMonitor)),
                child: section,
              ),
            )
          : section,
    );
  }
}

class _RateRow extends StatelessWidget {
  const _RateRow();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Wrap(
      alignment: WrapAlignment.spaceEvenly,
      spacing: context.spacing.xl,
      runSpacing: context.spacing.sm,
      children: [
        _RateCounter(
          icon: AppIcons.download,
          semanticLabel: l10n.homeDownload,
          received: true,
        ),
        _RateCounter(
          icon: AppIcons.upload,
          semanticLabel: l10n.homeUpload,
          received: false,
        ),
      ],
    );
  }
}

/// The two totals are never added: one went through the tunnel, the other
/// past it.
class _SessionTotal extends ConsumerWidget {
  const _SessionTotal();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final live = HomeStage.of(context) == null;
    final statistics = live
        ? ref.watch(tunnelStatisticsControllerProvider)
        : HomeStage.statistics;
    final classifying = live && ref.watch(classifyingSessionProvider);
    final estimating = live && ref.watch(estimatingBypassProvider);
    final style = context.typography.label.copyWith(
      color: context.colors.textMuted,
    );

    if (live && ref.watch(localSessionActiveProvider)) {
      return Text(
        '${l10n.homeSessionBypass}  '
        '↓ ${formatByteAmount(statistics.bypassReceivedBytes, l10n)}  '
        '↑ ${formatByteAmount(statistics.bypassSentBytes, l10n)}',
        style: style,
        textAlign: TextAlign.center,
      );
    }

    return Column(
      children: [
        Text(
          '${l10n.homeSessionTotal}  '
          '↓ ${formatByteAmount(statistics.receivedBytes, l10n)}  '
          '↑ ${formatByteAmount(statistics.sentBytes, l10n)}',
          style: style,
          textAlign: TextAlign.center,
        ),
        if (classifying || estimating) ...[
          SizedBox(height: context.spacing.xs),
          Text(
            '${classifying ? l10n.homeSessionBypass : l10n.homeSessionBypassEstimated}  '
            '↓ ${formatByteAmount(statistics.bypassReceivedBytes, l10n)}  '
            '↑ ${formatByteAmount(statistics.bypassSentBytes, l10n)}',
            style: style,
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }
}

class _SecondChannel extends ConsumerWidget {
  const _SecondChannel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final channels = HomeStage.of(context) == null
        ? ref.watch(
            tunnelStatisticsControllerProvider.select(
              (statistics) => statistics.channels,
            ),
          )
        : HomeStage.statistics.channels;
    if (channels < 2) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.xs),
      child: Text(
        l10n.homeSecondChannel,
        style: context.typography.label.copyWith(
          color: context.colors.textMuted,
        ),
        textAlign: TextAlign.center,
      ),
    );
  }
}

/// Watches a single field of the statistics so the tick never leaves this leaf.
class _RateCounter extends ConsumerWidget {
  const _RateCounter({
    required this.icon,
    required this.semanticLabel,
    required this.received,
  });

  final IconData icon;
  final String semanticLabel;
  final bool received;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    int rateOf(TunnelStatistics statistics) => received
        ? statistics.receivedBytesPerSecond
        : statistics.sentBytesPerSecond;
    final rate = HomeStage.of(context) == null
        ? ref.watch(tunnelStatisticsControllerProvider.select(rateOf))
        : rateOf(HomeStage.statistics);
    final colors = context.colors;

    return Semantics(
      label: semanticLabel,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: AppIconSize.md, color: colors.textMuted),
          SizedBox(width: context.spacing.sm),
          Text(
            formatByteRate(rate, AppLocalizations.of(context)),
            style: context.typography.mono.copyWith(
              color: colors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
