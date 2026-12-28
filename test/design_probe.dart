// Not collected by `flutter test`: every settings screen and the server list,
// one image per screen (DESIGN_SIZE=1280x900 shoots a wide window):
// `flutter test test/design_probe.dart --update-goldens --dart-define=DESIGN_SHOTS=before`
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter/foundation.dart' show LicenseEntryWithLineBreaks;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/accent.dart';
import 'package:verqis_client/app/theme/app_themes.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/wallpaper_providers.dart';
import 'package:verqis_client/domain/settings/haze_look.dart';
import 'package:verqis_client/domain/settings/panel_frame.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/logging/app_logger.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/config_import.dart';
import 'package:verqis_client/data/config/saved_xray_sets.dart';
import 'package:verqis_client/features/protocols/xray_sets_providers.dart';
import 'package:verqis_client/data/backup/local_copies.dart';
import 'package:verqis_client/data/backup/webdav_account.dart';
import 'package:verqis_client/data/backup/webdav_client.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/config/managed_rules_codec.dart';
import 'package:verqis_client/data/config/port_forwarding_codec.dart';
import 'package:verqis_client/data/config/port_range_codec.dart';
import 'package:verqis_client/data/install/patches/outbound_address_patch.dart';
import 'package:verqis_client/domain/server/port_forwarding.dart';
import 'package:verqis_client/domain/server/port_range.dart';
import 'package:verqis_client/domain/traffic/managed_rules.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/install/xray_own_site.dart';
import 'package:verqis_client/data/install/patches/access_limits_patch.dart';
import 'package:verqis_client/data/install/patches/key_expiry_patch.dart';
import 'package:verqis_client/data/install/patches/warp_exit_patch.dart';
import 'package:verqis_client/data/platform/global_hotkey_channel.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/licenses/third_party_notices.dart';
import 'package:verqis_client/data/update/update_download.dart';
import 'package:verqis_client/data/update/update_installer.dart';
import 'package:verqis_client/data/update/update_source.dart';
import 'package:verqis_client/domain/update/release_version.dart';
import 'package:verqis_client/domain/update/update_release.dart';
import 'package:verqis_client/data/config/awg_autotune.dart';
import 'package:verqis_client/data/config/awg_generator.dart';
import 'package:verqis_client/data/config/awg_overhead.dart';
import 'package:verqis_client/data/config/awg_tuning_journal.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/install/clients_table.dart';
import 'package:verqis_client/data/install/install_step.dart';
import 'package:verqis_client/data/install/server_mover.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/features/servers/autotune_providers.dart';
import 'package:verqis_client/features/servers/migrate_providers.dart';
import 'package:verqis_client/features/servers/obfuscation_providers.dart';
import 'package:verqis_client/features/servers/provider_rules_providers.dart';
import 'package:verqis_client/data/settings/proxy_codec.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/data/traffic/dpi_engine.dart';
import 'package:verqis_client/data/traffic/dpi_presets.dart';
import 'package:verqis_client/data/traffic/service_availability.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/probe_target.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/failure_layers.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/data/config/service_settings.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/premium_account.dart';
import 'package:verqis_client/domain/server/premium_servers.dart';
import 'package:verqis_client/domain/service/service_container.dart';
import 'package:verqis_client/features/servers/premium_providers.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/server/traffic_cover.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/domain/settings/app_hotkey.dart';
import 'package:verqis_client/domain/settings/mcp_access.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/traffic/dpi_service.dart';
import 'package:verqis_client/domain/traffic/key_bound_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/servers/liveness_providers.dart';
import 'package:verqis_client/features/servers/server_dropdown.dart';
import 'package:verqis_client/features/servers/server_maintenance_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/setup/setup_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/external_control_providers.dart';
import 'package:verqis_client/features/settings/mcp_providers.dart';
import 'package:verqis_client/features/settings/proxy_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/settings/update_providers.dart';
import 'package:verqis_client/features/settings/webdav_providers.dart';
import 'package:verqis_client/features/share/key_rules_providers.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:verqis_client/shared/widgets/brand_mark.dart';
import 'package:verqis_client/features/traffic/dpi_engine_providers.dart';
import 'package:verqis_client/features/traffic/split_driver_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/data/diagnostics/network_check.dart';
import 'package:verqis_client/data/diagnostics/server_speed.dart';
import 'package:verqis_client/data/traffic/app_traffic.dart';
import 'package:verqis_client/data/traffic/route_explainer.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:verqis_client/domain/traffic/resolver_comparison.dart';
import 'package:verqis_client/domain/traffic/route_explanation.dart';
import 'package:verqis_client/features/settings/network_check_providers.dart';
import 'package:verqis_client/features/settings/route_check_providers.dart';
import 'package:verqis_client/features/settings/server_speed_providers.dart';
import 'package:verqis_client/features/traffic/app_monitor_providers.dart';
import 'package:verqis_client/features/traffic/dpi_auto_providers.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_card.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/data/config/qr_chunks.dart';
import 'package:verqis_client/data/config/qt_compression.dart';
import 'package:verqis_client/data/geo/geo_providers.dart';
import 'package:verqis_client/data/share/lan_key_receiver.dart';
import 'package:verqis_client/domain/server/knock.dart';
import 'package:verqis_client/features/import/lan_import_providers.dart';

import 'data/config/config_fixtures.dart';
import 'data/platform/fake_qr_scanner.dart';
import 'data/desktop/test_service.dart';
import 'data/ssh/closed_key_fixture.dart';
import 'data/ssh/fake_ssh_session.dart';
import 'data/storage/in_memory_secure_store.dart';
import 'data/storage/test_stores.dart';
import 'data/traffic/fake_split_driver.dart';
import 'data/traffic/service_availability_test.dart' show refusedAnswer;
import 'data/tunnel/fake_tunnel_channel.dart';
import 'design_support.dart';

const String _set = String.fromEnvironment(
  'DESIGN_SHOTS',
  defaultValue: 'before',
);
const String _only = String.fromEnvironment('DESIGN_ONLY');

/// `WIDTHxHEIGHT` in logical pixels, such as `1280x900` for a wide window.
const String _sizeDefine = String.fromEnvironment(
  'DESIGN_SIZE',
  defaultValue: '412x1800',
);

final Size _size = switch (_sizeDefine
    .split('x')
    .map(double.tryParse)
    .toList()) {
  [final double width?, final double height?] => Size(width, height),
  _ => throw ArgumentError.value(
    _sizeDefine,
    'DESIGN_SIZE',
    'not WIDTHxHEIGHT',
  ),
};

const Map<String, String> _servers = <String, String>{
  'Frankfurt': '203.0.113.10',
  'Helsinki': '203.0.113.24',
  'Tokyo': '203.0.113.57',
};

