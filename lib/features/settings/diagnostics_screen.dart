import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/tunnel/tunnel_config_codec.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/server/server.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/format/connection_state_label.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_even_row.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../home/connection_providers.dart';
import '../home/home_cause_banner.dart';
import '../home/names_health_providers.dart';
import '../servers/servers_providers.dart';
import '../traffic/traffic_providers.dart';
import 'dns_providers.dart';
import 'leak_check.dart';
import 'logging_providers.dart';
import 'logging_stage.dart';

/// What is in force and the tools that look further. The snapshot itself is a
/// step away, for the developer it is sealed to.
class DiagnosticsScreen extends ConsumerWidget {
  const DiagnosticsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final tools = <_Tool>[
      (
        icon: AppIcons.tunnelConfig,
        title: l10n.screenTunnelConfig,
        detail: l10n.diagnosticsToolConfig,
        open: () => unawaited(context.push(AppRoutes.tunnelConfig)),
      ),
      (
        icon: AppIcons.splitTunneling,
        title: l10n.screenRouteCheck,
        detail: l10n.diagnosticsToolRoute,
        open: () => unawaited(context.push(AppRoutes.routeCheck)),
      ),
      (
        icon: AppIcons.connection,
        title: l10n.screenNetworkCheck,
        detail: l10n.diagnosticsToolNetwork,
        open: () => unawaited(context.push(AppRoutes.networkCheck)),
      ),
      (
        icon: AppIcons.measure,
        title: l10n.screenServerSpeed,
        detail: l10n.diagnosticsToolSpeed,
        open: () => unawaited(context.push(AppRoutes.serverSpeed)),
      ),
      // The check relies on Android's tunnel interface and owner lookup.
      if (!ref.watch(onDesktopHostProvider))
        (
          icon: AppIcons.privacy,
          title: l10n.leakCheckTitle,
          detail: l10n.diagnosticsToolLeak,
          open: () => unawaited(showLeakProbe(context, ref, l10n)),
        ),
    ];

    return AppScreen(
      title: l10n.screenDiagnostics,
      wide: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const HomeCauseBanner(),
          AppSectionColumns(
            blocks: [
              const _NowStage(),
              AppSection(label: l10n.screenLogging, child: const _LogsBlock()),
              AppSection(
                label: l10n.diagnosticsTools,
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final tool in tools)
                        AppNavigationTile(
                          icon: tool.icon,
                          title: tool.title,
                          subtitle: tool.detail,
                          onTap: tool.open,
                        ),
                    ],
                  ),
                ),
              ),
              AppSection(
                label: l10n.diagnosticsForDeveloper,
                child: AppCard(
                  padding: EdgeInsets.zero,
                  child: AppNavigationTile(
                    icon: AppIcons.logs,
                    title: l10n.screenSnapshot,
                    subtitle: l10n.diagnosticsToolSnapshot,
                    onTap: () =>
                        unawaited(context.push(AppRoutes.diagnosticsSnapshot)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Each source opens the log screen on itself, and the screen switches between
/// them too.
class _LogsBlock extends ConsumerWidget {
  const _LogsBlock();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final desktop = ref.watch(onDesktopHostProvider);
    void open(LogSource source) {
      ref.read(logSourceControllerProvider.notifier).select(source);
      unawaited(context.push(AppRoutes.logging));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const LoggingStage(),
        SizedBox(height: context.spacing.sm),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              AppNavigationTile(
                icon: AppIcons.application,
                title: l10n.loggingSourceApp,
                subtitle: l10n.loggingSourceAppDetail,
                onTap: () => open(LogSource.app),
              ),
              if (desktop)
                AppNavigationTile(
                  icon: AppIcons.service,
                  title: l10n.loggingSourceService,
                  subtitle: l10n.loggingSourceServiceDetail,
                  onTap: () => open(LogSource.service),
                )
              else
                AppNavigationTile(
                  icon: AppIcons.tunnel,
                  title: l10n.loggingSourceTunnel,
                  subtitle: l10n.loggingSourceTunnelDetail,
                  onTap: () => open(LogSource.tunnel),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

typedef _Tool = ({
  IconData icon,
  String title,
  String detail,
  VoidCallback open,
});

/// The tunnel and the resolver as they stand, the two answers a report
/// starts from.
class _NowStage extends ConsumerWidget {
  const _NowStage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final status = ref.watch(connectionStateControllerProvider);
    final server = ref.watch(activeServerProvider);

    return AppStage(
      title: l10n.diagnosticsNow,
      status: connectionStateLabel(l10n, status),
      tone: switch (status) {
        ConnectionStatus.connected => AppStatusTone.good,
        ConnectionStatus.failed => AppStatusTone.danger,
        ConnectionStatus.disconnected => AppStatusTone.neutral,
        _ => AppStatusTone.warning,
      },
      child: server == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Resolvers(server: server),
                const _NamesFailing(),
              ],
            ),
    );
  }
}

/// The resolver as the DNS screen names it, with the one of the settings beside
/// it where a reconnect would bring another.
class _Resolvers extends ConsumerWidget {
  const _Resolvers({required this.server});

  final Server server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final (:running, :session, :apart) = ref.watch(resolverInUseProvider);
    final policy = ref.watch(activeTrafficPolicyProvider);
    final network = '${l10n.dnsChainNetwork} · ${l10n.dnsChainPastTunnel}';
    final configured =
        systemDnsActs(
          policy.systemDns,
          onDesktop: ref.watch(onDesktopHostProvider),
          protocol: server.defaultContainer?.container?.protocol,
        )
        ? network
        : effectiveResolver(server, policy).address;
    if (!running) {
      return _ResolverWell(title: configured, detail: l10n.dnsInUseIdleTitle);
    }
    if (session == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppHint(title: l10n.dnsInUseSessionUnread),
          _ResolverWell(title: configured, detail: l10n.dnsInUseNextTitle),
        ],
      );
    }
    final answering = session.systemDns
        ? network
        : session.address ?? l10n.dnsInUseSessionNoAddress;
    return AppEvenRow(
      children: [
        _ResolverWell(title: answering, detail: l10n.dnsInUseTitle),
        if (apart && answering != configured)
          _ResolverWell(title: configured, detail: l10n.dnsInUseNextTitle),
      ],
    );
  }
}

class _ResolverWell extends StatelessWidget {
  const _ResolverWell({required this.title, required this.detail});

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => AppStageWell(
    icon: AppIcons.dns,
    title: title,
    monospace: resolverAddress(title) != null,
    detail: detail,
    onTap: () => GoRouter.of(context).openSetting(SettingLink.dnsInUse),
  );
}

/// Only while names fail and the tunnel carries: a hint, not a proven cause.
class _NamesFailing extends ConsumerWidget {
  const _NamesFailing();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:degraded, :failed, :asked) = ref.watch(
      namesHealthProvider.select(
        (watch) => (
          degraded: watch.degraded,
          failed: watch.recent.failed,
          asked: watch.recent.asked,
        ),
      ),
    );
    if (!degraded) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.sm),
      child: AppBanner(
        kind: AppMessageKind.warning,
        title: l10n.diagnosticsNamesFailingTitle,
        message: l10n.diagnosticsNamesFailing(
          namesWindow.inSeconds,
          failed,
          asked,
        ),
      ),
    );
  }
}
