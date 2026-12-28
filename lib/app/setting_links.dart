import 'routes.dart';

const String settingParameter = 'setting';

/// The id is persisted and extends its parent's id by one segment.
enum SettingLink {
  appearance.screen('appearance', AppRoutes.appearance),
  appearanceTheme.item('appearance.theme', parent: appearance),
  appearanceThemes.item('appearance.themes', parent: appearance),
  appearancePresets.item('appearance.presets', parent: appearance),
  appearanceAccent.item('appearance.accent', parent: appearance),
  appearanceFont.item('appearance.font', parent: appearance),
  appearanceWallpaper.item('appearance.wallpaper', parent: appearance),
  appearanceAppIcon.item('appearance.appIcon', parent: appearance),
  appearanceHomeWidget.item('appearance.homeWidget', parent: appearance),
  appearanceConnectButton.item('appearance.connectButton', parent: appearance),
  appearanceHomeFeatures.item('appearance.homeFeatures', parent: appearance),
  appearanceNavigation.item('appearance.navigation', parent: appearance),
  appearanceInterfaceScale.item(
    'appearance.interfaceScale',
    parent: appearance,
  ),
  appearanceWindowButtons.item('appearance.windowButtons', parent: appearance),
  appearanceServerList.screen(
    'appearance.serverList',
    AppRoutes.serverListLook,
    parent: appearance,
  ),
  appearanceServerListSkin.item(
    'appearance.serverList.skin',
    parent: appearanceServerList,
  ),
  appearanceServerListPing.item(
    'appearance.serverList.ping',
    parent: appearanceServerList,
  ),
  appearanceServerListUsage.item(
    'appearance.serverList.usage',
    parent: appearanceServerList,
  ),
  appearanceServerListActive.item(
    'appearance.serverList.active',
    parent: appearanceServerList,
  ),
  appearanceHomeList.screen(
    'appearance.homeList',
    AppRoutes.homeListLook,
    parent: appearance,
  ),
  appearanceHomeListSkin.item(
    'appearance.homeList.skin',
    parent: appearanceHomeList,
  ),
  appearanceHomeListPing.item(
    'appearance.homeList.ping',
    parent: appearanceHomeList,
  ),
  appearanceHomeListRows.item(
    'appearance.homeList.rows',
    parent: appearanceHomeList,
  ),
  appearanceAppMonitor.screen(
    'appearance.appMonitor',
    AppRoutes.appMonitorLook,
    parent: appearance,
  ),
  appearanceAppMonitorSkin.item(
    'appearance.appMonitor.skin',
    parent: appearanceAppMonitor,
  ),
  appearanceModals.screen(
    'appearance.modals',
    AppRoutes.modalLook,
    parent: appearance,
  ),
  appearanceModalsSkin.item('appearance.modals.skin', parent: appearanceModals),
  appearanceGlass.screen(
    'appearance.glass',
    AppRoutes.glassLook,
    parent: appearance,
  ),
  appearancePanel.screen(
    'appearance.panel',
    AppRoutes.panelLook,
    parent: appearance,
  ),
  appearancePanelFrame.item('appearance.panel.frame', parent: appearancePanel),
  appearancePanelLabels.item(
    'appearance.panel.labels',
    parent: appearancePanel,
  ),
  appearancePanelListWidth.item(
    'appearance.panel.listWidth',
    parent: appearancePanel,
  ),
  appearanceSettingsTiles.screen(
    'appearance.settingsTiles',
    AppRoutes.settingsTilesLook,
    parent: appearance,
  ),
  appearanceSwitches.screen(
    'appearance.switches',
    AppRoutes.switchLook,
    parent: appearance,
  ),
  appearanceSwitchesSkin.item(
    'appearance.switches.skin',
    parent: appearanceSwitches,
  ),
  appearanceFields.item('appearance.fields', parent: appearance),
  appearanceModalsCommon.item(
    'appearance.modals.common',
    parent: appearanceModals,
  ),