const Map<String, String> _screens = <String, String>{
  'settings': AppRoutes.settings,
  'settings-search': AppRoutes.settings,
  'import-preview': AppRoutes.importPreview,
  'import-preview-risky': AppRoutes.importPreview,
  'import-preview-geo': AppRoutes.importPreview,
  'import-preview-reality': AppRoutes.importPreview,
  'import-qr': AppRoutes.importQr,
  'import-qr-unavailable': AppRoutes.importQr,
  'import-qr-camera': AppRoutes.importQr,
  'import-qr-series': AppRoutes.importQr,
  'import-lan': AppRoutes.importLan,
  'import-lan-closed': AppRoutes.importLan,
  'import-text-key': AppRoutes.importTextKey,
  'appearance': AppRoutes.appearance,
  'appearance-mark': AppRoutes.appearance,
  'modal-look': AppRoutes.modalLook,
  'glass-look': AppRoutes.glassLook,
  'panel-look': AppRoutes.panelLook,
  'application': AppRoutes.application,
  'application-reset': AppRoutes.application,
  'mcp': AppRoutes.mcp,
  'mcp-on': AppRoutes.mcp,
  'hotkeys': AppRoutes.hotkeys,
  'external-control': AppRoutes.externalControl,
  'connection': AppRoutes.connection,
  'dns': AppRoutes.dns,
  'split': AppRoutes.splitTunneling,
  'split-sites': AppRoutes.siteSplitTunneling,
  'split-apps': AppRoutes.appSplitTunneling,
  'dpi': AppRoutes.dpiBypass,
  'dpi-manual': AppRoutes.dpiManual,
  'kill-switch': AppRoutes.killSwitch,
  'trusted-networks': AppRoutes.trustedNetworks,
  'proxy': AppRoutes.proxy,
  'privacy': AppRoutes.privacy,
  'logging': AppRoutes.logging,
  'diagnostics': AppRoutes.diagnostics,
  'leak-check': AppRoutes.diagnostics,
  'snapshot': AppRoutes.diagnosticsSnapshot,
  'tunnel-config': AppRoutes.tunnelConfig,
  'route-check': AppRoutes.routeCheck,
  'route-check-answer': AppRoutes.routeCheck,
  'network-check': AppRoutes.networkCheck,
  'network-check-done': AppRoutes.networkCheck,
  'server-speed': AppRoutes.serverSpeed,
  'server-speed-done': AppRoutes.serverSpeed,
  'dpi-manual-fake': AppRoutes.dpiManual,
  'dpi-manual-android': AppRoutes.dpiManual,
  'dpi-names': AppRoutes.dpiNames,
  'dpi-names-list': AppRoutes.dpiNames,
  'app-monitor': AppRoutes.appMonitor,
  'app-monitor-access': AppRoutes.appMonitor,
  'backup': AppRoutes.backup,
  'share': AppRoutes.share,
  'share-issued': AppRoutes.share,
  'share-users': AppRoutes.share,
  'share-limits': AppRoutes.share,
  'key-rules': '${AppRoutes.shareKeyRules}?id=frankfurt&container=amnezia-awg',
  'about': AppRoutes.about,
  'about-current': AppRoutes.about,
  'about-update': AppRoutes.about,
  'licences': AppRoutes.licences,
  'servers': AppRoutes.servers,
  'servers-blobs': AppRoutes.servers,
  'home-blobs': AppRoutes.home,
  'failure-look': AppRoutes.home,
  'home-haze': AppRoutes.home,
  'home-floating': AppRoutes.home,
  'settings-floating': AppRoutes.settings,
  'servers-haze': AppRoutes.servers,
  'server-details': '${AppRoutes.serverDetails}?id=frankfurt',
  'server-details-own': '${AppRoutes.serverDetails}?id=warsaw',
  'server-details-caution': '${AppRoutes.serverDetails}?id=warsaw',
  'server-access-key': '${AppRoutes.serverAccess}?id=riga',
  'server-access-password': '${AppRoutes.serverAccess}?id=riga',
  'dpi-on': AppRoutes.dpiBypass,
  'dpi-set': AppRoutes.dpiBypass,
  'dpi-installed': AppRoutes.dpiBypass,
  'dpi-android': AppRoutes.dpiBypass,
  'privacy-on': AppRoutes.privacy,
  'split-on': AppRoutes.splitTunneling,
  'split-rules': AppRoutes.splitTunneling,
  'split-sites-rules': AppRoutes.siteSplitTunneling,
  'split-sites-select': AppRoutes.siteSplitTunneling,
  'split-apps-android': AppRoutes.appSplitTunneling,
  'split-apps-driver-remove': AppRoutes.appSplitTunneling,
  'split-block': AppRoutes.appBlock,
  'split-draft': AppRoutes.siteSplitTunneling,
  'backup-copies': AppRoutes.backup,
  'backup-restore': AppRoutes.backup,
  'backup-select': AppRoutes.backup,
  'backup-webdav': AppRoutes.backup,
  'webdav-on': AppRoutes.webDav,
  'logging-on': AppRoutes.logging,
  'logging-lines': AppRoutes.logging,
  'logging-android': AppRoutes.logging,
  'logging-lifetime': AppRoutes.diagnostics,
  'kill-switch-strict': AppRoutes.killSwitch,
  'kill-switch-android': AppRoutes.killSwitch,
  'privacy-android': AppRoutes.privacy,
  'connection-lan': AppRoutes.connection,
  'connection-up': AppRoutes.connection,
  'dns-set': AppRoutes.dns,
  'dns-absent': AppRoutes.dns,
  'proxy-local': AppRoutes.proxy,
  'proxy-share': AppRoutes.proxy,
  'trusted-networks-set': AppRoutes.trustedNetworks,
  'network-names': AppRoutes.networkNames,
  'appearance-own': AppRoutes.appearance,
  'theme-editor': '${AppRoutes.themeEditor}?id=$_probeThemeId',
  'home-servers': AppRoutes.home,
  'servers-catalog': AppRoutes.servers,
  'server-group': '${AppRoutes.serverGroup}?id=$_probeSubscription',
  'server-group-open': '${AppRoutes.serverGroup}?id=$_probeSubscription',
  'server-group-view': '${AppRoutes.serverGroup}?id=$_probeSubscription',
  'servers-order': AppRoutes.servers,
  'server-patches': '${AppRoutes.patches}?id=oslo',
  'server-patches-reason': '${AppRoutes.patches}?id=oslo',
  'port-forwarding':
      '${AppRoutes.portForwarding}?id=oslo&container=amnezia-awg',
  'port-range': '${AppRoutes.portRange}?id=oslo&container=amnezia-awg',
  'outbound-address':
      '${AppRoutes.outboundAddress}?id=oslo&container=amnezia-awg',
  'multihop': '${AppRoutes.multihop}?id=oslo&container=amnezia-awg',
  'managed-rules': '${AppRoutes.managedRules}?id=oslo&container=amnezia-awg',
  'host-status': '${AppRoutes.hostStatus}?id=amsterdam',
  'service-availability': '${AppRoutes.serviceAvailability}?id=amsterdam',
  'traffic-cover':
      '${AppRoutes.trafficCover}?id=frankfurt&container=amnezia-awg',
  'warp-exit': '${AppRoutes.warpExit}?id=amsterdam&container=amnezia-awg',
  'exit-ban': '${AppRoutes.exitBan}?id=oslo&container=amnezia-awg',
  'protocol-awg': '${AppRoutes.protocolAwg}?id=conf&container=amnezia-awg',
  'awg-generator': '${AppRoutes.awgGenerator}?container=amnezia-awg',
  'xray-settings': '${AppRoutes.protocolXray}?id=warsaw&container=amnezia-xray',
  'xray-own-site': '${AppRoutes.protocolXray}?id=warsaw&container=amnezia-xray',
  'xray-sets': '${AppRoutes.protocolXray}?id=warsaw&container=amnezia-xray',
  'xdrive-grant': '${AppRoutes.protocolXray}?id=warsaw&container=amnezia-xray',
  'ikev2': AppRoutes.protocolIkev2,
  'conf-edit': '${AppRoutes.awgConf}?id=conf&container=amnezia-awg',
  'services': '${AppRoutes.services}?id=amsterdam',
  'services-no-ssh': '${AppRoutes.services}?id=frankfurt',
  'service-sftp': '${AppRoutes.serviceSettings}?id=amsterdam&service=sftp',
  'service-mtproxy':
      '${AppRoutes.serviceSettings}?id=amsterdam&service=mtProxy',
  'service-telemt': '${AppRoutes.serviceSettings}?id=amsterdam&service=telemt',
  'service-tproxy': '${AppRoutes.serviceSettings}?id=amsterdam&service=tProxy',
  'service-tor': '${AppRoutes.serviceSettings}?id=amsterdam&service=torWebsite',
  'service-dns': '${AppRoutes.serviceSettings}?id=amsterdam&service=amneziaDns',
  'premium': '${AppRoutes.serverGroup}?id=$_probePremium',
  'premium-open': '${AppRoutes.serverGroup}?id=$_probePremium',
  'premium-connect': AppRoutes.premiumConnect,
  'obfuscation': _probeObfuscationRoute,
  'obfuscation-prepared': _probeObfuscationRoute,
  'obfuscation-failed': _probeObfuscationRoute,
  'obfuscation-rollback': _probeObfuscationRoute,
  'autotune': _probeAutotuneRoute,
  'autotune-running': _probeAutotuneRoute,
  'autotune-done': _probeAutotuneRoute,
  'server-move': '${AppRoutes.serverMove}?id=oslo',
  'server-move-other': '${AppRoutes.serverMove}?id=oslo',
  'server-move-running': '${AppRoutes.serverMove}?id=oslo',
  'server-move-done': '${AppRoutes.serverMove}?id=oslo',
  'provider-rules': '${AppRoutes.subscriptionRules}?id=$_probeSubscription',
  'provider-rules-accepted':
      '${AppRoutes.subscriptionRules}?id=$_probeSubscription',
  'intro': AppRoutes.intro,
  'intro-protocols': AppRoutes.intro,
  'intro-machine': AppRoutes.intro,
  'setup-source': AppRoutes.setupSource,
  'setup-source-read': AppRoutes.setupSource,
  'setup-source-more': AppRoutes.setupSource,
  'setup-credentials': AppRoutes.setupCredentials,
  'setup-credentials-filled': AppRoutes.setupCredentials,
  'setup-credentials-host-key': AppRoutes.setupCredentials,
  'setup-protocols': AppRoutes.setupProtocols,
  'setup-protocols-added': '${AppRoutes.serverDetails}?id=riga',
  'setup-settings': AppRoutes.setupProtocols,
  'setup-settings-alt': '${AppRoutes.serverDetails}?id=riga',
  'setup-settings-xray': AppRoutes.setupProtocols,
  'setup-installing': AppRoutes.setupInstalling,
  'setup-installing-busy': AppRoutes.setupInstalling,
  'setup-installing-failed': AppRoutes.setupInstalling,
  'setup-installing-cancelled': AppRoutes.setupInstalling,
  'setup-installing-interrupted': AppRoutes.setupInstalling,
};

/// A machine whose key no longer matches the one remembered for it.
const String _probeChangedKeyHost = '198.51.100.66';

const String _probeObfuscationRoute =
    '${AppRoutes.obfuscation}?id=oslo&container=amnezia-awg';
const String _probeAutotuneRoute =
    '${AppRoutes.autotune}?id=oslo&container=amnezia-awg';

/// What a screen needs switched on before it shows more than its switch.
final Map<String, Future<void> Function(ProviderContainer)> _prepare = {
  'mcp-on': (container) async {
    await container.read(mcpAccessControllerProvider.future);
    final access = container.read(mcpAccessControllerProvider.notifier);
    await access.setEnabled(enabled: true);
    await access.issue(name: 'Claude Code', level: McpLevel.control);
    await access.issue(name: 'Codex', level: McpLevel.read);
  },
  'external-control': (container) async {
    final preferences = container.read(sharedPreferencesProvider);
    await preferences.setBool('app.externalControl', true);
    await preferences.setString(
      'app.externalControlSecret',
      'k7Qm2vXp9RtL4wZa',
    );
    container.invalidate(externalControlControllerProvider);
  },
  'dpi-on': (container) => container
      .read(dpiBypassEnabledControllerProvider.notifier)
      .set(enabled: true),
  'dpi-set': _dpiSet,
  'dpi-manual-fake': _dpiManualFake,
  'dpi-manual-android': _dpiManualFake,
  'dpi-names-list': _dpiNames,
  'route-check-answer': _routeAnswer,
  'dpi-installed': _dpiSet,
  'dpi-android': _dpiSet,
  'privacy-on': (container) => container
      .read(privacyControllerProvider.notifier)
      .setEnabled(enabled: true),
  'privacy-android': (container) => container
      .read(privacyControllerProvider.notifier)
      .setEnabled(enabled: true),
  'split-on': (container) async {
    await container.read(trafficPolicyControllerProvider.future);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setRulesEnabled(enabled: true);
  },
  'split-rules': _splitRules,
  'split-sites-rules': _splitRules,
  'split-sites-select': _splitRules,
  'split-apps-android': _splitRules,
  'split-block': _splitRules,
  'split-draft': _splitRules,
  'backup-copies': _backupCopies,
  'backup-restore': _backupCopies,
  'backup-select': _backupCopies,
  'backup-webdav': (container) async {
    await _backupCopies(container);
    await _webDavConnected(container);
  },
  'webdav-on': _webDavConnected,
  'logging-on': (container) => container
      .read(loggingEnabledControllerProvider.notifier)
      .set(enabled: true),
  'logging-lines': _loggingLines,
  'logging-android': _loggingLines,
  'logging-lifetime': _loggingLines,
  'dns-set': (container) async {
    await container.read(trafficPolicyControllerProvider.future);
    final policy = container.read(trafficPolicyControllerProvider.notifier);
    await policy.setResolvers(primary: '9.9.9.9', secondary: '149.112.112.112');
    await policy.setDnsTransport(DnsTransport.https);
    await policy.setSystemDns(enabled: true);
    for (final (value, resolver) in [
      ('corp.example', '10.0.0.53'),
      ('lan', '192.168.0.1'),
    ]) {
      await policy.saveResolverRule(
        ResolverRule(kind: RuleKind.zone, value: value, resolver: resolver),
      );
    }
  },
  'connection-lan': (container) async {
    await container.read(trafficPolicyControllerProvider.future);
    await container
        .read(localNetworkControllerProvider.notifier)
        .set(enabled: true);
    final policies = container.read(trafficPolicyControllerProvider.notifier);
    await policies.setLocalNetworksConnectedOnly(only: true);
    await policies.addLocalNetworks('100.64.5.0/24', inTunnel: false);
  },
  'connection-up': (container) => container
      .read(connectionFallbackEnabledControllerProvider.notifier)
      .set(enabled: true),
  'proxy-local': (container) => _proxyUp(
    container,
    ProxyMode.loopback,
    const ProxySession(listening: '127.0.0.1:1080'),
  ),
  'proxy-share': (container) => _proxyUp(
    container,
    ProxyMode.share,
    const ProxySession(
      listening: '0.0.0.0:1080',
      shared: true,
      reachable: '192.168.1.5',
      addresses: [
        ProxyAddress(address: '192.168.1.5', transport: NetworkTransport.wifi),
        ProxyAddress(
          address: '10.0.0.20',
          transport: NetworkTransport.ethernet,
        ),
      ],
      clients: 2,
    ),
  ),
  'trusted-networks-set': _trustedNetworksSet,
  'kill-switch-strict': (container) async {
    await container.read(trafficPolicyControllerProvider.future);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setKillSwitch(KillSwitchMode.strict);
  },
  'share-users': _shareUsers,
  'share-limits': _shareUsers,
  'dns-absent': (container) async {
    await _sshServer(container, keyed: false);
    await container.read(serversControllerProvider.notifier).activate('riga');
  },
  'server-details-own': _ownServer,
  'server-details-caution': _ownServer,
  'server-access-key': (container) => _sshServer(container, keyed: true),
  'server-access-password': (container) => _sshServer(container, keyed: false),
  'key-rules': (container) => container
      .read(issuedRulesControllerProvider('frankfurt', 'amnezia-awg').notifier)
      .save(
        const KeyBoundRules(
          issuedBy: 'Офис',
          rules: [
            TrafficRule(
              kind: RuleKind.zone,
              value: 'ru',
              direction: RuleDirection.bypass,
            ),
            TrafficRule(
              kind: RuleKind.domain,
              value: 'intranet.example',
              direction: RuleDirection.bypass,
            ),
          ],
        ),
      ),
  'appearance-own': _appearanceOwn,
  'theme-editor': (container) =>
      container.read(customThemesControllerProvider.notifier).save(_probeTheme),
  'home-servers': (container) => _serverCatalog(container, active: 'de'),
  'failure-look': _cutServer,
  'home-blobs': (container) => container
      .read(wallpaperKindControllerProvider.notifier)
      .select(WallpaperKind.blobs),
  'servers-blobs': (container) => container
      .read(wallpaperKindControllerProvider.notifier)
      .select(WallpaperKind.blobs),
  'home-haze': (container) async {
    await container.read(hazeProgramProvider.future);
    await container
        .read(wallpaperKindControllerProvider.notifier)
        .select(WallpaperKind.haze);
    await container
        .read(hazeLookControllerProvider.notifier)
        .usePreset(HazePreset.vivid);
  },
  'home-floating': (container) async {
    await container
        .read(panelFrameControllerProvider.notifier)
        .select(PanelFrame.apart);
    await container
        .read(wallpaperKindControllerProvider.notifier)
        .select(WallpaperKind.blobs);
  },
  'settings-floating': (container) => container
      .read(panelFrameControllerProvider.notifier)
      .select(PanelFrame.centre),
  'servers-haze': (container) async {
    await container.read(hazeProgramProvider.future);
    await container
        .read(wallpaperKindControllerProvider.notifier)
        .select(WallpaperKind.haze);
  },
  'servers-catalog': (container) =>
      _serverCatalog(container, active: 'frankfurt'),
  'server-group': (container) => _serverCatalog(container, active: 'de'),
  'server-group-open': (container) => _serverCatalog(container, active: 'de'),
  'server-group-view': (container) => _serverCatalog(container, active: 'de'),
  'servers-order': (container) =>
      _serverCatalog(container, active: 'frankfurt'),
  'server-patches': _patchedServer,
  'server-patches-reason': _patchedServer,
  'port-forwarding': _patchedServer,
  'port-range': _patchedServer,
  'outbound-address': _patchedServer,
  'multihop': _patchedServer,
  'managed-rules': _patchedServer,
  'obfuscation': _patchedServer,
  'obfuscation-prepared': _patchedServer,
  'obfuscation-failed': _patchedServer,
  'obfuscation-rollback': _patchedServer,
  'autotune': _patchedServer,
  'autotune-running': _patchedServer,
  'autotune-done': (container) async {
    await _patchedServer(container);
    await container
        .read(tuningJournalControllerProvider.notifier)
        .record('oslo', 'amnezia-awg', _probeRun);
  },
  'server-move': _patchedServer,
  'server-move-other': _patchedServer,
  'server-move-running': _patchedServer,
  'server-move-done': _patchedServer,
  'setup-protocols-added': (container) => _sshServer(container, keyed: false),
  'setup-settings-alt': (container) => _sshServer(container, keyed: false),
  'provider-rules': (container) => _providerRules(container, waiting: true),
  'provider-rules-accepted': (container) =>
      _providerRules(container, waiting: false),
  'host-status': _probeMachine,
  'service-availability': _probeMachine,
  'traffic-cover': (container) async {
    final servers = container.read(serversControllerProvider.notifier);
    final server = container
        .read(serversControllerProvider)
        .value
        ?.servers
        .withId('frankfurt');
    final awg = server?.tunnelContainerNamed('amnezia-awg');
    if (server == null || awg == null) return;
    await servers.replace(
      server.withContainer(
        awg.copyWith(cover: const TrafficCover(mode: CoverMode.quiet)),
      ),
    );
  },
  'warp-exit': (container) async {
    await _probeMachine(container);
    final servers = container.read(serversControllerProvider.notifier);
    final server = container
        .read(serversControllerProvider)
        .value
        ?.servers
        .withId('amsterdam');
    final awg = server?.tunnelContainerNamed('amnezia-awg');
    if (server == null || awg == null) return;
    await servers.replace(
      server.withContainer(
        awg.copyWith(
          patches: {
            ...awg.patches,
            ServerPatchId.warpExit: WarpExitPatch.encodeServices({
              CheckedService.chatGpt,
              CheckedService.gemini,
            }),
          },
        ),
      ),
    );
  },
  'protocol-awg': _importedConf,
  'conf-edit': _importedConf,
  'exit-ban': _patchedServer,
  'xray-settings': _ownServer,
  'xray-own-site': (container) async {
    await _ownServer(container);
    container
        .read(xrayOwnSiteControllerProvider.notifier)
        .note(
          'warsaw',
          XrayOwnSiteState(
            certificateUntil: DateTime(2027, 3, 25),
            files: 3,
            bytes: 48 * 1024,
          ),
        );
  },
  'xray-sets': (container) async {
    await _ownServer(container);
    await container
        .read(savedXraySetsControllerProvider.notifier)
        .save(
          SavedXraySet.of(
            name: 'XHTTP Reality',
            settings: const {'xray_transport': 'xhttp'},
            createdAt: DateTime(2026, 11, 2),
          ),
        );
  },
  'xdrive-grant': _ownServer,
  'services': _probeServices,
  'service-sftp': _probeServices,
  'service-mtproxy': _probeServices,
  'service-telemt': _probeServices,
  'service-tproxy': _probeServices,
  'service-tor': _probeServices,
  'service-dns': _probeServices,
  'premium': _probePremiumGroup,
  'premium-open': _probePremiumGroup,
};

