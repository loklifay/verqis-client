import 'package:animations/animations.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/backup/backup_codec.dart';
import '../data/config/config_import.dart';
import '../features/ports/ports_screen.dart';
import '../features/home/home_screen.dart';
import '../features/import/import_lan_screen.dart';
import '../features/import/import_preview_screen.dart';
import '../features/import/import_qr_screen.dart';
import '../features/import/import_text_key_screen.dart';
import '../features/networks/network_names_screen.dart';
import '../features/networks/trusted_networks_screen.dart';
import '../features/protection/protection_gate.dart';
import '../features/protocols/conf_edit_screen.dart';
import '../features/protocols/ikev2_screen.dart';
import '../features/protocols/awg_generator_screen.dart';
import '../features/protocols/protocol_settings_screen.dart';
import '../features/protocols/xray_settings_screen.dart';
import '../features/servers/port_forwarding_screen.dart';
import '../features/servers/provider_rules_screen.dart';
import '../features/servers/managed_rules_screen.dart';
import '../domain/traffic/provider_rules.dart';
import '../features/servers/multihop_screen.dart';
import '../features/servers/outbound_address_screen.dart';
import '../features/servers/port_range_screen.dart';
import '../features/servers/host_status_screen.dart';
import '../features/servers/migrate_screen.dart';
import '../features/servers/server_access_screen.dart';
import '../features/servers/server_details_screen.dart';
import '../features/servers/premium_connect_screen.dart';
import '../features/servers/server_group_screen.dart';
import '../features/servers/autotune_screen.dart';
import '../features/servers/obfuscation_screen.dart';
import '../features/servers/traffic_cover_screen.dart';
import '../features/servers/server_patches_screen.dart';
import '../features/share/key_rules_screen.dart';
import '../features/share/share_screen.dart';
import '../features/servers/servers_screen.dart';
import '../features/servers/service_availability_screen.dart';
import '../features/servers/warp_exit_screen.dart';
import '../features/servers/exit_ban_screen.dart';
import '../features/services/service_installing_screen.dart';
import '../features/services/service_settings_screen.dart';
import '../features/services/services_screen.dart';
import '../features/settings/about_screen.dart';
import '../features/settings/tunnel_game_screen.dart';
import '../features/settings/appearance_screen.dart';
import '../features/settings/app_monitor_look_screen.dart';
import '../features/settings/home_list_look_screen.dart';
import '../features/settings/server_list_look_screen.dart';
import '../features/settings/switch_look_screen.dart';
import '../features/settings/theme_editor_screen.dart';
import '../features/settings/application_screen.dart';
import '../features/settings/hotkeys_screen.dart';
import '../features/settings/tunnel_notification_screen.dart';
import '../features/settings/external_control_screen.dart';
import '../features/settings/mcp_screen.dart';
import '../features/settings/backup_screen.dart';
import '../features/settings/diagnostics_screen.dart';
import '../features/settings/snapshot_screen.dart';
import '../features/settings/network_check_screen.dart';
import '../features/settings/route_check_screen.dart';
import '../features/settings/server_speed_screen.dart';
import '../features/settings/connection_screen.dart';
import '../features/settings/dns_pair_scene.dart';
import '../features/settings/dns_screen.dart';
import '../features/settings/licenses_screen.dart';
import '../features/settings/logging_screen.dart';
import '../features/settings/connect_button_placement.dart';
import '../features/settings/privacy_screen.dart';
import '../features/settings/profile_draft_screen.dart';
import '../features/settings/proxy_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/settings/tunnel_config_screen.dart';
import '../features/settings/webdav_screen.dart';
import '../features/settings/glass_look_screen.dart';
import '../features/settings/panel_look_screen.dart';
import '../features/settings/settings_tiles_look_screen.dart';
import '../features/settings/modal_look_screen.dart';
import '../features/setup/intro_screen.dart';
import '../features/setup/setup_credentials_screen.dart';
import '../features/setup/setup_adding_screen.dart';
import '../features/setup/setup_installing_screen.dart';
import '../features/setup/setup_protocol_settings_screen.dart';
import '../features/setup/setup_protocols_screen.dart';
import '../features/setup/setup_source_screen.dart';
import '../features/traffic/app_block_screen.dart';
import '../features/traffic/selectors_screen.dart';
import '../features/traffic/app_split_screen.dart';
import '../features/traffic/app_way_screen.dart';
import '../features/traffic/kill_switch_screen.dart';
import '../features/traffic/dpi_bypass_screen.dart';
import '../features/traffic/dpi_manual_screen.dart';
import '../features/traffic/dpi_names_screen.dart';
import '../features/traffic/app_monitor_screen.dart';
import '../features/traffic/control_names_screen.dart';
import '../features/traffic/geo_countries_screen.dart';
import '../features/traffic/held_update_screen.dart';
import '../features/traffic/rule_draft_screen.dart';
import '../features/traffic/site_split_screen.dart';
import '../features/traffic/split_tunneling_screen.dart';
import '../domain/protocol/vpn_protocol.dart';
import '../domain/service/service_container.dart';
import '../shared/widgets/adaptive_scaffold.dart';
import '../shared/widgets/breakpoints.dart';
import '../shared/widgets/panes.dart';
import '../shared/widgets/tab_return.dart';
import 'navigation_tabs.dart';
import 'routes.dart';
import 'theme/theme_providers.dart';
import 'theme/tokens/tokens.dart';

