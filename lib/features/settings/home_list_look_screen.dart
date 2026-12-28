import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/setting_links.dart';
import '../../app/setting_navigation.dart';
import '../../app/theme/glass_providers.dart';
import '../../domain/settings/glass_look.dart';
import '../../domain/settings/home_list_look.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/setting_anchor.dart';
import '../../data/geo/country_names.dart';
import '../../domain/server/server_catalog.dart';
import '../servers/dropdown_servers.dart';
import '../servers/home_list_look_providers.dart';
import '../servers/servers_providers.dart';
import 'ping_look_section.dart';

/// How the server dropdown under the ring looks. A choice the skin does not
/// draw stays visible and greyed out.
class HomeListLookScreen extends ConsumerWidget {
  const HomeListLookScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final look = ref.watch(homeListLookControllerProvider);
    final controller = ref.read(homeListLookControllerProvider.notifier);

    void Function(bool)? when(bool drawn, Future<void> Function(bool) set) =>
        drawn ? (on) => unawaited(set(on)) : null;

    return AppScreen(
      title: l10n.homeListSettings,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          const _Preview(),
          SettingAnchor(
            link: SettingLink.appearanceHomeListSkin,
            child: AppSection(
              label: l10n.serverListSkin,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: AppChoiceList<HomeListSkin>(
                  choices: [
                    AppChoice(
                      value: HomeListSkin.classic,
                      title: l10n.homeListSkinClassic,
                      icon: AppIcons.listStandard,
                    ),
                    AppChoice(
                      value: HomeListSkin.dense,
                      title: l10n.homeListSkinDense,
                      icon: AppIcons.listCompact,
                    ),
                    AppChoice(
                      value: HomeListSkin.rail,
                      title: l10n.homeListSkinRail,
                      icon: AppIcons.group,
                    ),
                    AppChoice(
                      value: HomeListSkin.railDense,
                      title: l10n.homeListSkinRailDense,
                      icon: AppIcons.viewGrid,
                    ),
                    AppChoice(
                      value: HomeListSkin.serverList,
                      title: l10n.homeListSkinServerList,
                      icon: AppIcons.server,
                    ),
                  ],
                  value: look.skin,
                  onChanged: (skin) => unawaited(controller.setSkin(skin)),
                ),
              ),
            ),
          ),
          AppSection(
            label: l10n.homeListBacking,
            child: AppCard(
              child: AppChoiceTiles<HomeListBacking>(
                flush: true,
                choices: [
                  AppChoice(
                    value: HomeListBacking.raised,
                    title: l10n.homeListBackingRaised,
                    icon: AppIcons.themeLight,
                  ),
                  AppChoice(
                    value: HomeListBacking.flat,
                    title: l10n.homeListBackingFlat,
                    icon: AppIcons.themeDark,
                  ),
                  AppChoice(
                    value: HomeListBacking.glass,
                    title: l10n.homeListBackingGlass,
                    icon: AppIcons.blur,
                  ),
                ],
                value: look.backing,
                onChanged: (backing) =>
                    unawaited(controller.setBacking(backing)),
              ),
            ),
          ),
          const _GlassEdge(),
          if (!look.ownsRows) const _FollowsServerList(),
          SettingAnchor(
            link: SettingLink.appearanceHomeListPing,
            child: PingLookSection(
              style: look.pingStyle,
              tintedFigure: look.tintedFigure,
              onStyle: look.drawsPing
                  ? (style) => unawaited(controller.setPingStyle(style))
                  : null,
              onTintedFigure: when(look.drawsTint, controller.setTintedFigure),
            ),
          ),
          SettingAnchor(
            link: SettingLink.appearanceHomeListRows,
            child: AppSection(
              label: l10n.serverListRows,
              child: AppCard(
                padding: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppSwitchTile(
                      title: l10n.serverListShowAddress,
                      icon: AppIcons.serverAddress,
                      value: look.showAddress,
                      onChanged: when(
                        look.drawsAddress,
                        controller.setShowAddress,
                      ),
                    ),
                    AppSwitchTile(
                      title: l10n.serverListStatusDot,
                      icon: AppIcons.statusDot,
                      value: look.statusDot,
                      onChanged: when(
                        look.drawsStatusDot,
                        controller.setStatusDot,
                      ),
                    ),
                    AppSwitchTile(
                      title: l10n.homeListProtocolColumn,
                      icon: AppIcons.protocol,
                      value: look.protocolColumn,
                      onChanged: when(
                        look.drawsProtocolColumn,
                        controller.setProtocolColumn,
                      ),
                    ),
                    AppSwitchTile(
                      title: l10n.homeListRegionChips,
                      icon: AppIcons.location,
                      value: look.regionChips,
                      onChanged: (on) =>
                          unawaited(controller.setRegionChips(on)),
                    ),
                    AppSwitchTile(
                      title: l10n.homeListRailLabels,
                      icon: AppIcons.rename,
                      value: look.railLabels,
                      onChanged: when(
                        look.drawsRailLabels,
                        controller.setRailLabels,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AppSection(
            label: l10n.homeListFolders,
            child: AppCard(
              child: AppChoiceTiles<HomeListFolders>(
                flush: true,
                choices: [
                  AppChoice(
                    value: HomeListFolders.active,
                    title: l10n.homeListFoldersActive,
                    icon: AppIcons.jumpToActive,
                  ),
                  AppChoice(
                    value: HomeListFolders.all,
                    title: l10n.homeListFoldersAll,
                    icon: AppIcons.group,
                  ),
                  AppChoice(
                    value: HomeListFolders.remembered,
                    title: l10n.homeListFoldersRemembered,
                    icon: AppIcons.remembered,
                  ),
                ],
                value: look.folders,
                onChanged: look.drawsFolderRows
                    ? (folders) => unawaited(controller.setFolders(folders))
                    : null,
              ),
            ),
          ),
          AppSection(
            label: l10n.homeListHeight,
            child: AppCard(
              child: AppChoiceTiles<HomeListHeight>(
                flush: true,
                choices: [
                  AppChoice(
                    value: HomeListHeight.regular,
                    title: l10n.homeListHeightRegular,
                    icon: AppIcons.collapse,
                  ),
                  AppChoice(
                    value: HomeListHeight.tall,
                    title: l10n.homeListHeightTall,
                    icon: AppIcons.expand,
                  ),
                ],
                value: look.height,
                onChanged: (height) => unawaited(controller.setHeight(height)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FollowsServerList extends StatelessWidget {
  const _FollowsServerList();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppCard(
      padding: EdgeInsets.zero,
      child: AppNavigationTile(
        title: l10n.serverListSettings,
        subtitle: l10n.homeListFollowsServerList,
        icon: AppIcons.server,
        onTap: () =>
            GoRouter.of(context).openSetting(SettingLink.appearanceServerList),
      ),
    );
  }
}

/// The open dropdown on the user's own servers, as tall as a regular one.
class _Preview extends ConsumerWidget {
  const _Preview();

  static const double _height = 320;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(serversControllerProvider).value;
    final servers = state?.servers ?? const [];
    if (servers.isEmpty) return const SizedBox.shrink();
    final look = ref.watch(homeListLookControllerProvider);
    final catalog = state?.catalog ?? ServerCatalog.empty;
    final activeId = state?.activeServer?.id;
    final names =
        ref
            .watch(
              countryNamesProvider(
                Localizations.localeOf(context).languageCode,
              ),
            )
            .value ??
        CountryNames.none;
    return AppSection(
      label: AppLocalizations.of(context).serverListPreview,
      child: DropdownGround(
        backing: look.backing,
        child: IgnorePointer(
          child: DropdownServers(
            // A new key per skin: the rail keeps the place it was opened on.
            key: ValueKey(look.skin),
            look: look,
            catalog: catalog,
            servers: servers,
            activeId: activeId,
            names: names,
            expanded: openFoldersOf(
              look.folders,
              catalog,
              activeId: activeId,
              remembered: ref.watch(homeListOpenFoldersControllerProvider),
            ),
            shelves: const {},
            onFlip: (_) {},
            onShelf: (_, _) {},
            onActivate: (_) {},
            maximumHeight: _height,
          ),
        ),
      ),
    );
  }
}

/// The list's own rim, only while a glass theme is worn: the same choice as
/// among the glass's edges.
class _GlassEdge extends ConsumerWidget {
  const _GlassEdge();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slot = Theme.of(context).brightness;
    final glass = ref.watch(themeGlassProvider(slot));
    if (glass == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return AppCard(
      padding: EdgeInsets.zero,
      child: AppSwitchTile(
        title: l10n.glassEdge,
        value: glass.rims(GlassPart.homeList),
        onChanged: (on) => unawaited(
          ref
              .read(glassLookControllerProvider.notifier)
              .setWornEdge(slot, GlassPart.homeList, on: on),
        ),
      ),
    );
  }
}