/// The machine of [_shareUsers] with SFTP, MTProxy, a Tor site and AmneziaDNS
/// up, answering the AmneziaDNS reading and the proxy's diagnostics.
Future<void> _probeServices(ProviderContainer container) async {
  await _shareUsers(container);
  _probeSsh
    ..containerFiles[AmneziaDns.forwardFile] =
        '${AmneziaDns.edeLine}\n${AmneziaDns.includeLine}\n'
        '${AmneziaDns.forwardIncludeLine}\n'
    ..containerFiles[AmneziaDns.upstreamFile] = forwardingToCloudflare
    ..containerFiles[AmneziaDns.zonesFile] = unboundZones([
      'ads.example',
      'tracker.example',
    ])
    ..answer('echo verqis_dns=ready', stdout: 'verqis_dns=ready\n')
    ..answer('-o do-ip6', stdout: 'yes\n')
    ..answer(
      'docker inspect',
      stdout:
          'running true\n'
          'socket 0: 00000000:20FB 00000000:0000 0A\n'
          'socket 1: 020011AC:20FB 010200C0:7D1F 01\n'
          'dc 1 open\ndc 2 open\ndc 3 closed\n',
    );
  ContainerConfig service(ServiceContainer kind, Map<String, Object?> server) =>
      ContainerConfig(
        containerName: kind.wireName,
        protocolConfig: OpaqueProtocolConfig(
          server: server,
          client: const {},
          protocolName: kind.settingsKey,
        ),
      );
  const secret = 'ee1f6a0c3b5d7e9f2a4c6e8b0d2f4a6c8e';
  final servers = container.read(serversControllerProvider.notifier);
  final server = container
      .read(serversControllerProvider)
      .value
      ?.servers
      .withId('amsterdam');
  if (server == null) return;
  await servers.replace(
    server
        .withService(
          service(ServiceContainer.sftp, {
            'port': '2222',
            'userName': 'anna',
            'password': 'Kq7vX2pLm9',
          }),
        )
        .withService(
          service(ServiceContainer.mtProxy, {
            'port': '8443',
            ServiceSettingKeys.mtProxySecret: secret,
            ServiceSettingKeys.mtProxyTgLink:
                'tg://proxy?server=203.0.113.88&port=8443&secret=$secret',
            ServiceSettingKeys.mtProxyTmeLink:
                'https://t.me/proxy?server=203.0.113.88&port=8443'
                '&secret=$secret',
          }),
        )
        .withService(
          service(ServiceContainer.torWebsite, {
            ServiceSettingKeys.site: 'p53lf57qovyuvwsc6xnrppyply3vtqm7l6pcobkmyqsiofyeznfu5uqd.onion',
          }),
        )
        .withService(service(ServiceContainer.amneziaDns, const {})),
  );
}

const String _probePremium = 'probe-premium';

/// A Premium group as the gateway last read it: four countries, three devices
/// of five with this one among them, a file for a router, support named.
Future<void> _probePremiumGroup(ProviderContainer container) async {
  const countries = [
    PremiumCountry(code: 'de', name: 'Германия', protocols: ['awg', 'vless']),
    PremiumCountry(code: 'fi', name: 'Финляндия', protocols: ['awg', 'vless']),
    PremiumCountry(code: 'nl', name: 'Нидерланды', protocols: ['awg']),
    PremiumCountry(code: 'us', name: 'США', protocols: ['awg', 'vless']),
  ];
  await container
      .read(serversControllerProvider.notifier)
      .settleSubscription(
        ServerGroup(
          id: _probePremium,
          name: 'Amnezia Premium',
          source: PremiumSource(
            interval: SubscriptionInterval.manual,
            refreshesOnLaunch: false,
            country: 'fi',
            updatedAt: DateTime(2026, 11, 20, 9, 12),
            account: PremiumAccount(
              endsAt: DateTime.utc(2027, 4, 19),
              activeDevices: 3,
              maxDevices: 5,
              renewable: true,
              countries: countries,
              support: const PremiumSupport(
                telegram: '@amnezia_support',
                email: 'help@example.org',
              ),
              issued: [
                PremiumIssue(
                  code: 'fi',
                  kind: 'gateway_account',
                  installation: _probeInstallation,
                  os: 'Windows',
                  downloadedAt: DateTime.utc(2026, 11, 2),
                ),
                PremiumIssue(
                  code: 'de',
                  name: 'Pixel 8',
                  kind: 'gateway_account',
                  installation: 'other-installation',
                  os: 'Android',
                  downloadedAt: DateTime.utc(2026, 10, 14),
                ),
                PremiumIssue(
                  code: 'nl',
                  name: 'Нидерланды',
                  kind: 'country_config',
                  downloadedAt: DateTime.utc(2026, 11, 8),
                ),
              ],
            ),
          ),
        ),
        premiumServers(
          groupId: _probePremium,
          countries: countries,
          current: const [],
          allowlistName: 'Белый список',
        ),
      );
}

const String _probeInstallation = '0b8f2c1e-4d3a-4f6b-9e2d-7a1c5b3e9f00';

/// Premium offered, with a gateway that is never asked.
final List<Override> _probePremiumOverrides = [
  premiumOfferedProvider.overrideWithValue(true),
  premiumInstallationProvider.overrideWith((ref) async => _probeInstallation),
];

/// An AmneziaWG server imported from a `.conf`, so it has a file to edit.
Future<void> _importedConf(ProviderContainer container) async {
  final imported = switch (importConfigFromText(awgConf)) {
    Success(:final value) => value.server,
    Failure(:final failure) => throw StateError('$failure'),
  };
  await container
      .read(serversControllerProvider.notifier)
      .add(
        Server(
          id: 'conf',
          name: 'Riga',
          hostName: imported.hostName,
          defaultContainerName: imported.defaultContainerName,
          containers: imported.containers,
        ),
      );
}

/// A machine of [_shareUsers] that answers its status and the availability
/// check: a disk nearly full, two containers, a refusing country.
Future<void> _probeMachine(ProviderContainer container) async {
  await _shareUsers(container);
  _probeSsh
    ..answerEach(r'echo "host $(hostname', [
      'host ams-vps-1\n'
          'os Ubuntu 24.04.1 LTS\n'
          'kernel 6.8.0-45-generic\n'
          'uptime 486213.44\n'
          'load 0.42 0.31 0.27\n'
          'cpu 2\n'
          'memory 2061389824 903248384\n'
          'disk 25226960896 2388776448\n'
          'container amnezia-awg\trunning\tUp 3 hours\n'
          'container amnezia-dns\texited\tExited (137) 2 hours ago\n'
          'log amnezia-awg none\n'
          'port udp 0.0.0.0:55424 users:(("amneziawg-go",pid=1210,fd=7))\n'
          'port tcp 0.0.0.0:22 users:(("sshd",pid=812,fd=3))\n'
          'port udp 127.0.0.1:53 users:(("unbound",pid=930,fd=5))\n'
          'firewall ufw Status: active\n'
          'interface eth0 91234567890 10234567890\n'
          'interface docker0 1234567 7654321\n',
    ])
    ..answerEach('for s in', [refusedAnswer]);
}

