import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../domain/server/server.dart';
import '../../domain/settings/server_list_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../servers/server_list_look_providers.dart';
import '../servers/server_list_row.dart';
import '../servers/servers_providers.dart';
import 'ping_look_section.dart';

/// How the server list draws its rows, seen on the user's own servers.
class ServerListLookScreen extends ConsumerWidget {
  const ServerListLookScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final look = ref.watch(serverListLookControllerProvider);
    final controller = ref.read(serverListLookControllerProvider.notifier);
    final compact = look.skin == ServerListSkin.compact;

    return AppScreen(
      title: l10n.serverListSettings,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          const _Preview(),
          SettingAnchor(
            link: SettingLink.appearanceServerListSkin,
            child: AppSection(
              label: l10n.serverListSkin,
              child: AppCard(
                child: AppChoiceTiles<ServerListSkin>(
                  flush: true,
                  choices: [
                    AppChoice(
                      value: ServerListSkin.standard,
                      title: l10n.serverListSkinStandard,
                      icon: AppIcons.listStandard,
                    ),
                    AppChoice(
                      value: ServerListSkin.compact,
                      title: l10n.serverListSkinCompact,
                      icon: AppIcons.listCompact,
                    ),
                  ],
                  value: look.skin,
                  onChanged: (skin) => unawaited(controller.setSkin(skin)),
                ),
              ),
            ),
          ),
          SettingAnchor(
            link: SettingLink.appearanceServerListPing,
            child: PingLookSection(
              style: look.pingStyle,
              tintedFigure: look.tintedFigure,
              onStyle: (style) => unawaited(controller.setPingStyle(style)),
              onTintedFigure: look.showsFigure
                  ? (on) => unawaited(controller.setTintedFigure(on))
                  : null,
            ),
          ),
          AppSection(
            label: l10n.serverListRows,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppSwitchTile(
                    title: l10n.serverListByPing,
                    icon: AppIcons.sortByRate,
                    value: look.byPing,
                    onChanged: (on) => unawaited(controller.setByPing(on)),
                  ),
                  AppSwitchTile(
                    title: l10n.serverListShowAddress,
                    icon: AppIcons.serverAddress,
                    subtitle: l10n.serverListShowAddressMessage,
                    value: look.showAddress,
                    onChanged: compact
                        ? null
                        : (on) => unawaited(controller.setShowAddress(on)),
                  ),
                  AppSwitchTile(
                    title: l10n.serverListStatusDot,
                    icon: AppIcons.statusDot,
                    value: look.statusDot,
                    onChanged: (on) => unawaited(controller.setStatusDot(on)),
                  ),
                  AppSwitchTile(
                    title: l10n.serverListDividers,
                    icon: AppIcons.dividers,
                    value: look.dividers,
                    onChanged: (on) => unawaited(controller.setDividers(on)),
                  ),
                ],
              ),
            ),
          ),
          SettingAnchor(
            link: SettingLink.appearanceServerListUsage,
            child: AppSection(
              label: l10n.serverListSubscriptions,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: AppSwitchTile(
                  title: l10n.serverListUsageBar,
                  icon: AppIcons.quota,
                  value: look.usageBar,
                  onChanged: (on) => unawaited(controller.setUsageBar(on)),
                ),
              ),
            ),
          ),
          SettingAnchor(
            link: SettingLink.appearanceServerListActive,
            child: AppSection(
              label: l10n.serverListNavigation,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppSwitchTile(
                      title: l10n.serverListActiveCard,
                      icon: AppIcons.activeCard,
                      value: look.activeCard,
                      onChanged: (on) =>
                          unawaited(controller.setActiveCard(on)),
                    ),
                    AppSwitchTile(
                      title: l10n.serverListJump,
                      icon: AppIcons.jumpToActive,
                      subtitle: l10n.serverListJumpMessage,
                      value: look.jumpToActive,
                      onChanged: look.activeCard
                          ? null
                          : (on) => unawaited(controller.setJumpToActive(on)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A few of the user's own servers, the active one first.
class _Preview extends ConsumerWidget {
  const _Preview();

  static const int _rows = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(serversControllerProvider).value;
    final active = state?.activeServer;
    final servers = <Server>[
      ?active,
      for (final server in state?.servers ?? const <Server>[])
        if (server.id != active?.id) server,
    ].take(_rows).toList();
    if (servers.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return AppSection(
      label: l10n.serverListPreview,
      child: AppCard(
        padding: EdgeInsets.symmetric(vertical: context.spacing.xs),
        child: IgnorePointer(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final server in servers)
                ServerListRow(
                  server: server,
                  selected: server.id == active?.id,
                  onSettings: () {},
                  onTap: () {},
                ),
            ],
          ),
        ),
      ),
    );
  }
}