export 'routes.dart';

part 'router.g.dart';

/// One for the process: a change of the panel's tabs swaps its configuration,
/// and the stacks live on by their navigator keys.
@Riverpod(keepAlive: true)
GoRouter router(Ref ref) {
  List<AppTab> tabs() => ref.read(navigationTabsControllerProvider).tabs;
  final keys = _ShellKeys();
  final routing = ValueNotifier<RoutingConfig>(_routing(tabs(), keys));
  // An empty place moving leaves the tabs as they were, and their stacks too.
  ref.listen(navigationTabsControllerProvider, (previous, places) {
    final unchanged =
        previous != null && listEquals<AppTab>(previous.tabs, places.tabs);
    if (!unchanged) routing.value = _routing(places.tabs, keys);
  });
  final router = _TabRouter(routing, tabs: tabs);
  ref.onDispose(() {
    router.dispose();
    routing.dispose();
  });
  return router;
}

/// `push` into another tab would graft the screen onto that tab's stack
/// without its root, so it goes there instead, and remembers where from until
/// the other tab is left.
final class _TabRouter extends GoRouter implements TabReturns {
  _TabRouter(ValueListenable<RoutingConfig> routing, {required this.tabs})
    : super.routingConfig(
        routingConfig: routing,
        initialLocation: AppRoutes.home,
      ) {
    routerDelegate.addListener(_forgetElsewhere);
  }

  final List<AppTab> Function() tabs;

  @override
  final ValueNotifier<TabReturn?> tabReturn = ValueNotifier(null);

  @override
  Future<T?> push<T extends Object?>(String location, {Object? extra}) {
    final shown = tabs();
    final path = Uri.parse(location).path;
    final origin = tabOf(state.uri.path, shown);
    final target = tabOf(path, shown);
    if (target != null && target != origin) {
      tabReturn.value = origin == null
          ? null
          : TabReturn(location: path, origin: origin);
      go(location, extra: extra);
      return Future<T?>.value();
    }
    return super.push<T>(location, extra: extra);
  }

  void _forgetElsewhere() {
    final crossing = tabReturn.value;
    if (crossing == null) return;
    final shown = tabs();
    if (tabOf(state.uri.path, shown) != tabOf(crossing.location, shown)) {
      tabReturn.value = null;
    }
  }

  @override
  void dispose() {
    routerDelegate.removeListener(_forgetElsewhere);
    tabReturn.dispose();
    super.dispose();
  }
}

/// Every configuration builds a new shell and new branches.
/// go_router keeps the shell's page and the tabs' stacks only for the same keys.
final class _ShellKeys {
  final GlobalKey<StatefulNavigationShellState> shell = GlobalKey();

  final List<GlobalKey<NavigatorState>> _navigators = [
    for (final _ in AppTab.values) GlobalKey<NavigatorState>(),
  ];

  GlobalKey<NavigatorState> navigatorOf(AppTab tab) => _navigators[tab.index];
}