/// A category of two and three rules outside it, a list of applications and
/// one without the network.
Future<void> _splitRules(ProviderContainer container) async {
  await container.read(trafficPolicyControllerProvider.future);
  final policies = container.read(trafficPolicyControllerProvider.notifier);
  await policies.setRulesEnabled(enabled: true);
  await policies.addGroup('Работа');
  final work = container
      .read(trafficPolicyControllerProvider)
      .value
      ?.groups
      .single
      .id;
  for (final rule in [
    TrafficRule(
      kind: RuleKind.zone,
      value: 'corp.example',
      direction: RuleDirection.bypass,
      groupId: work,
    ),
    TrafficRule(
      kind: RuleKind.domain,
      value: 'intranet.example',
      direction: RuleDirection.bypass,
      groupId: work,
    ),
    const TrafficRule(
      kind: RuleKind.domain,
      value: 'youtube.com',
      direction: RuleDirection.tunnel,
    ),
    const TrafficRule(
      kind: RuleKind.zone,
      value: 'ru',
      direction: RuleDirection.bypass,
    ),
    const TrafficRule(
      kind: RuleKind.ip,
      value: '10.0.0.0/8',
      direction: RuleDirection.block,
    ),
  ]) {
    await policies.addRule(rule);
  }
  await policies.setAppPackages(['org.telegram.messenger', 'org.example.bank']);
  await policies.setAppsEnabled(enabled: true);
  await policies.setBlockedApps(['org.example.game'], onDesktop: false);
}

const String _probeSubscription = 'probe-sub';

/// A group of two, a subscription with a provider's word and a cap, and the
/// rest at the top level, every server measured.
Future<void> _serverCatalog(
  ProviderContainer container, {
  required String active,
}) async {
  final servers = container.read(serversControllerProvider.notifier);
  final created = await servers.createGroup('Работа', serverId: 'helsinki');
  if (created case Success(:final value)) {
    await servers.moveServer('tokyo', (groupId: value, index: 1));
  }
  await servers.settleSubscription(
    ServerGroup(
      id: _probeSubscription,
      name: 'Provider',
      source: SubscriptionSource(
        url: 'https://panel.example/sub',
        arrival: SubscriptionArrival(
          usage: SubscriptionUsage(
            download: 12 << 30,
            total: 50 << 30,
            expire: DateTime(2027, 1, 15),
          ),
          announce: 'Плановые работы на узлах в Азии 22 ноября.',
          supportUrl: 'https://panel.example/support',
          updatedAt: DateTime(2026, 11, 20, 9, 12),
        ),
      ),
    ),
    [
      for (final (id, name, host) in [
        ('de', '🇩🇪 Berlin', '198.51.100.1'),
        ('fr', '🇫🇷 Paris', '198.51.100.2'),
        ('jp', '🇯🇵 Tokyo', '198.51.100.3'),
      ])
        decodeServer(
          id: id,
          json: amneziaServerJson(name: name, host: host),
        ),
    ],
  );
  await servers.activate(active);
}

/// Answers by address, so every row of a server list has its figure.
final List<Override> _measuredServers = [
  probeRunnerProvider.overrideWithValue(
    (target, {until}) async => switch (target) {
      HandshakeTarget(host: '203.0.113.10') => const ProbeAnswered(
        Duration(milliseconds: 48),
      ),
      HandshakeTarget(host: '203.0.113.24') => const ProbeAnswered(
        Duration(milliseconds: 212),
      ),
      HandshakeTarget(host: '198.51.100.1') => const ProbeAnswered(
        Duration(milliseconds: 64),
      ),
      HandshakeTarget(host: '198.51.100.2') => const ProbeAnswered(
        Duration(milliseconds: 91),
      ),
      _ => const ProbeSilence(),
    },
  ),
];

/// A server of one's own with three accesses: one with a deadline, one held
/// to a quota and a speed, one plain. The second is shown unfolded.
Future<void> _shareUsers(ProviderContainer container) async {
  final json = amneziaServerJson(name: 'Amsterdam', host: '203.0.113.88');
  json['userName'] = 'root';
  json['password'] = 'secret';
  json['dns1'] = AmneziaDns.address;
  final servers = container.read(serversControllerProvider.notifier);
  await servers.add(decodeServer(id: 'amsterdam', json: json));
  await servers.activate('amsterdam');
}

/// A server of one's own with the patches that have screens set, and a second
/// one to chain through. Both answer over [_probeSsh].
Future<void> _patchedServer(ProviderContainer container) async {
  _probeSsh
    ..answer('command -v systemctl', stdout: '/usr/bin/systemctl\n')
    ..answer('-C dockerd', stdout: '/usr/bin/dockerd -H fd://\n')
    ..answer(
      'ip -4 -o addr show',
      stdout:
          '2: eth0    inet 203.0.113.70/24 scope global eth0\n'
          '2: eth0    inet 203.0.113.71/24 scope global secondary eth0\n',
    );
  Server record(String id, String name, String host, {bool patched = false}) {
    final decoded = decodeServer(
      id: id,
      json: amneziaServerJson(name: name, host: host),
    );
    return Server(
      id: decoded.id,
      name: decoded.name,
      hostName: decoded.hostName,
      defaultContainerName: decoded.defaultContainerName,
      credentials: const ServerCredentials(
        userName: 'root',
        secretData: 'secret',
      ),
      containers: [
        for (final entry in decoded.containers)
          ContainerConfig(
            containerName: entry.containerName,
            protocolConfig: entry.protocolConfig,
            patches: patched
                ? {
                    ServerPatchId.portForwarding: encodeForwardingRules([
                      ForwardingRule(
                        id: 'torrent',
                        name: 'Торрент',
                        ports: const [PortRange.single(51413)],
                        protocol: ForwardedProtocol.both,
                        targetAddress: '10.8.1.2',
                        createdAt: DateTime(2026, 11, 2),
                      ),
                      ForwardingRule(
                        id: 'game',
                        name: '',
                        ports: const [PortRange(27015, 27020)],
                        protocol: ForwardedProtocol.udp,
                        targetAddress: '10.8.1.2',
                        createdAt: DateTime(2026, 11, 3),
                      ),
                    ]),
                    ServerPatchId.portRange: encodePortRange(
                      const ServerPortRange(ports: PortRange(20000, 20100)),
                    ),
                    ServerPatchId.outboundAddress: {
                      OutboundAddressPatch.addressKey: '203.0.113.71',
                    },
                    ServerPatchId.managedRules: encodeManagedRulesSettings(
                      const ManagedRulesSource(address: '10.8.1.0', port: 8453),
                      const [
                        TrafficRule(
                          kind: RuleKind.zone,
                          value: 'ru',
                          direction: RuleDirection.bypass,
                        ),
                        TrafficRule(
                          kind: RuleKind.domain,
                          value: 'intranet.example',
                          direction: RuleDirection.bypass,
                        ),
                      ],
                    ),
                  }
                : const {},
          ),
      ],
    );
  }

  final servers = container.read(serversControllerProvider.notifier);
  await servers.add(record('oslo', 'Oslo', '203.0.113.70', patched: true));
  await servers.add(record('bergen', 'Bergen', '203.0.113.90'));
}

const List<TrafficRule> _probeAcceptedRules = [
  TrafficRule(
    kind: RuleKind.zone,
    value: 'ru',
    direction: RuleDirection.bypass,
  ),
  TrafficRule(
    kind: RuleKind.domain,
    value: 'youtube.com',
    direction: RuleDirection.tunnel,
  ),
  TrafficRule(
    kind: RuleKind.domain,
    value: 'ads.example',
    direction: RuleDirection.block,
  ),
  TrafficRule(
    kind: RuleKind.domain,
    value: 'bank.example',
    direction: RuleDirection.tunnel,
  ),
];

/// A subscription's rules accepted, and with [waiting] a second version that
/// adds, turns and drops some.
Future<void> _providerRules(
  ProviderContainer container, {
  required bool waiting,
}) async {
  await _serverCatalog(container, active: 'de');
  final key = const SubscriptionRuleSet(_probeSubscription).key;
  final rules = container.read(providerRulesControllerProvider.notifier);
  const ignored = {
    ProviderRulesIgnored.dns,
    ProviderRulesIgnored.engineSettings,
  };
  const accepted = ProviderRuleSet(
    rules: _probeAcceptedRules,
    ignored: ignored,
  );
  await rules.offer(key, (set: accepted, refusal: null));
  await rules.accept(key, accepted);
  if (!waiting) return;
  await rules.offer(key, (
    set: const ProviderRuleSet(
      rules: [
        TrafficRule(
          kind: RuleKind.zone,
          value: 'ru',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.domain,
          value: 'youtube.com',
          direction: RuleDirection.tunnel,
        ),
        TrafficRule(
          kind: RuleKind.domain,
          value: 'bank.example',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.zone,
          value: 'by',
          direction: RuleDirection.bypass,
        ),
        TrafficRule(
          kind: RuleKind.ip,
          value: '198.51.100.0/24',
          direction: RuleDirection.tunnel,
        ),
      ],
      ignored: ignored,
    ),
    refusal: null,
  ));
}

const Map<String, Object?> _probeSet = {
  ConfigKeys.junkPacketCount: '4',
  ConfigKeys.junkPacketMinSize: '40',
  ConfigKeys.junkPacketMaxSize: '70',
  ConfigKeys.initPacketJunkSize: '30',
  ConfigKeys.responsePacketJunkSize: '47',
  ConfigKeys.cookieReplyPacketJunkSize: '20',
  ConfigKeys.transportPacketJunkSize: '12',
  ConfigKeys.initPacketMagicHeader: '1020325451-1020325460',
  ConfigKeys.responsePacketMagicHeader: '3288052141-3288052150',
  ConfigKeys.underloadPacketMagicHeader: '1766607858-1766607867',
  ConfigKeys.transportPacketMagicHeader: '2160687502-2160687511',
};

/// The set on the probe's Oslo, the one before it, and three accesses: this
/// device's and two handed out. With [prepared] a set waits on the responder
/// and the device has fetched it. With [fails] the server does not answer.
final class _ProbeObfuscation extends ObfuscationController {
  _ProbeObfuscation({this.prepared = false, this.fails = false});

  final bool prepared;
  final bool fails;

  @override
  Future<ObfuscationView> build(String serverId, String containerName) async {
    final record = ref
        .read(serversControllerProvider)
        .value
        ?.servers
        .withId(serverId)
        ?.tunnelContainerNamed(containerName);
    if (fails || record == null) {
      throw const ConfigFailure(ConfigFailureReason.missing);
    }
    return ObfuscationView(
      container: record,
      docker: DockerContainer.awg,
      current: _probeSet,
      previous: {..._probeSet, ConfigKeys.junkPacketCount: '3'},
      accesses: const [
        ServerClient(clientId: 'own', name: 'Этот телефон'),
        ServerClient(
          clientId: 'laptop',
          name: 'Ноутбук Ани',
          allowedIps: '10.8.1.3/32',
        ),
        ServerClient(
          clientId: 'tv',
          name: 'Телевизор',
          allowedIps: '10.8.1.4/32',
        ),
      ],
      ownClientId: 'own',
      prepared: prepared
          ? const {
              ConfigKeys.junkPacketCount: '6',
              ConfigKeys.junkPacketMinSize: '24',
              ConfigKeys.junkPacketMaxSize: '512',
              ConfigKeys.initPacketJunkSize: '64',
              ConfigKeys.responsePacketJunkSize: '47',
              ConfigKeys.cookieReplyPacketJunkSize: '20',
              ConfigKeys.transportPacketJunkSize: '12',
              ConfigKeys.initPacketMagicHeader: '1020325451-1020325460',
              ConfigKeys.responsePacketMagicHeader: '3288052141-3288052150',
              ConfigKeys.underloadPacketMagicHeader: '1766607858-1766607867',
              ConfigKeys.transportPacketMagicHeader: '2160687502-2160687511',
            }
          : null,
      takers: prepared ? const {'10.8.1.3'} : const {},
    );
  }
}