  application.screen('application', AppRoutes.application),
  applicationAutostart.item('application.autostart', parent: application),
  applicationStartMinimized.item(
    'application.startMinimized',
    parent: application,
  ),
  applicationCloseToTray.item('application.closeToTray', parent: application),
  applicationLegacyRenderer.item(
    'application.legacyRenderer',
    parent: application,
  ),
  applicationAutoConnect.item('application.autoConnect', parent: application),
  applicationBackgroundWork.item(
    'application.backgroundWork',
    parent: application,
  ),
  applicationNotification.screen(
    'application.notification',
    AppRoutes.tunnelNotification,
    parent: application,
  ),
  applicationNotificationQuiet.item(
    'application.notification.quiet',
    parent: applicationNotification,
  ),
  applicationNotificationLiveUpdate.item(
    'application.notification.liveUpdate',
    parent: applicationNotification,
  ),
  applicationNotificationSpeed.item(
    'application.notification.speed',
    parent: applicationNotification,
  ),
  applicationNotificationPing.item(
    'application.notification.ping',
    parent: applicationNotification,
  ),
  applicationNotificationSessionTime.item(
    'application.notification.sessionTime',
    parent: applicationNotification,
  ),
  applicationNotificationServerName.item(
    'application.notification.serverName',
    parent: applicationNotification,
  ),
  applicationNotificationProtocol.item(
    'application.notification.protocol',
    parent: applicationNotification,
  ),
  applicationNotificationReconnect.item(
    'application.notification.reconnect',
    parent: applicationNotification,
  ),
  applicationNotificationNextServer.item(
    'application.notification.nextServer',
    parent: applicationNotification,
  ),
  applicationHaptics.item('application.haptics', parent: application),
  applicationLinkActions.item('application.linkActions', parent: application),
  applicationShortcut.item('application.shortcut', parent: application),
  applicationSshAsOpenSsh.item('application.sshAsOpenSsh', parent: application),
  applicationSubscriptionReminders.item(
    'application.subscriptionReminders',
    parent: application,
  ),
  applicationProfiles.item('application.profiles', parent: application),
  applicationExternalControl.screen(
    'application.externalControl',
    AppRoutes.externalControl,
    parent: application,
  ),
  applicationExternalControlEnable.item(
    'application.externalControl.enable',
    parent: applicationExternalControl,
  ),
  applicationMcp.screen('application.mcp', AppRoutes.mcp, parent: application),
  applicationMcpEnable.item('application.mcp.enable', parent: applicationMcp),
  applicationHotkeys.screen(
    'application.hotkeys',
    AppRoutes.hotkeys,
    parent: application,
  ),
  applicationHotkeysGlobal.item(
    'application.hotkeys.global',
    parent: applicationHotkeys,
  ),
  applicationLanguage.item('application.language', parent: application),
  applicationReset.item('application.reset', parent: application),

  connection.screen('connection', AppRoutes.connection),
  connectionReconnect.item('connection.reconnect', parent: connection),
  connectionWaitForNetwork.item(
    'connection.waitForNetwork',
    parent: connection,
  ),
  connectionFallback.item('connection.fallback', parent: connection),
  connectionFreezeProbe.item('connection.freezeProbe', parent: connection),
  connectionLocalNetwork.item('connection.localNetwork', parent: connection),
  connectionDualPath.item('connection.dualPath', parent: connection),
  connectionIpv6.item('connection.ipv6', parent: connection),
  connectionMtu.item('connection.mtu', parent: connection),

  dns.screen('dns', AppRoutes.dns),
  dnsSystem.item('dns.system', parent: dns),
  dnsAmneziaDns.item('dns.amneziaDns', parent: dns),
  dnsInUse.item('dns.inUse', parent: dns),
  dnsResolvers.item('dns.resolvers', parent: dns),
  dnsTransport.item('dns.transport', parent: dns),
  dnsTunnelOnly.item('dns.tunnelOnly', parent: dns),
  dnsLocalResolver.item('dns.localResolver', parent: dns),
  dnsResolverRules.item('dns.resolverRules', parent: dns),
  dnsRecords.item('dns.records', parent: dns),