/// The flows that open over every tab come after the shell.
RoutingConfig _routing(List<AppTab> tabs, _ShellKeys keys) => RoutingConfig(
  routes: [
    StatefulShellRoute.indexedStack(
      key: keys.shell,
      pageBuilder: (context, state, shell) => MaterialPage<void>(
        key: state.pageKey,
        child: AdaptiveScaffold(
          tabs: tabs,
          shell: shell,
          list: _listBeside(state.uri, tabs),
          child: shell,
        ),
      ),
      branches: [
        for (final tab in tabs)
          StatefulShellBranch(
            navigatorKey: keys.navigatorOf(tab),
            initialLocation: tab.root,
            routes: _tabRoutes(tab, tabs),
          ),
      ],
    ),
    GoRoute(
      path: AppRoutes.setupSource,
      pageBuilder: (context, state) =>
          _screen(context, state, const SetupSourceScreen()),
      routes: [
        GoRoute(
          path: 'credentials',
          pageBuilder: (context, state) =>
              _screen(context, state, const SetupCredentialsScreen()),
        ),
        GoRoute(
          path: 'protocols',
          pageBuilder: (context, state) =>
              _screen(context, state, const SetupProtocolsScreen()),
        ),
        GoRoute(
          path: 'protocol-settings',
          pageBuilder: (context, state) =>
              _screen(context, state, const SetupProtocolSettingsScreen()),
        ),
        GoRoute(
          path: 'installing',
          pageBuilder: (context, state) =>
              _screen(context, state, const SetupInstallingScreen()),
        ),
        GoRoute(
          path: 'adding',
          pageBuilder: (context, state) =>
              _screen(context, state, const SetupAddingScreen()),
        ),
      ],
    ),
    GoRoute(
      path: AppRoutes.intro,
      pageBuilder: (context, state) =>
          _screen(context, state, const IntroScreen()),
    ),
    GoRoute(
      path: AppRoutes.connectButtonPlacement,
      pageBuilder: (context, state) => _screen(
        context,
        state,
        ConnectButtonPlacementScreen(
          shellBottom: switch (state.extra) {
            final double bottom => bottom,
            _ => 0,
          },
        ),
      ),
    ),
    // Outside the shell: a parent inside a tab would be built without a server.
    GoRoute(
      path: AppRoutes.awgGenerator,
      pageBuilder: (context, state) => _screen(
        context,
        state,
        AwgGeneratorScreen(
          container: DockerContainer.fromWireName(
            state.uri.queryParameters['container'] ?? '',
          ),
        ),
      ),
    ),
    GoRoute(
      path: AppRoutes.importTextKey,
      pageBuilder: (context, state) =>
          _screen(context, state, const ImportTextKeyScreen()),
    ),
    GoRoute(
      path: AppRoutes.premiumConnect,
      pageBuilder: (context, state) => _screen(
        context,
        state,
        PremiumConnectScreen(
          initialKey: switch (state.extra) {
            final String key => key,
            _ => null,
          },
        ),
      ),
    ),
    GoRoute(
      path: AppRoutes.importQr,
      pageBuilder: (context, state) =>
          _screen(context, state, const ImportQrScreen()),
    ),
    GoRoute(
      path: AppRoutes.importLan,
      pageBuilder: (context, state) =>
          _screen(context, state, const ImportLanScreen()),
    ),
    GoRoute(
      path: AppRoutes.importPreview,
      pageBuilder: (context, state) => _screen(
        context,
        state,
        ImportPreviewScreen(
          imported: switch (state.extra) {
            final ImportedConfig config => config,
            _ => null,
          },
        ),
      ),
    ),
  ],
);

/// A tab off the panel lends its screens to its host's stack.
List<RouteBase> _tabRoutes(AppTab tab, List<AppTab> tabs) {
  bool hosted(AppTab other) => !tabs.contains(other) && other.host == tab;
  return switch (tab) {
    AppTab.home => [
      _homeRoute(),
      if (hosted(AppTab.servers)) ..._serverRoutes(),
    ],
    AppTab.servers => _serverRoutes(),
    AppTab.share => [_shareRoute(AppRoutes.share)],
    AppTab.splitTunneling => [_splitTunnelingRoute(AppRoutes.splitTunneling)],
    AppTab.diagnostics => [_diagnosticsRoute(AppRoutes.diagnostics)],
    AppTab.settings => [
      _settingsRoute(
        splitTunneling: hosted(AppTab.splitTunneling),
        diagnostics: hosted(AppTab.diagnostics),
        share: tabs.contains(AppTab.share),
      ),
      if (hosted(AppTab.share)) _shareRoute(AppRoutes.share),
    ],
  };
}