const List<TuningResult> _probeMeasured = [
  TuningResult(
    candidate: TuningCandidate(
      settings: _probeSet,
      kind: CandidateKind.current,
    ),
    measurement: CandidateMeasurement(
      overhead: AwgOverhead(perPacket: 12, perHandshake: 420),
      rise: Duration(seconds: 2),
      held: true,
      speeds: [48.2],
    ),
  ),
  TuningResult(
    candidate: TuningCandidate(
      settings: _probeSet,
      kind: CandidateKind.preset,
      preset: AwgPreset.speed,
    ),
    measurement: CandidateMeasurement(
      overhead: AwgOverhead(perPacket: 0, perHandshake: 180),
      rise: Duration(seconds: 1),
      held: true,
      speeds: [61.7],
    ),
  ),
  TuningResult(
    candidate: TuningCandidate(
      settings: _probeSet,
      kind: CandidateKind.preset,
      preset: AwgPreset.disguise,
    ),
    measurement: CandidateMeasurement(
      overhead: AwgOverhead(perPacket: 40, perHandshake: 2400),
    ),
  ),
];

/// Three of nineteen sets measured, the fourth being raised.
const TuningProgress _probeRunning = TuningProgress(
  phase: TuningPhase.measuring,
  total: 19,
  current: TuningCandidate(
    settings: _probeSet,
    kind: CandidateKind.junkSize,
    detail: 'Jmin = 24, Jmax = 512',
  ),
  results: _probeMeasured,
);

/// A run over, its winner applied.
final TuningProgress _probeDone = TuningProgress(
  outcome: TuningOutcome(winner: _probeMeasured[1]),
  results: _probeMeasured,
  total: 19,
);

final TuningRun _probeRun = TuningRun(
  at: DateTime(2026, 11, 20, 9, 12),
  networkName: 'Wi-Fi · Home-5G',
  entries: const [
    TuningEntry(
      kind: CandidateKind.current,
      rose: true,
      held: true,
      rise: Duration(seconds: 2),
      speed: 48.2,
      overheadPerPacket: 12,
      overheadPerHandshake: 420,
    ),
    TuningEntry(
      kind: CandidateKind.preset,
      preset: AwgPreset.speed,
      rose: true,
      held: true,
      rise: Duration(seconds: 1),
      speed: 61.7,
      overheadPerPacket: 0,
      overheadPerHandshake: 180,
      winner: true,
    ),
    TuningEntry(
      kind: CandidateKind.preset,
      preset: AwgPreset.disguise,
      rose: false,
      held: false,
      overheadPerPacket: 40,
      overheadPerHandshake: 2400,
    ),
  ],
);

final class _ProbeTuning extends ObfuscationTuningController {
  _ProbeTuning(this.progress);

  final TuningProgress progress;

  @override
  TuningProgress build(String serverId, String containerName) => progress;
}

const List<InstallStep> _probePlan = [
  InstallStep.checkAccess,
  InstallStep.checkServer,
  InstallStep.installDocker,
  InstallStep.checkPort,
  InstallStep.buildContainer,
  InstallStep.runContainer,
  InstallStep.configureContainer,
  InstallStep.startContainer,
  InstallStep.applyPatches,
  InstallStep.issueClientConfig,
];

/// An installation already under way, so the screen starts none of its own.
List<Override> _probeInstalling(InstallProgress progress) => [
  installControllerProvider.overrideWith(
    () => _ProbeInstall(
      InstallActivity(
        job: const InstallJob(
          target: ProtocolInstall(DockerContainer.awg2),
          hostName: '203.0.113.10',
          route: AppRoutes.setupInstalling,
        ),
        progress: progress,
      ),
    ),
  ),
];

final class _ProbeInstall extends InstallController {
  _ProbeInstall(this.activity);

  final InstallActivity activity;

  @override
  InstallActivity build() => activity;
}

/// Kept as it is: the screen clears what it finds on opening.
final class _ProbeMove extends MigrateController {
  _ProbeMove(this.progress);

  final MigrationProgress progress;

  @override
  MigrationProgress? build() => progress;

  @override
  void clear() {}
}

/// A server of one's own with two ways in and a spare entrance. The scan the
/// card starts by itself is run here first, and the record laid back over
/// what it folded in: the probe's machine answers with other containers.
Future<void> _ownServer(ProviderContainer container) async {
  final json = twoContainerServerJson(name: 'Warsaw', host: '203.0.113.40')
    ..['userName'] = 'root'
    ..['password'] = 'secret';
  final decoded = decodeServer(id: 'warsaw', json: json);
  final first = decoded.containers.first;
  final owned = decoded.copyWith(
    containers: [
      ...decoded.containers,
      ContainerConfig(
        containerName: 'verqis-awg-alt',
        protocolConfig: first.protocolConfig,
      ),
    ],
  );
  final servers = container.read(serversControllerProvider.notifier);
  await servers.add(owned);
  await container.read(serverScanControllerProvider.notifier).rescan(owned);
  await servers.replace(owned);
}

const String _probeAccessKey =
    'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMo/oaq69ANQhU3xr54IW9wXmpgO/wPQYBGs'
    'bZ8opODh verqis@Riga';

/// A machine opened by this application's key, or by its password.
Future<void> _sshServer(
  ProviderContainer container, {
  required bool keyed,
}) async {
  final decoded = decodeServer(
    id: 'riga',
    json: amneziaServerJson(name: 'Riga', host: '203.0.113.41'),
  );
  await container
      .read(serversControllerProvider.notifier)
      .add(
        Server(
          id: decoded.id,
          name: decoded.name,
          hostName: decoded.hostName,
          containers: decoded.containers,
          defaultContainerName: decoded.defaultContainerName,
          credentials: ServerCredentials(
            userName: 'root',
            secretData: keyed
                ? '-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n'
                      '-----END OPENSSH PRIVATE KEY-----\n'
                : 'secret',
          ),
          accessKey: keyed ? _probeAccessKey : null,
        ),
      );
}

const String _probeLaptop = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';
const String _probePhone = 'QwErTy1UiOpAsDfGhJkLzXcVbNm0987654321QwErT=';
const String _probeTv = 'AsDfGh2JkLzXcVbNm1QwErTyUiOp0987654321AsDfG=';

/// What the server of [_shareUsers] answers. Nothing else on the probe has
/// credentials to open a session with.
final FakeSshSession _probeSsh = () {
  const gigabyte = 1 << 30;
  final now = DateTime.now().toUtc();
  final deadline = now.add(const Duration(days: 12));
  final session = FakeSshSession()
    ..answer(
      'docker ps -a',
      stdout:
          'amnezia-awg\tUp 3 hours\t0.0.0.0:55424->55424/udp\n'
          'amnezia-dns\tUp 3 hours\t53/udp\n',
    )
    ..answer(
      'show all',
      stdout:
          'peer: $_probeLaptop\n'
          '  allowed ips: 10.8.1.2/32\n'
          '  latest handshake: 40 seconds ago\n'
          'peer: $_probePhone\n'
          '  allowed ips: 10.8.1.3/32\n'
          '  latest handshake: 2 hours, 3 minutes ago\n'
          'peer: $_probeTv\n'
          '  allowed ips: 10.8.1.4/32\n',
    );
  session.containerFiles['/opt/amnezia/awg/clientsTable'] = jsonEncode([
    {
      'clientId': _probeLaptop,
      'userData': {
        'clientName': 'Ноутбук Ани',
        'icon': 'work',
        'expiresAt': deadline.toIso8601String(),
        'creationDate': '12 нояб. 2026',
      },
    },
    {
      'clientId': _probePhone,
      'userData': {
        'clientName': 'Телефон',
        'quotaBytes': 50 * gigabyte,
        'quotaPeriod': 'month',
        'rateKbits': 20000,
        'creationDate': '3 окт. 2026',
      },
    },
    {
      'clientId': _probeTv,
      'userData': {'clientName': 'Телевизор', 'icon': 'video'},
    },
  ]);
  session.containerFiles[PatchEntrypoint.script] =
      '#!/bin/bash\ntail -f /dev/null\n';
  session.containerFiles[KeyExpiryPatch.schedulePath] =
      '${deadline.millisecondsSinceEpoch ~/ 1000} $_probeLaptop';
  session.containerFiles[AccessLimitsPatch.limitsPath] =
      '$_probePhone ${50 * gigabyte} month 20000 10.8.1.3\n';
  session.containerFiles[AccessLimitsPatch.statePath] =
      '$_probePhone ${18 * gigabyte} ${18 * gigabyte} 202611 1762000000 0\n';
  session.containerFiles[AccessLimitsPatch.stampPath] =
      '${now.millisecondsSinceEpoch ~/ 1000 - 120}\n';
  return session;
}();

/// Lets the work a tap started run its course, as `rest` does between steps.
Future<void> _probeSettle(WidgetTester tester) async {
  for (var round = 0; round < 3; round++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }
}

Future<void> _probeTurn(WidgetTester tester, int pages) async {
  for (var page = 0; page < pages; page++) {
    await tester.tap(find.text('Далее'));
    await _probeSettle(tester);
  }
}