  splitTunneling.screen('splitTunneling', AppRoutes.splitTunneling),
  splitTunnelingEnabled.item('splitTunneling.enabled', parent: splitTunneling),
  splitTunnelingDefault.item('splitTunneling.default', parent: splitTunneling),
  splitTunnelingStrategy.item(
    'splitTunneling.strategy',
    parent: splitTunneling,
  ),
  splitTunnelingStunInTunnel.item(
    'splitTunneling.stunInTunnel',
    parent: splitTunneling,
  ),
  splitTunnelingStalled.item('splitTunneling.stalled', parent: splitTunneling),

  splitTunnelingSites.screen(
    'splitTunneling.sites',
    AppRoutes.siteSplitTunneling,
    parent: splitTunneling,
  ),
  splitTunnelingApps.screen(
    'splitTunneling.apps',
    AppRoutes.appSplitTunneling,
    parent: splitTunneling,
  ),
  splitTunnelingAppsEnabled.item(
    'splitTunneling.apps.enabled',
    parent: splitTunnelingApps,
  ),
  splitTunnelingAppsStrict.item(
    'splitTunneling.apps.strict',
    parent: splitTunnelingApps,
  ),
  splitTunnelingBlockedApps.screen(
    'splitTunneling.blockedApps',
    AppRoutes.appBlock,
    parent: splitTunneling,
  ),
  splitTunnelingSelectors.screen(
    'splitTunneling.selectors',
    AppRoutes.selectors,
    parent: splitTunneling,
  ),
  splitTunnelingBlockedAppsNew.item(
    'splitTunneling.blockedApps.new',
    parent: splitTunnelingBlockedApps,
  ),
  splitTunnelingBlockedAppsNotify.item(
    'splitTunneling.blockedApps.notify',
    parent: splitTunnelingBlockedApps,
  ),

  splitTunnelingGeoCountries.screen(
    'splitTunneling.sites.countries',
    AppRoutes.geoCountries,
    parent: splitTunnelingSites,
  ),
  splitTunnelingControlNames.screen(
    'splitTunneling.sites.names',
    AppRoutes.controlNames,
    parent: splitTunnelingSites,
  ),
  splitTunnelingSitesFlows.item(
    'splitTunneling.sites.flows',
    parent: splitTunnelingSites,
  ),

  dpiBypass.screen('dpiBypass', AppRoutes.dpiBypass),
  dpiBypassEnabled.item('dpiBypass.enabled', parent: dpiBypass),
  dpiBypassEverything.item('dpiBypass.everything', parent: dpiBypass),
  dpiBypassServices.item('dpiBypass.services', parent: dpiBypass),
  dpiBypassTelegram.item('dpiBypass.telegram', parent: dpiBypass),
  dpiBypassAuto.item('dpiBypass.auto', parent: dpiBypass),
  dpiBypassProbe.item('dpiBypass.probe', parent: dpiBypass),
  dpiBypassNames.screen(
    'dpiBypass.names',
    AppRoutes.dpiNames,
    parent: dpiBypass,
  ),
  dpiBypassManual.screen(
    'dpiBypass.manual',
    AppRoutes.dpiManual,
    parent: dpiBypass,
  ),
  dpiBypassTls.item('dpiBypass.manual.tls', parent: dpiBypassManual),
  dpiBypassTlsSplit.item('dpiBypass.manual.tls.split', parent: dpiBypassTls),
  dpiBypassTlsRecords.item(
    'dpiBypass.manual.tls.records',
    parent: dpiBypassTls,
  ),
  dpiBypassTlsDisorder.item(
    'dpiBypass.manual.tls.disorder',
    parent: dpiBypassTls,
  ),
  dpiBypassTlsOutOfBand.item(
    'dpiBypass.manual.tls.outOfBand',
    parent: dpiBypassTls,
  ),
  dpiBypassTlsFake.item('dpiBypass.manual.tls.fake', parent: dpiBypassTls),
  dpiBypassDatagram.item('dpiBypass.manual.datagram', parent: dpiBypassManual),
  dpiBypassDatagramFake.item(
    'dpiBypass.manual.datagram.fake',
    parent: dpiBypassDatagram,
  ),
  dpiBypassMaxSegment.item(
    'dpiBypass.manual.maxSegment',
    parent: dpiBypassManual,
  ),
  dpiBypassExpert.item('dpiBypass.manual.expert', parent: dpiBypassManual),