GoRoute _homeRoute() => GoRoute(
  path: AppRoutes.home,
  pageBuilder: (context, state) => _screen(context, state, const HomeScreen()),
);

List<RouteBase> _serverRoutes() => [
  GoRoute(
    path: AppRoutes.servers,
    pageBuilder: (context, state) =>
        _screen(context, state, const ServersScreen()),
    routes: [
      GoRoute(
        path: 'details',
        pageBuilder: (context, state) => _screen(
          context,
          state,
          ServerDetailsScreen(serverId: state.uri.queryParameters['id'] ?? ''),
        ),
      ),
      GoRoute(
        path: 'group',
        // Beside the list a group opens inside it, not as a screen.
        redirect: (context, state) =>
            AppLayout.of(context) == AppLayout.expanded
            ? Uri(
                path: AppRoutes.servers,
                queryParameters: {
                  ServersScreen.groupParameter:
                      state.uri.queryParameters['id'] ?? '',
                },
              ).toString()
            : null,
        pageBuilder: (context, state) => _screen(
          context,
          state,
          ServerGroupScreen(groupId: state.uri.queryParameters['id'] ?? ''),
        ),
      ),
      GoRoute(
        path: 'rules',
        pageBuilder: (context, state) => _screen(
          context,
          state,
          ProviderRulesScreen(
            owner: switch (state.uri.queryParameters['server']) {
              final String serverId => ServerRuleSet(serverId),
              null => SubscriptionRuleSet(
                state.uri.queryParameters['id'] ?? '',
              ),
            },
          ),
        ),
      ),
      GoRoute(
        path: 'access',
        pageBuilder: (context, state) => _screen(
          context,
          state,
          SecretGate(
            child: ServerAccessScreen(
              serverId: state.uri.queryParameters['id'] ?? '',
            ),
          ),
        ),
      ),
      GoRoute(
        path: 'host',
        pageBuilder: (context, state) => _screen(
          context,
          state,
          HostStatusScreen(serverId: state.uri.queryParameters['id'] ?? ''),
        ),
      ),
      GoRoute(
        path: 'reach',
        pageBuilder: (context, state) => _screen(
          context,
          state,
          ServiceAvailabilityScreen(
            serverId: state.uri.queryParameters['id'] ?? '',
          ),
        ),
      ),
      GoRoute(
        path: 'move',
        pageBuilder: (context, state) => _screen(
          context,
          state,
          MigrateScreen(serverId: state.uri.queryParameters['id'] ?? ''),
        ),
      ),
      GoRoute(
        path: 'obfuscation',
        pageBuilder: (context, state) => _screen(
          context,
          state,
          ObfuscationScreen(
            serverId: state.uri.queryParameters['id'] ?? '',
            containerName: state.uri.queryParameters['container'],
          ),
        ),
        routes: [
          GoRoute(
            path: 'autotune',
            pageBuilder: (context, state) => _screen(
              context,
              state,
              AutotuneScreen(
                serverId: state.uri.queryParameters['id'] ?? '',
                containerName: state.uri.queryParameters['container'],
              ),
            ),
          ),
        ],
      ),
      GoRoute(
        path: 'cover',
        pageBuilder: (context, state) => _screen(
          context,
          state,
          TrafficCoverScreen(
            serverId: state.uri.queryParameters['id'] ?? '',
            containerName: state.uri.queryParameters['container'] ?? '',
          ),
        ),
      ),
      GoRoute(
        path: 'patches',
        pageBuilder: (context, state) => _screen(
          context,
          state,
          ServerPatchesScreen(serverId: state.uri.queryParameters['id'] ?? ''),
        ),
        routes: [
          GoRoute(
            path: 'ports',
            pageBuilder: (context, state) => _screen(
              context,
              state,
              PortForwardingScreen(
                serverId: state.uri.queryParameters['id'] ?? '',
                containerName: state.uri.queryParameters['container'] ?? '',
              ),
            ),
          ),
          GoRoute(
            path: 'range',
            pageBuilder: (context, state) => _screen(
              context,
              state,
              PortRangeScreen(
                serverId: state.uri.queryParameters['id'] ?? '',
                containerName: state.uri.queryParameters['container'] ?? '',
              ),
            ),
          ),
          GoRoute(
            path: 'outbound',
            pageBuilder: (context, state) => _screen(
              context,
              state,
              OutboundAddressScreen(
                serverId: state.uri.queryParameters['id'] ?? '',
                containerName: state.uri.queryParameters['container'] ?? '',
              ),
            ),
          ),
          GoRoute(
            path: 'multihop',
            pageBuilder: (context, state) => _screen(
              context,
              state,
              MultihopScreen(
                serverId: state.uri.queryParameters['id'] ?? '',
                containerName: state.uri.queryParameters['container'] ?? '',
              ),
            ),
          ),
          GoRoute(
            path: 'managed-rules',
            pageBuilder: (context, state) => _screen(
              context,
              state,
              ManagedRulesScreen(
                serverId: state.uri.queryParameters['id'] ?? '',
                containerName: state.uri.queryParameters['container'] ?? '',
              ),
            ),
          ),
          GoRoute(
            path: 'warp',
            pageBuilder: (context, state) => _screen(
              context,
              state,
              WarpExitScreen(
                serverId: state.uri.queryParameters['id'] ?? '',
                containerName: state.uri.queryParameters['container'] ?? '',
              ),
            ),
          ),
          GoRoute(
            path: 'ban',
            pageBuilder: (context, state) => _screen(
              context,
              state,
              ExitBanScreen(
                serverId: state.uri.queryParameters['id'] ?? '',
                containerName: state.uri.queryParameters['container'] ?? '',
              ),
            ),
          ),
        ],
      ),
      GoRoute(
        path: 'services',
        pageBuilder: (context, state) => _screen(
          context,
          state,
          ServicesScreen(serverId: state.uri.queryParameters['id'] ?? ''),
        ),
        routes: [
          GoRoute(
            path: 'settings',
            pageBuilder: (context, state) => _screen(
              context,
              state,
              ServiceSettingsScreen(
                serverId: state.uri.queryParameters['id'] ?? '',
                service: _serviceOf(state.uri.queryParameters['service']),
              ),
            ),
          ),
          GoRoute(
            path: 'installing',
            pageBuilder: (context, state) =>
                _screen(context, state, const ServiceInstallingScreen()),
          ),
        ],
      ),
    ],
  ),
  GoRoute(
    path: AppRoutes.protocolAwg,
    pageBuilder: (context, state) => _screen(
      context,
      state,
      ProtocolSettingsScreen(
        protocol: VpnProtocol.awg,
        serverId: state.uri.queryParameters['id'] ?? '',
        containerName: state.uri.queryParameters['container'] ?? '',
      ),
    ),
    routes: [
      GoRoute(
        path: 'conf',
        pageBuilder: (context, state) => _screen(
          context,
          state,
          SecretGate(
            child: ConfEditScreen(
              protocol: VpnProtocol.awg,
              serverId: state.uri.queryParameters['id'] ?? '',
              containerName: state.uri.queryParameters['container'] ?? '',
            ),
          ),
        ),
      ),
    ],
  ),
  GoRoute(
    path: AppRoutes.protocolWireGuard,
    pageBuilder: (context, state) => _screen(
      context,
      state,
      ProtocolSettingsScreen(
        protocol: VpnProtocol.wireGuard,
        serverId: state.uri.queryParameters['id'] ?? '',
        containerName: state.uri.queryParameters['container'] ?? '',
      ),
    ),
    routes: [
      GoRoute(
        path: 'conf',
        pageBuilder: (context, state) => _screen(
          context,
          state,
          SecretGate(
            child: ConfEditScreen(
              protocol: VpnProtocol.wireGuard,
              serverId: state.uri.queryParameters['id'] ?? '',
              containerName: state.uri.queryParameters['container'] ?? '',
            ),
          ),
        ),
      ),
    ],
  ),
  GoRoute(
    path: AppRoutes.protocolXray,
    pageBuilder: (context, state) => _screen(
      context,
      state,
      XraySettingsScreen(
        serverId: state.uri.queryParameters['id'] ?? '',
        containerName: state.uri.queryParameters['container'] ?? '',
      ),
    ),
  ),
  GoRoute(
    path: AppRoutes.protocolIkev2,
    pageBuilder: (context, state) => _screen(
      context,
      state,
      Ikev2Screen(
        serverId: state.uri.queryParameters['id'] ?? '',
        containerName: state.uri.queryParameters['container'] ?? '',
      ),
    ),
  ),
];