Future<void> _probeType(WidgetTester tester, String header, String text) async {
  await tester.enterText(find.widgetWithText(AppTextField, header).first, text);
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> _probeAddProtocol(WidgetTester tester) async {
  final add = find.text('Добавить протокол');
  await tester.ensureVisible(add);
  await tester.tap(add);
  await _probeSettle(tester);
}

Future<void> _probeNext(WidgetTester tester) async {
  final next = find.text('Далее').last;
  await tester.ensureVisible(next);
  await tester.tap(next);
  await _probeSettle(tester);
}

const String _probeThemeId = '${CustomTheme.idPrefix}probe';

/// A theme of one's own beside the built-ins, for the gallery and the editor.
const CustomTheme _probeTheme = CustomTheme(
  id: _probeThemeId,
  name: 'Сумерки',
  colors: AppColors.dark,
);

/// A theme and an accent of one's own and a picture behind the home screen.
Future<void> _appearanceOwn(ProviderContainer container) async {
  await container
      .read(customThemesControllerProvider.notifier)
      .save(_probeTheme);
  await container
      .read(slotAccentControllerProvider(Brightness.dark).notifier)
      .select(const AccentSettings(hue: 200, saturation: 0.55));
  await container
      .read(wallpaperControllerProvider.notifier)
      .use(File('assets/flags/ad.png').readAsBytesSync());
}

/// What a screen shows only on another platform than the host's.
final Map<String, List<Override>> _scoped = {
  'setup-installing': _probeInstalling(
    const InstallRunning(_probePlan, InstallStep.buildContainer),
  ),
  'setup-installing-busy': _probeInstalling(
    const InstallRunning(
      _probePlan,
      InstallStep.installDocker,
      isServerBusy: true,
    ),
  ),
  'setup-installing-failed': _probeInstalling(
    const InstallFailed(
      _probePlan,
      InstallStep.installDocker,
      ServerFailure(ServerFailureReason.dockerMissing),
    ),
  ),
  'setup-installing-cancelled': _probeInstalling(const InstallCancelled()),
  'setup-installing-interrupted': _probeInstalling(const InstallInterrupted()),
  'premium': _probePremiumOverrides,
  'premium-open': _probePremiumOverrides,
  'premium-connect': _probePremiumOverrides,
  'home-servers': _measuredServers,
  'servers-catalog': _measuredServers,
  'server-group': _measuredServers,
  'server-group-open': _measuredServers,
  'server-group-view': _measuredServers,
  'servers-order': _measuredServers,
  'hotkeys': [globalHotkeyChannelProvider.overrideWithValue(_ProbeHotkeys())],
  'import-preview-geo': [geoTablesMissingProvider.overrideWithValue(true)],
  'import-qr': [qrScannerProvider.overrideWithValue(_probeQrCamera)],
  'import-qr-camera': [qrScannerProvider.overrideWithValue(_probeQrBroken)],
  'import-qr-series': [qrScannerProvider.overrideWithValue(_probeQrSeries)],
  'import-lan': _probeLan(['192.168.1.20', '10.0.0.7']),
  'import-lan-closed': _probeLan([]),
  'backup-webdav': [
    webDavClientProvider.overrideWithValue(_ProbeWebDav()),
    webDavLastUploadProvider.overrideWith(
      (ref) async => Result.success(DateTime(2026, 11, 20, 9, 12)),
    ),
  ],
  'webdav-on': [
    webDavClientProvider.overrideWithValue(_ProbeWebDav()),
    webDavLastUploadProvider.overrideWith(
      (ref) async => Result.success(DateTime(2026, 11, 20, 9, 12)),
    ),
  ],
  'dpi-installed': [
    dpiEngineControllerProvider.overrideWith(_InstalledDpiEngine.new),
  ],
  'dpi-android': [onDesktopHostProvider.overrideWithValue(false)],
  'dpi-manual-android': [onDesktopHostProvider.overrideWithValue(false)],
  'leak-check': [onDesktopHostProvider.overrideWithValue(false)],
  'route-check-answer': [
    connectionStateControllerProvider.overrideWith(_UpConnection.new),
    // No channel answers here, and a failed list retries past the shot.
    installedAppsProvider.overrideWith((ref) async => const []),
    routeExplainerProvider.overrideWith(
      (ref) => RouteExplainer(
        ref.watch(tunnelChannelProvider),
        lookup: (name) async => ['198.51.100.7', '198.51.100.8'],
      ),
    ),
  ],
  'network-check-done': [
    networkCheckControllerProvider.overrideWith(_ProbeNetworkCheck.new),
  ],
  'server-speed-done': [
    serverSpeedControllerProvider.overrideWith(_ProbeServerSpeed.new),
  ],
  'app-monitor': [
    appTrafficSourceProvider.overrideWithValue(_ProbeTraffic(locked: false)),
    appMonitorProvider.overrideWith(AppMonitor.new),
    monitoredAppsProvider.overrideWith(monitoredApps),
  ],
  'app-monitor-access': [
    onDesktopHostProvider.overrideWithValue(false),
    appTrafficSourceProvider.overrideWithValue(_ProbeTraffic(locked: true)),
    appMonitorProvider.overrideWith(AppMonitor.new),
    monitoredAppsProvider.overrideWith(monitoredApps),
  ],
  'logging-android': [
    onDesktopHostProvider.overrideWithValue(false),
    tunnelChannelProvider.overrideWithValue(_androidLogs),
  ],
  'kill-switch-android': [onDesktopHostProvider.overrideWithValue(false)],
  'split-rules': [onDesktopHostProvider.overrideWithValue(false)],
  'split-apps-android': [onDesktopHostProvider.overrideWithValue(false)],
  'split-apps-driver-remove': [
    onDesktopHostProvider.overrideWithValue(true),
    splitDriverProvider.overrideWithValue(FakeSplitDriver(installed: true)),
    splitDriverControllerProvider.overrideWith(SplitDriverController.new),
  ],
  'split-block': [onDesktopHostProvider.overrideWithValue(false)],
  'connection-up': [
    onDesktopHostProvider.overrideWithValue(false),
    dualPathSupportedProvider.overrideWithValue(true),
    waitForNetworkSupportedProvider.overrideWithValue(true),
    connectionStateControllerProvider.overrideWith(_UpConnection.new),
    tunnelStatisticsControllerProvider.overrideWith(_UpStatistics.new),
  ],
  'about-current': [
    ..._probeUpdates,
    updateControllerProvider.overrideWith(_CurrentUpdate.new),
  ],
  'about-update': [
    ..._probeUpdates,
    updateControllerProvider.overrideWith(_AvailableUpdate.new),
  ],
  'licences': [
    licenseDocumentProvider.overrideWith((ref) async => _probeLicences),
  ],
  'privacy-android': [
    tunnelNotificationSupportedProvider.overrideWithValue(true),
    secureScreenSupportedProvider.overrideWith((ref) async => true),
    locationOverrideSupportedProvider.overrideWithValue(true),
  ],
  'obfuscation': [
    obfuscationControllerProvider.overrideWith2((_) => _ProbeObfuscation()),
  ],
  'obfuscation-prepared': [
    obfuscationControllerProvider.overrideWith2(
      (_) => _ProbeObfuscation(prepared: true),
    ),
  ],
  'obfuscation-failed': [
    obfuscationControllerProvider.overrideWith2(
      (_) => _ProbeObfuscation(fails: true),
    ),
  ],
  'obfuscation-rollback': [
    obfuscationControllerProvider.overrideWith2((_) => _ProbeObfuscation()),
  ],
  'autotune': [
    obfuscationControllerProvider.overrideWith2((_) => _ProbeObfuscation()),
  ],
  'autotune-running': [
    obfuscationControllerProvider.overrideWith2((_) => _ProbeObfuscation()),
    obfuscationTuningControllerProvider.overrideWith2(
      (_) => _ProbeTuning(_probeRunning),
    ),
  ],
  'autotune-done': [
    obfuscationControllerProvider.overrideWith2((_) => _ProbeObfuscation()),
    obfuscationTuningControllerProvider.overrideWith2(
      (_) => _ProbeTuning(_probeDone),
    ),
  ],
  'server-move-running': [
    migrateControllerProvider.overrideWith(
      () => _ProbeMove(
        const MigrationRunning(
          MigrationStage.installing,
          containerName: 'amnezia-awg',
          done: 1,
          total: 3,
        ),
      ),
    ),
  ],
  'server-move-done': [
    migrateControllerProvider.overrideWith(
      () => _ProbeMove(
        const MigrationSucceeded(
          Server(
            id: 'oslo',
            name: 'Oslo',
            hostName: '198.51.100.7',
            containers: [],
          ),
          sourceRetired: false,
          sameMachine: false,
        ),
      ),
    ),
  ],
};

/// A first piece faked with no cut, and a datagram sent ahead of QUIC.
Future<void> _dpiManualFake(ProviderContainer container) => container
    .read(dpiStrategyControllerProvider.notifier)
    .set(
      DpiStrategy.none.copyWith(
        tls: DpiStrategy.none.tls.copyWith(fake: true, disorder: true),
        datagram: const DpiFake(on: DpiFake.quicDatagram, repeats: 2),
      ),
    );

/// Names found and written by hand, one frozen and one learned elsewhere.
Future<void> _dpiNames(ProviderContainer container) async {
  await container
      .read(dpiBypassEnabledControllerProvider.notifier)
      .set(enabled: true);
  await container
      .read(dpiManualNamesControllerProvider.notifier)
      .add('typed.example');
  await container.read(dpiAutoNamesControllerProvider.notifier).observe(const [
    'blocked.example\t-1',
    'frozen.example\t0\t\t\t\t4t\tsilence\tfrozen',
    'video.example\t1',
  ]);
}

/// Two addresses past the tunnel by a rule, and a network that swaps the
/// answer for a stub.
Future<void> _routeAnswer(ProviderContainer container) async {
  if (container.read(tunnelChannelProvider) case final FakeTunnelChannel fake) {
    fake
      ..routeAnswer = const RouteExplanation(
        engine: RouteEngine.service,
        resolver: ResolverRoute.network,
        resolverAddress: '192.168.0.1',
        verdicts: [
          RouteVerdict(
            address: '198.51.100.7',
            direction: RouteDirection.bypass,
            reason: RouteReason.rule,
            ruleKind: RuleKind.zone,
            ruleValue: 'bank.ru',
            sharedAddress: true,
          ),
          RouteVerdict(
            address: '198.51.100.8',
            direction: RouteDirection.bypass,
            reason: RouteReason.rule,
            ruleKind: RuleKind.zone,
            ruleValue: 'bank.ru',
            sharedAddress: true,
          ),
        ],
      )
      ..comparisonAnswer = const ResolverComparison(
        tunnel: ResolverSide(
          status: ResolverStatus.answered,
          resolver: '9.9.9.9',
          addresses: ['104.16.0.1'],
        ),
        network: ResolverSide(
          status: ResolverStatus.answered,
          resolver: '192.168.0.1',
          addresses: ['10.10.34.36'],
        ),
      );
  }
}

/// The bypass on with a ready set and two services, as somebody using it has it.
Future<void> _dpiSet(ProviderContainer container) async {
  await container
      .read(dpiBypassEnabledControllerProvider.notifier)
      .set(enabled: true);
  await container
      .read(dpiStrategyControllerProvider.notifier)
      .set(DpiPreset.name.strategy);
  for (final service in DpiService.values) {
    await container
        .read(dpiServicesControllerProvider.notifier)
        .set(service, enabled: true);
  }
}

/// A named Wi-Fi the tunnel is held down in, a second network trusted, and
/// a server bound to Wi-Fi.
Future<void> _trustedNetworksSet(ProviderContainer container) async {
  const home = NetworkFingerprint(
    transport: NetworkTransport.wifi,
    subnet: '192.168.1.0/24',
    gateway: '192.168.1.1',
  );
  container.read(serviceNetworkControllerProvider.notifier).report((
    fingerprint: home,
    name: 'Home-5G',
    metered: false,
    routerMac: null,
  ));
  final networks = container.read(trustedNetworksControllerProvider.notifier);
  await container.read(trustedNetworksControllerProvider.future);
  await networks.trust((
    fingerprint: home,
    name: 'Home-5G',
    metered: false,
    routerMac: null,
  ));
  await networks.trust((
    fingerprint: const NetworkFingerprint(
      transport: NetworkTransport.ethernet,
      subnet: '10.0.0.0/24',
      gateway: '10.0.0.1',
    ),
    name: null,
    metered: false,
    routerMac: null,
  ));
  await networks.rename(
    const TrustedNetwork(
      fingerprint: NetworkFingerprint(
        transport: NetworkTransport.ethernet,
        subnet: '10.0.0.0/24',
        gateway: '10.0.0.1',
      ),
    ),
    'Офис',
  );
  await container.read(networkServersControllerProvider.future);
  await container
      .read(networkServersControllerProvider.notifier)
      .choose(NetworkTransport.wifi, serverId: 'helsinki');
  container
      .read(trustedNetworkHoldControllerProvider.notifier)
      .report(down: true);
}

/// A port raised by this window in [mode], as [session] reports it.
Future<void> _proxyUp(
  ProviderContainer container,
  ProxyMode mode,
  ProxySession session,
) async {
  await container.read(proxyProfileControllerProvider.future);
  await container.read(proxyProfileControllerProvider.notifier).setMode(mode);
  final profile = container.read(activeProxyProfileProvider);
  container.read(runningTunnelConfigProvider.notifier).started({
    ConfigKeys.proxy: encodeProxyProfile(profile),
  });
  container.read(proxySessionControllerProvider.notifier).report(session);
}

/// The log on with a session's worth of lines, as one kept for a problem has it.
Future<void> _loggingLines(ProviderContainer container) async {
  AppLogger.clearRecent();
  await container
      .read(loggingEnabledControllerProvider.notifier)
      .set(enabled: true);
  const connection = AppLogger('connection');
  connection.info('Connecting with AmneziaWG');
  connection.info('Handshake completed in 84 ms');
  connection.info('Session up, MTU 1420');
  const AppLogger('dns').info('Names answered through the tunnel');
  connection.warning('The network changed: Wi-Fi to mobile');
  connection.info('Session carried over to the new network');
}

/// A tunnel that keeps a file of its own, an eighth of its bound used.
/// A server whose site name the network cuts, with a connection just failed.
Future<void> _cutServer(ProviderContainer container) async {
  await container
      .read(serversControllerProvider.notifier)
      .add(
        decodeServer(
          id: 'warsaw',
          json: {
            ...xrayIssuedServerJson(),
            'description': 'Warsaw',
            'userName': 'root',
            'password': 'secret',
            'port': 22,
          },
        ),
      );
  if (container.read(tunnelChannelProvider) case final FakeTunnelChannel fake) {
    fake
      ..doors = {
        '203.0.113.20:443': ServerDoor.open,
        '203.0.113.20:22': ServerDoor.open,
      }
      ..greeting = const ServerGreeting(
        own: GreetingAnswer.cut,
        other: GreetingAnswer.stranger,
        keyless: GreetingAnswer.cut,
      )
      ..emitStatus(ConnectionStatus.failed);
  }
}

final FakeTunnelChannel _androidLogs = FakeTunnelChannel()
  ..boundsLogSize = true
  ..logText = [
    for (var line = 0; line < 4000; line++)
      '11-20 09:${(line ~/ 60 % 60).toString().padLeft(2, '0')}:'
          '${(line % 60).toString().padLeft(2, '0')}.000Z 4120 4133 I '
          '[engine] Tunnel: keepalive sent',
  ].join('\n');

/// Three local copies an hour apart, one of them named after a deleted server.
Future<void> _backupCopies(ProviderContainer container) async {
  final repository = await container.read(backupRepositoryProvider.future);
  final entries = switch (await repository.collect()) {
    Success(:final value) => value,
    Failure() => const <String, Object?>{},
  };
  for (final (hour, reason, subject) in [
    (7, LocalCopyReason.serverDeleted, 'Oslo'),
    (8, LocalCopyReason.restoreReplaced, null),
    (9, LocalCopyReason.beforeReset, null),
  ]) {
    await repository.copies.add(
      LocalCopy(
        takenAt: DateTime(2026, 11, 20, hour, 30),
        reason: reason,
        subject: subject,
        entries: entries,
      ),
    );
  }
  container.invalidate(localCopiesProvider);
}

/// A storage that took a backup this morning.
Future<void> _webDavConnected(ProviderContainer container) async {
  final repository = await container.read(
    webDavAccountRepositoryProvider.future,
  );
  await repository.save(
    WebDavAccount(
      folder: Uri.parse('https://cloud.example.com/dav/'),
      user: 'anna',
      password: 'secret',
    ),
  );
  container.invalidate(webDavAccountControllerProvider);
}

/// Answers as a storage holding one backup would.
final class _ProbeWebDav implements WebDavClient {
  @override
  Future<Result<void>> check(WebDavAccount account) async =>
      const Result.success(null);

  @override
  Future<Result<void>> upload(WebDavAccount account, Uint8List backup) async =>
      const Result.success(null);

  @override
  Future<Result<DateTime?>> lastUpload(WebDavAccount account) async =>
      Result.success(DateTime(2026, 11, 20, 9, 12));

  @override
  Future<Result<Uint8List>> download(WebDavAccount account) async =>
      const Result.failure(WebDavFailure(WebDavFailureReason.noBackup));
}

/// A build that looks for releases, so the about screen shows its updates.
final List<Override> _probeUpdates = [
  updatesSupportedProvider.overrideWithValue(true),
  updateSourceProvider.overrideWithValue(_ProbeReleases()),
  updateInstallerProvider.overrideWithValue(_ProbeInstaller()),
];

final UpdateRelease _probeRelease = UpdateRelease(
  version: ReleaseVersion(2026, 11, 21, 1),
  signed: DateTime.utc(2026, 11, 21),
  assets: const {},
  manifest: '{}',
  signature: '',
);

final class _ProbeReleases implements UpdateSource {
  @override
  Future<Result<UpdateRelease?>> latest() async =>
      Result.success(_probeRelease);
}

final class _ProbeInstaller implements UpdateInstaller {
  @override
  bool offers(UpdateRelease release) => true;

  @override
  Stream<void> get learned => const Stream<void>.empty();

  @override
  Future<Result<void>> install(
    UpdateRelease release, {
    required UpdateProgress onProgress,
  }) async => const Result.success(null);

  @override
  Future<void> arrived() async {}
}

/// Settled before the screen opens: a check of its own would toast over it.
final class _CurrentUpdate extends UpdateController {
  @override
  UpdateState build() => const UpdateCurrent();

  @override
  ({ReleaseVersion promised, bool arrived})? start() => null;
}

final class _AvailableUpdate extends UpdateController {
  @override
  UpdateState build() => UpdateAvailable(_probeRelease);

  @override
  ({ReleaseVersion promised, bool arrived})? start() => null;
}

/// The application's licence and two components, a few paragraphs each.
final List<LicenseLine> _probeLicences = [
  for (final (components, text) in [
    (
      [applicationComponent, 'Server scripts'],
      'GNU GENERAL PUBLIC LICENSE\nVersion 3, 29 June 2007\n\n'
          'Copyright (C) 2007 Free Software Foundation, Inc.\n\n'
          'Everyone is permitted to copy and distribute verbatim copies of '
          'this license document, but changing it is not allowed.',
    ),
    (
      ['wintun'],
      'Prebuilt Binaries License\n\n'
          '1. DEFINITIONS. "Software" means the precise contents of the '
          '"wintun-x.y.z.zip" archive.\n\n'
          '2. LICENSE GRANT. WireGuard LLC grants to you a non-exclusive '
          'license to use the Software.',
    ),
    (
      ['xray-core'],
      'Mozilla Public License Version 2.0\n\n'
          '1. Definitions\n\n'
          '1.1. "Contributor" means each individual or legal entity that '
          'creates, contributes to the creation of, or owns Covered Software.',
    ),
  ]) ...[
    LicenseHeading(components),
    for (final paragraph in LicenseEntryWithLineBreaks(
      components,
      text,
    ).paragraphs)
      LicenseBody(paragraph),
  ],
];

ImportedConfig _probeImported(Map<String, Object?> json) =>
    switch (importConfigFromText(jsonEncode(json))) {
      Success(:final value) => value,
      Failure(:final failure) => throw StateError('$failure'),
    };

/// An AmneziaWG key with the ceiling its issuer set.
ImportedConfig _probeBoundedImport() {
  final json = amneziaServerJson(name: 'Oslo', host: '203.0.113.70');
  final container = (json['containers']! as List).first as Map<String, Object?>;
  container['keyLimit'] = <String, Object?>{
    'quotaBytes': 53687091200,
    'quotaPeriod': 'month',
    'rateKbits': 20000,
  };
  return _probeImported(json);
}

/// Everything the preview asks consent for at once: OpenVPN lines, a knock
/// and a key behind a passphrase.
ImportedConfig _probeRiskyImport() {
  final imported = _probeImported(openVpnServerJson());
  return ImportedConfig(
    server: imported.server.copyWith(
      knock: const ServerKnock(
        entries: [
          KnockEntry(
            host: '198.51.100.9',
            port: 1234,
            transport: KnockTransport.udp,
            payload: '<b 0xdeadbeef>',
          ),
        ],
      ),
      credentials: const ServerCredentials(
        userName: 'root',
        secretData: closedKey,
      ),
    ),
    format: imported.format,
    warning: imported.warning,
  );
}

ImportedConfig _probeStaleRealityImport() {
  final imported = importConfigFromText(
    'vless://4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31@vpn.example.org:443'
    '?type=tcp&security=reality&flow=xtls-rprx-vision&fp=hellochrome_120'
    '&pbk=kJfn4-MXR3ZR-emfp4VIkfk_fEteZ5k4yTbvcJTHLSg&sid=a1b2#Berlin',
  );
  return switch (imported) {
    Success(:final value) => value,
    Failure(:final failure) => throw StateError('$failure'),
  };
}

/// What a route takes besides its address.
final Map<String, Object? Function()> _extras = {
  'import-preview': _probeBoundedImport,
  'import-preview-risky': _probeRiskyImport,
  'import-preview-geo': () => _probeImported(xrayRoutedServerJson()),
  'import-preview-reality': _probeStaleRealityImport,
};

final FakeQrScanner _probeQrCamera = FakeQrScanner();
final FakeQrScanner _probeQrBroken = FakeQrScanner()..failed.value = true;
final FakeQrScanner _probeQrSeries = FakeQrScanner();

final class _ProbeInbox implements LanKeyInbox {
  _ProbeInbox(this.address);

  final InternetAddress address;

  @override
  Uri get link =>
      Uri(scheme: 'http', host: address.address, port: 8421, path: '/k7Qm2v');

  @override
  Future<void> close() async {}
}

/// The controller is overridden too, or it would read the host's own
/// addresses through the parent scope.
List<Override> _probeLan(List<String> addresses) => [
  lanImportControllerProvider.overrideWith(LanImportController.new),
  lanAddressFinderProvider.overrideWithValue(
    () async => [for (final address in addresses) InternetAddress(address)],
  ),
  lanPageTemplateProvider.overrideWith((ref) async => '{{title}}'),
  lanKeyInboxOpenerProvider.overrideWithValue(
    ({required address, required page, required onKey}) async =>
        _ProbeInbox(address),
  ),
];

/// What a screen shows only once something on it is opened.
final Map<String, Future<void> Function(WidgetTester)> _opened = {
  'leak-check': (tester) async {
    final row = find.textContaining('утечк').first;
    await tester.ensureVisible(row);
    await tester.tap(row);
  },
  'route-check-answer': (tester) async {
    await tester.enterText(find.byType(TextField).first, 'online.bank.ru');
    await tester.tap(find.text('Проверить').last);
  },
  'service-mtproxy': (tester) async {
    final run = find.text('Проверить с сервера');
    await tester.ensureVisible(run);
    await tester.tap(run);
  },
  'premium-open': (tester) async {
    final row = find.text('Подробности');
    await tester.tap(
      row.evaluate().isNotEmpty
          ? row
          : find.bySemanticsLabel(RegExp('Подробности')).first,
    );
  },
  'xray-own-site': (tester) async {
    await tester.tap(find.text('Свой сайт'));
    await _probeSettle(tester);
    await _probeType(tester, 'Домен', 'site.example.org');
  },
  'xray-sets': (tester) async {
    final sets = find.text('Наборы настроек').last;
    await tester.ensureVisible(sets);
    await tester.tap(sets);
  },
  'xdrive-grant': (tester) async {
    final connect = find.text('Подключить хранилище').last;
    await tester.ensureVisible(connect);
    await tester.tap(connect);
  },
  'share-issued': (tester) async {
    final share = find.widgetWithText(AppButton, 'Поделиться');
    await tester.ensureVisible(share);
    await tester.tap(share);
  },
  'share-users': (tester) async {
    // On a phone the users stand behind their segment, a wide window has both.
    final users = find.text('Пользователи');
    if (users.evaluate().isNotEmpty) {
      await tester.tap(users);
      await _probeSettle(tester);
    }
    final strip = find.bySemanticsLabel('Подробности и статистика').at(1);
    await tester.ensureVisible(strip);
    await tester.tap(strip);
  },
  'share-limits': (tester) async {
    await _opened['share-users']?.call(tester);
    await _probeSettle(tester);
    for (final hint in [
      'Квота проверяется раз в пять минут',
      'Предел действует в обе стороны',
    ]) {
      final line = find.text(hint).first;
      await tester.ensureVisible(line);
      await tester.tap(line);
      await _probeSettle(tester);
    }
  },
  'split-apps-driver-remove': (tester) async {
    await tester.tap(find.byTooltip('Ещё'));
    await _probeSettle(tester);
    await tester.tap(find.text('Удалить драйвер'));
  },
  'server-patches-reason': (tester) async {
    final row = find.text('Сроки доступов').last;
    await tester.ensureVisible(row);
    await tester.tap(row);
  },
  'servers-order': (tester) => tester.tap(find.byTooltip('Изменить порядок')),
  'server-details-caution': (tester) async {
    final caution = find.text('Осторожно');
    await tester.ensureVisible(caution);
    unawaited(Scrollable.ensureVisible(tester.element(caution)));
  },
  'server-group-open': (tester) => tester.tap(find.text('Подробности')),
  'appearance-mark': (tester) async {
    final mark = find.byType(BrandMark).last;
    await tester.ensureVisible(mark);
    await tester.tap(mark);
  },
  'server-group-view': (tester) =>
      tester.tap(find.byTooltip('Сортировка и фильтры')),
  'failure-look': (tester) async {
    await tester.tap(find.text('Выяснить причину'));
    await _probeSettle(tester);
  },
  'home-servers': (tester) async {
    await tester.tap(
      find.descendant(
        of: find.byType(ServerDropdown),
        matching: find.byType(AppCard),
      ),
    );
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  },
  'application-reset': (tester) async {
    final reset = find.text('Сбросить настройки');
    await tester.ensureVisible(reset);
    await tester.tap(reset);
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    for (final section in ['Правила трафика', 'Настройки приложения']) {
      final tile = find.text(section).last;
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pump(const Duration(milliseconds: 100));
    }
  },
  'mcp-on': (tester) => tester.tap(find.text('Codex')),
  // Typed in the Russian layout, so the screen also says what it read.
  'settings-search': (tester) =>
      tester.enterText(find.byType(EditableText).first, 'вты'),
  'import-qr-series': (tester) async {
    final codes = encodeQrChunks(
      qCompress(
        utf8.encode(jsonEncode(openVpnBundleServerJson(certificateLines: 7))),
      ),
    );
    _probeQrSeries
      ..scan(codes[2])
      ..scan(codes[0]);
  },
  'split-sites-select': (tester) async {
    await tester.tap(find.byTooltip('Выбрать правила'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('youtube.com'));
  },
  // The category's bin opens the draft that says what goes with it.
  'split-draft': (tester) => tester.tap(find.byTooltip('Удалить').first),
  'logging-android': (tester) => tester.tap(find.text('Туннель')),
  'obfuscation-prepared': (tester) async {
    final generate = find.text('Собрать новый набор...');
    await tester.ensureVisible(generate);
    await tester.tap(generate);
    await _probeSettle(tester);
    final use = find.text('Взять этот набор');
    await tester.ensureVisible(use);
    await tester.tap(use);
  },
  'server-move-other': (tester) => tester.tap(find.text('Другая машина')),
  'intro-protocols': (tester) => _probeTurn(tester, 2),
  'intro-machine': (tester) => _probeTurn(tester, 3),
  'setup-source-read': (tester) async {
    await tester.enterText(
      find.byType(AppTextField).first,
      'https://panel.example/sub/token',
    );
    await _probeSettle(tester);
  },
  'setup-source-more': (tester) async {
    final more = find.text('Другие способы');
    await tester.ensureVisible(more);
    await tester.tap(more);
  },
  'setup-credentials-filled': (tester) async {
    await _probeType(tester, 'Адрес', '203.0.113.10');
    await _probeType(tester, 'Пароль или приватный ключ', closedKey);
    final jump = find.text('Промежуточный хост');
    await tester.ensureVisible(jump);
    await tester.tap(jump);
  },
  'setup-credentials-host-key': (tester) async {
    await _probeType(tester, 'Адрес', _probeChangedKeyHost);
    await _probeType(tester, 'Пароль или приватный ключ', 'secret');
    final check = find.text('Проверить доступ');
    await tester.ensureVisible(check);
    await tester.tap(check);
    await _probeSettle(tester);
    final forget = find.text('Забыть прежний ключ');
    await tester.ensureVisible(forget);
  },
  'setup-protocols-added': (tester) => _probeAddProtocol(tester),
  'setup-settings': (tester) => _probeNext(tester),
  'setup-settings-alt': (tester) async {
    await _probeAddProtocol(tester);
    await _probeNext(tester);
  },
  'setup-settings-xray': (tester) async {
    await tester.tap(find.text('XRay'));
    await _probeSettle(tester);
    await _probeNext(tester);
  },
  'obfuscation-rollback': (tester) async {
    final row = find.text('Вернуть предыдущий набор');
    await tester.ensureVisible(row);
    await tester.tap(row);
  },
  'logging-lifetime': (tester) => tester.tap(find.textContaining('Ведутся до')),
  'backup-restore': (tester) async {
    final copy = find.text('Перед восстановлением с заменой');
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    for (var frame = 0; frame < 8; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('Заменить'));
  },
  'backup-select': (tester) async {
    final copy = find.text('Перед удалением «Oslo»');
    await tester.ensureVisible(copy);
    await tester.longPress(copy);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Перед сбросом настроек'));
  },
};

/// A system that gives up any combination asked for.
final class _ProbeHotkeys implements GlobalHotkeyChannel {
  @override
  bool get supported => true;

  @override
  Future<bool> register(Hotkey? hotkey) async => true;

  @override
  Stream<void> get pressed => const Stream<void>.empty();
}

final class _InstalledDpiEngine extends DpiEngineController {
  @override
  Future<DpiEngineStatus> build() async => const DpiEngineStatus(
    component: DpiComponent.installed,
    version: '1.0.7',
  );
}

/// A finished check where every kind of answer shows once.
final class _ProbeNetworkCheck extends NetworkCheckController {
  @override
  NetworkCheck? build() => NetworkCheck(
    startedAt: DateTime(2026, 11, 20, 9, 12),
    server: ServerCheck.answering,
    handshakeAge: const Duration(seconds: 42),
    exit: ExitCheck.throughServer,
    names: NamesCheck.resolve,
    amneziaDns: const AmneziaDnsCheck(
      AmneziaDnsOutcome.resolves,
      elapsed: Duration(milliseconds: 23),
    ),
    udp: UdpCheck.dropped,
    proxy: ProxyCheck.none,
    killSwitch: KillSwitchCheck.off,
    webRtc: WebRtcCheck.pastByRules,
    lists: [
      RuleListCheck(
        place: 1,
        name: 'Российские сайты',
        source: RuleSource(
          url: 'https://lists.example/ru.lst',
          direction: RuleDirection.bypass,
          updatedAt: DateTime(2026, 11, 20),
        ),
        stale: false,
      ),
      const RuleListCheck(
        place: 2,
        name: 'Реклама',
        source: RuleSource(
          url: 'https://lists.example/ads.lst',
          direction: RuleDirection.block,
        ),
        stale: true,
      ),
    ],
    route: const RouteAnswered(
      RouteReport(
        target: (name: 'online.bank.ru', address: null),
        addresses: ['198.51.100.7'],
        explanation: RouteExplanation(
          engine: RouteEngine.service,
          verdicts: [],
        ),
        findings: [
          RouteFinding(
            RouteVerdict(
              address: '198.51.100.7',
              direction: RouteDirection.bypass,
              reason: RouteReason.rule,
              ruleKind: RuleKind.zone,
              ruleValue: 'bank.ru',
            ),
          ),
        ],
      ),
    ),
  );
}

/// A finished measurement whose answers slow down under load.
final class _ProbeServerSpeed extends ServerSpeedController {
  @override
  ServerSpeedRun? build() => ServerSpeedRun(
    startedAt: DateTime(2026, 11, 20, 9, 12),
    result: ServerSpeed.measured(
      download: (bytes: 12500000, elapsed: const Duration(seconds: 1)),
      uploadRounds: const [
        (bytes: 512 * 1024, elapsed: Duration(milliseconds: 210)),
        (bytes: 1024 * 1024, elapsed: Duration(milliseconds: 380)),
        (bytes: 2 * 1024 * 1024, elapsed: Duration(milliseconds: 700)),
        (bytes: 4 * 1024 * 1024, elapsed: null),
      ],
      idle: const ResponseTimes(
        answered: [
          Duration(milliseconds: 41),
          Duration(milliseconds: 44),
          Duration(milliseconds: 39),
        ],
        asked: 3,
      ),
      downloading: const ResponseTimes(
        answered: [Duration(milliseconds: 180), Duration(milliseconds: 230)],
        asked: 3,
      ),
      uploading: const ResponseTimes(
        answered: [Duration(milliseconds: 95), Duration(milliseconds: 120)],
        asked: 2,
      ),
    ),
  );
}

/// Three programs counted, or a phone that has not given usage access.
final class _ProbeTraffic implements AppTrafficSource {
  _ProbeTraffic({required this.locked});

  final bool locked;

  @override
  Duration get period => const Duration(hours: 1);

  @override
  Future<bool> needsAccess() async => locked;

  @override
  Future<bool> requestAccess() async => false;

  @override
  Future<AppTrafficReading> read() async => AppTrafficReading(
    since: DateTime(2026, 11, 20),
    counts: [
      for (final (name, received, sent) in [
        ('browser.exe', 734003200, 41943040),
        ('chat.exe', 15728640, 3145728),
        ('updater.exe', 2097152, 65536),
      ])
        AppTrafficCount(
          owner: ProgramOwner(path: 'C:\\Apps\\$name', name: name),
          received: received,
          sent: sent,
        ),
    ],
  );
}

/// A session up on two links, as a phone moving between networks has it.
final class _UpConnection extends ConnectionStateController {
  @override
  ConnectionStatus build() => ConnectionStatus.connected;
}

final class _UpStatistics extends TunnelStatisticsController {
  @override
  TunnelStatistics build() => const TunnelStatistics(
    receivedBytes: 1,
    sentBytes: 1,
    channels: 2,
    secondChannel: SecondChannelState.using,
    secondChannelSentBytes: 3 << 20,
    secondChannelHeld: Duration(minutes: 4, seconds: 12),
    interfaceMtu: 1280,
    soleInterfaceMtu: 1420,
  );
}

void main() {
  late ProviderContainer container;
  late FakeTunnelChannel channel;

  setUpAll(loadDesignFonts);

  setUp(() async {
    WidgetsApp.debugAllowBannerOverride = false;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestStores(localCopies: InMemorySecureStore()).overrides,
        ...TestService(channel: channel).overrides,
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(
          ({required hostName, required credentials, checkHostKey}) async =>
              hostName == _probeChangedKeyHost
              ? throw const SshFailure(SshFailureReason.hostKeyRejected)
              : _probeSsh,
        ),
      ],
    );
    for (final MapEntry(key: name, value: host) in _servers.entries) {
      await container
          .read(serversControllerProvider.notifier)
          .add(
            decodeServer(
              id: name.toLowerCase(),
              json: amneziaServerJson(name: name, host: host),
            ),
          );
    }
  });

  tearDown(() async {
    WidgetsApp.debugAllowBannerOverride = true;
    container.dispose();
    await channel.dispose();
  });

  Future<void> rest(WidgetTester tester) async {
    for (var round = 0; round < 3; round++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      for (var frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
  }

  for (final MapEntry(key: name, value: route) in _screens.entries) {
    if (_only.isNotEmpty && !_only.split(',').contains(name)) continue;
    testWidgets(name, (tester) async {
      final light = designTheme == 'light' || designTheme == 'glass-light';
      await container
          .read(themeModeControllerProvider.notifier)
          .select(light ? ThemeMode.light : ThemeMode.dark);
      if (designTheme.startsWith('glass')) {
        await container
            .read(
              themeSlotControllerProvider(
                light ? Brightness.light : Brightness.dark,
              ).notifier,
            )
            .select(
              (light ? BuiltInTheme.glassLight : BuiltInTheme.glassBlack).name,
            );
      }
      tester.platformDispatcher.localeTestValue = const Locale('ru');
      tester.platformDispatcher.localesTestValue = const [Locale('ru')];
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = _size * 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      final scope = switch (_scoped[name]) {
        final overrides? => ProviderContainer(
          parent: container,
          overrides: overrides,
        ),
        null => container,
      };
      await tester.pumpWidget(
        UncontrolledProviderScope(container: scope, child: const VerqisApp()),
      );
      await rest(tester);
      final prepare = _prepare[name];
      if (prepare != null) {
        var prepared = false;
        unawaited(prepare(container).whenComplete(() => prepared = true));
        for (var round = 0; !prepared && round < 200; round++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(prepared, isTrue, reason: 'what $name needs did not settle');
      }
      container.read(routerProvider).go(route, extra: _extras[name]?.call());
      await rest(tester);
      if (_opened[name] case final open?) {
        await open(tester);
        await rest(tester);
      }
      await expectLater(
        find.byType(VerqisApp),
        matchesGoldenFile('../build/design/$_set/$name.png'),
      );
      // Inside the test, or the scope's disposal timers outlive the check.
      await tester.pumpWidget(const SizedBox.shrink());
      if (scope != container) scope.dispose();
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