  killSwitch.screen('killSwitch', AppRoutes.killSwitch),
  killSwitchInvisible.item('killSwitch.invisible', parent: killSwitch),
  killSwitchDnsExceptions.item('killSwitch.dnsExceptions', parent: killSwitch),

  trustedNetworks.screen('trustedNetworks', AppRoutes.trustedNetworks),
  trustedNetworksCurrent.item(
    'trustedNetworks.current',
    parent: trustedNetworks,
  ),
  trustedNetworksSaved.item('trustedNetworks.saved', parent: trustedNetworks),
  trustedNetworksNames.screen(
    'trustedNetworks.names',
    AppRoutes.networkNames,
    parent: trustedNetworks,
  ),

  proxy.screen('proxy', AppRoutes.proxy),
  ports.screen('ports', AppRoutes.ports),

  privacy.screen('privacy', AppRoutes.privacy),
  privacyMode.item('privacy.mode', parent: privacy),
  privacyLockScreenNotification.item(
    'privacy.lockScreenNotification',
    parent: privacy,
  ),
  privacySecureScreen.item('privacy.secureScreen', parent: privacy),
  privacyProtection.item('privacy.protection', parent: privacy),
  privacyLocationOverride.item('privacy.locationOverride', parent: privacy),

  diagnostics.screen('diagnostics', AppRoutes.diagnostics),
  diagnosticsLogging.item('diagnostics.logging', parent: diagnostics),
  diagnosticsLoggingLifetime.item(
    'diagnostics.loggingLifetime',
    parent: diagnostics,
  ),
  diagnosticsLoggingSizeLimit.item(
    'diagnostics.loggingSizeLimit',
    parent: diagnostics,
  ),
  diagnosticsLogs.screen(
    'diagnostics.logs',
    AppRoutes.logging,
    parent: diagnostics,
  ),

  backup.screen('backup', AppRoutes.backup),
  backupExport.item('backup.export', parent: backup),
  backupRestore.item('backup.restore', parent: backup),
  backupLocalCopies.item('backup.localCopies', parent: backup),
  backupWebDav.screen('backup.webdav', AppRoutes.webDav, parent: backup),

  share.screen('share', AppRoutes.share),

  about.screen('about', AppRoutes.about),
  aboutVersion.item('about.version', parent: about),
  aboutUpdates.item('about.updates', parent: about),
  aboutIntro.screen('about.intro', AppRoutes.intro, parent: about),
  aboutReleaseNotes.item('about.releaseNotes', parent: about),
  aboutLicences.screen('about.licences', AppRoutes.licences, parent: about);

  const SettingLink.screen(this.id, String this._route, {this.parent});

  const SettingLink.item(this.id, {required SettingLink this.parent})
    : _route = null;

  final String id;
  final String? _route;

  /// Null for the screens listed in Settings itself.
  final SettingLink? parent;

  bool get isScreen => _route != null;

  String get route => _route ?? parent?.route ?? AppRoutes.settings;

  String get location => isScreen
      ? route
      : Uri(
          path: route,
          queryParameters: <String, String>{settingParameter: id},
        ).toString();

  static final Map<String, SettingLink> _byId = <String, SettingLink>{
    for (final link in values) link.id: link,
  };

  static SettingLink? byId(String id) => _byId[id];
}