GoRoute _shareRoute(String path) => GoRoute(
  path: path,
  pageBuilder: (context, state) =>
      _screen(context, state, const SecretGate(child: ShareScreen())),
  routes: [
    GoRoute(
      path: 'key-rules',
      pageBuilder: (context, state) => _screen(
        context,
        state,
        KeyRulesScreen(
          serverId: state.uri.queryParameters['id'] ?? '',
          containerName: state.uri.queryParameters['container'] ?? '',
        ),
      ),
    ),
  ],
);

/// [share] adds a copy of the sharing tab, for the settings list to open.
GoRoute _settingsRoute({
  required bool splitTunneling,
  required bool diagnostics,
  required bool share,
}) => GoRoute(
  path: AppRoutes.settings,
  pageBuilder: (context, state) =>
      _screen(context, state, const SettingsScreen()),
  routes: [
    GoRoute(
      path: 'appearance',
      pageBuilder: (context, state) =>
          _screen(context, state, const AppearanceScreen()),
      routes: [
        GoRoute(
          path: 'theme',
          pageBuilder: (context, state) => _screen(
            context,
            state,
            ThemeEditorScreen(id: state.uri.queryParameters['id'] ?? ''),
          ),
        ),
        GoRoute(
          path: 'server-list',
          pageBuilder: (context, state) =>
              _screen(context, state, const ServerListLookScreen()),
        ),
        GoRoute(
          path: 'home-list',
          pageBuilder: (context, state) =>
              _screen(context, state, const HomeListLookScreen()),
        ),
        GoRoute(
          path: 'app-monitor',
          pageBuilder: (context, state) =>
              _screen(context, state, const AppMonitorLookScreen()),
        ),
        GoRoute(
          path: 'switches',
          pageBuilder: (context, state) =>
              _screen(context, state, const SwitchLookScreen()),
        ),
        GoRoute(
          path: 'modals',
          pageBuilder: (context, state) =>
              _screen(context, state, const ModalLookScreen()),
        ),
        GoRoute(
          path: 'glass',
          pageBuilder: (context, state) =>
              _screen(context, state, const GlassLookScreen()),
        ),
        GoRoute(
          path: 'panel',
          pageBuilder: (context, state) =>
              _screen(context, state, const PanelLookScreen()),
        ),
        GoRoute(
          path: 'tiles',
          pageBuilder: (context, state) =>
              _screen(context, state, const SettingsTilesLookScreen()),
        ),
      ],
    ),
    GoRoute(
      path: 'application',
      pageBuilder: (context, state) =>
          _screen(context, state, const ApplicationScreen()),
      routes: [
        GoRoute(
          path: 'hotkeys',
          pageBuilder: (context, state) =>
              _screen(context, state, const HotkeysScreen()),
        ),
        GoRoute(
          path: 'notification',
          pageBuilder: (context, state) =>
              _screen(context, state, const TunnelNotificationScreen()),
        ),
      ],
    ),
    GoRoute(
      path: 'external-control',
      pageBuilder: (context, state) => _screen(
        context,
        state,
        const SecretGate(child: ExternalControlScreen()),
      ),
    ),
    GoRoute(
      path: 'mcp',
      pageBuilder: (context, state) =>
          _screen(context, state, const SecretGate(child: McpScreen())),
    ),
    GoRoute(
      path: 'connection',
      pageBuilder: (context, state) =>
          _screen(context, state, const ConnectionScreen()),
    ),
    GoRoute(
      path: 'dns',
      pageBuilder: (context, state) =>
          _screen(context, state, const DnsScreen()),
      onExit: (context, state) => confirmLeavingResolverPair(context),
    ),
    GoRoute(
      path: 'profile-draft',
      redirect: (context, state) =>
          state.extra is String ? null : AppRoutes.settings,
      pageBuilder: (context, state) =>
          _screen(context, state, switch (state.extra) {
            final String id => ProfileDraftScreen(profileId: id),
            _ => const SettingsScreen(),
          }),
    ),
    if (splitTunneling) _splitTunnelingRoute('split-tunneling'),
    if (share) _shareRoute('share'),
    GoRoute(
      path: 'dpi',
      pageBuilder: (context, state) =>
          _screen(context, state, const DpiBypassScreen()),
      routes: [
        GoRoute(
          path: 'names',
          pageBuilder: (context, state) =>
              _screen(context, state, const DpiNamesScreen()),
        ),
        GoRoute(
          path: 'manual',
          pageBuilder: (context, state) =>
              _screen(context, state, const DpiManualScreen()),
          onExit: (context, state) => confirmLeavingDpiDraft(context),
        ),
      ],
    ),
    GoRoute(
      path: 'kill-switch',
      pageBuilder: (context, state) =>
          _screen(context, state, const KillSwitchScreen()),
    ),
    GoRoute(
      path: 'trusted-networks',
      pageBuilder: (context, state) =>
          _screen(context, state, const TrustedNetworksScreen()),
      routes: [
        GoRoute(
          path: 'names',
          pageBuilder: (context, state) =>
              _screen(context, state, const NetworkNamesScreen()),
        ),
      ],
    ),
    GoRoute(
      path: 'privacy',
      pageBuilder: (context, state) =>
          _screen(context, state, const PrivacyScreen()),
    ),
    GoRoute(
      path: 'proxy',
      pageBuilder: (context, state) =>
          _screen(context, state, const SecretGate(child: ProxyScreen())),
    ),
    GoRoute(
      path: 'ports',
      pageBuilder: (context, state) =>
          _screen(context, state, const PortsScreen()),
    ),
    if (diagnostics) _diagnosticsRoute('diagnostics'),
    GoRoute(
      path: 'backup',
      pageBuilder: (context, state) => _screen(
        context,
        state,
        SecretGate(
          child: BackupScreen(
            incoming: switch (state.extra) {
              final BackupFile file => file,
              _ => null,
            },
          ),
        ),
      ),
      routes: [
        GoRoute(
          path: 'webdav',
          pageBuilder: (context, state) =>
              _screen(context, state, const SecretGate(child: WebDavScreen())),
        ),
      ],
    ),
    GoRoute(
      path: 'about',
      pageBuilder: (context, state) =>
          _screen(context, state, const AboutScreen()),
      routes: [
        GoRoute(
          path: 'licences',
          pageBuilder: (context, state) =>
              _screen(context, state, const LicensesScreen()),
        ),
        GoRoute(
          path: 'tunnel',
          pageBuilder: (context, state) =>
              _screen(context, state, const TunnelGameScreen()),
        ),
      ],
    ),
  ],
);

/// Nested under settings while the tab is off the panel, from the root while
/// it is on it.
GoRoute _splitTunnelingRoute(String path) => GoRoute(
  path: path,
  pageBuilder: (context, state) =>
      _screen(context, state, const SplitTunnelingScreen()),
  routes: [
    GoRoute(
      path: 'sites',
      pageBuilder: (context, state) =>
          _screen(context, state, const SiteSplitScreen()),
      routes: [
        GoRoute(
          path: 'countries',
          pageBuilder: (context, state) =>
              _screen(context, state, const GeoCountriesScreen()),
        ),
        GoRoute(
          path: 'names',
          pageBuilder: (context, state) =>
              _screen(context, state, const ControlNamesScreen()),
        ),
        GoRoute(
          path: 'update',
          pageBuilder: (context, state) => _screen(
            context,
            state,
            HeldUpdateScreen(groupId: state.uri.queryParameters['id'] ?? ''),
          ),
        ),
        GoRoute(
          path: 'draft',
          // The draft lives in memory only: an address alone has none to show.
          redirect: (context, state) =>
              state.extra is RuleDraft ? null : AppRoutes.siteSplitTunneling,
          pageBuilder: (context, state) => _screen(
            context,
            state,
            RuleDraftScreen(
              draft: switch (state.extra) {
                final RuleDraft draft => draft,
                _ => null,
              },
            ),
          ),
        ),
      ],
    ),
    GoRoute(
      path: 'blocked-apps',
      pageBuilder: (context, state) =>
          _screen(context, state, const AppBlockScreen()),
    ),
    GoRoute(
      path: 'selectors',
      pageBuilder: (context, state) =>
          _screen(context, state, const SelectorsScreen()),
      routes: [
        GoRoute(
          path: 'edit',
          pageBuilder: (context, state) => _screen(
            context,
            state,
            SelectorEditorScreen(
              selectorId: switch (state.extra) {
                final String id => id,
                _ => '',
              },
            ),
          ),
        ),
      ],
    ),
    GoRoute(
      path: 'apps',
      pageBuilder: (context, state) =>
          _screen(context, state, const AppSplitScreen()),
      routes: [
        GoRoute(
          path: 'monitor',
          pageBuilder: (context, state) =>
              _screen(context, state, const AppMonitorScreen()),
        ),
        GoRoute(
          path: 'profiles',
          // The apps picked out live in memory only, as a draft of rules does.
          redirect: (context, state) =>
              state.extra is AppWayPick ? null : AppRoutes.appSplitTunneling,
          pageBuilder: (context, state) => _screen(
            context,
            state,
            AppWayScreen(
              apps: switch (state.extra) {
                final AppWayPick pick => pick.apps,
                _ => const {},
              },
            ),
          ),
        ),
      ],
    ),
  ],
);

GoRoute _diagnosticsRoute(String path) => GoRoute(
  path: path,
  pageBuilder: (context, state) =>
      _screen(context, state, const DiagnosticsScreen()),
  routes: [
    GoRoute(
      path: 'logs',
      pageBuilder: (context, state) =>
          _screen(context, state, const LoggingScreen()),
    ),
    GoRoute(
      path: 'config',
      pageBuilder: (context, state) => _screen(
        context,
        state,
        const SecretGate(child: TunnelConfigScreen()),
      ),
    ),
    GoRoute(
      path: 'route',
      pageBuilder: (context, state) => _screen(
        context,
        state,
        RouteCheckScreen(target: state.uri.queryParameters['target']),
      ),
    ),
    GoRoute(
      path: 'check',
      pageBuilder: (context, state) =>
          _screen(context, state, const NetworkCheckScreen()),
    ),
    GoRoute(
      path: 'speed',
      pageBuilder: (context, state) =>
          _screen(context, state, const ServerSpeedScreen()),
    ),
    GoRoute(
      path: 'snapshot',
      pageBuilder: (context, state) =>
          _screen(context, state, const SnapshotScreen()),
    ),
  ],
);

Page<void> _screen(BuildContext context, GoRouterState state, Widget child) =>
    _ScreenPage(
      key: state.pageKey,
      name: state.matchedLocation,
      duration: context.motion.screen,
      child: child,
    );

/// Protocol screens open from a server's, so the server list stays beside them.
/// Settings stand beside every section of theirs, one put on the panel as a tab
/// too, and beside a hidden tab's screens they host.
PaneList? _listBeside(Uri location, List<AppTab> tabs) {
  final path = location.path;
  bool under(String root) => path == root || path.startsWith('$root/');
  if (under(AppRoutes.settings) || tabOf(path, tabs) == AppTab.settings) {
    return const PaneList(
      root: AppRoutes.settings,
      list: SettingsScreen(list: true),
    );
  }
  if (under(AppRoutes.servers) || under(AppRoutes.protocols)) {
    return PaneList(
      root: AppRoutes.servers,
      list: ServersScreen(
        list: true,
        group: path == AppRoutes.servers
            ? location.queryParameters[ServersScreen.groupParameter]
            : null,
      ),
    );
  }
  return null;
}

/// Lets remote arrow keys cross the screen edge into the side panel.
/// A route stops them by default and go_router's shell cannot say otherwise.
final class _ScreenPage extends Page<void> {
  const _ScreenPage({
    required super.key,
    required super.name,
    required this.duration,
    required this.child,
  });

  final Duration duration;
  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) => _ScreenRoute(this);
}

final class _ScreenRoute extends PageRoute<void> {
  _ScreenRoute(_ScreenPage page)
    : _initial = page,
      super(
        settings: page,
        directionalTraversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
      );

  final _ScreenPage _initial;

  /// A page with the same key replaces the settings, not the route.
  _ScreenPage get _page => switch (settings) {
    final _ScreenPage page => page,
    _ => _initial,
  };

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => _page.duration;

  @override
  Duration get reverseTransitionDuration => _page.duration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: _page.child,
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => SharedAxisTransition(
    animation: animation,
    secondaryAnimation: secondaryAnimation,
    transitionType: SharedAxisTransitionType.horizontal,
    fillColor: context.colors.background,
    child: child,
  );
}

/// An unknown or missing name opens the first service, not a blank screen.
ServiceContainer _serviceOf(String? name) {
  for (final service in ServiceContainer.values) {
    if (service.name == name) return service;
  }
  return ServiceContainer.values.first;
}
