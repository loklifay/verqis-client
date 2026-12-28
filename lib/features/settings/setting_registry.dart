import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/misc.dart';

import '../ports/port_mapper_providers.dart';
import '../../app/desktop/desktop_shell.dart';
import '../../app/setting_links.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/tunnel/tunnel_channel_provider.dart';
import '../../domain/settings/app_hotkey.dart';
import '../../domain/settings/connect_button_skin.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../networks/trusted_networks_providers.dart';
import '../traffic/traffic_providers.dart';
import '../protection/protection_providers.dart';
import 'hotkeys_screen.dart';
import 'mcp_providers.dart';
import 'background_work_providers.dart';
import 'connect_button_look.dart';
import 'privacy_providers.dart';
import 'proxy_providers.dart';
import 'settings_providers.dart';
import 'update_providers.dart';

/// `ref.watch` inside a build, `ref.read` everywhere else.
typedef ProviderReader = T Function<T>(ProviderListenable<T> provider);

typedef SettingLabels = ({String title, String? description});

/// The first screen's groups: every screen listed in Settings is in one.
enum SettingGroup {
  tunnel([
    SettingLink.connection,
    SettingLink.dns,
    SettingLink.splitTunneling,
    SettingLink.dpiBypass,
    SettingLink.killSwitch,
    SettingLink.trustedNetworks,
    SettingLink.proxy,
    SettingLink.ports,
  ]),
  application([
    SettingLink.appearance,
    SettingLink.application,
    SettingLink.privacy,
  ]),
  data([
    SettingLink.backup,
    SettingLink.share,
    SettingLink.diagnostics,
    SettingLink.about,
  ]);

  const SettingGroup(this.links);

  final List<SettingLink> links;
}

extension SettingLinkLabels on SettingLink {
  SettingLabels labels(AppLocalizations l10n) => switch (this) {
    SettingLink.appearance => (
      title: l10n.screenAppearance,
      description: l10n.settingsAppearanceSubtitle,
    ),
    SettingLink.appearanceTheme => (
      title: l10n.appearanceTheme,
      description: null,
    ),
    SettingLink.appearanceThemes => (
      title: l10n.appearanceThemes,
      description: l10n.appearanceThemesMessage,
    ),
    SettingLink.appearancePresets => (
      title: l10n.appearancePresets,
      description: null,
    ),
    SettingLink.appearanceAccent => (
      title: l10n.appearanceAccent,
      description: null,
    ),
    SettingLink.appearanceFont => (
      title: l10n.appearanceFont,
      description: null,
    ),
    SettingLink.appearanceWallpaper => (
      title: l10n.appearanceWallpaper,
      description: l10n.appearanceWallpaperMessage,
    ),
    SettingLink.appearanceAppIcon => (
      title: l10n.appearanceAppIcon,
      description: null,
    ),
    SettingLink.appearanceHomeWidget => (
      title: l10n.appearanceHomeWidget,
      description: l10n.appearanceWidgetTransparency,
    ),
    SettingLink.appearanceNavigation => (
      title: l10n.appearanceNavigation,
      description: l10n.appearanceNavigationMessage,
    ),
    SettingLink.appearanceConnectButton => (
      title: l10n.appearanceConnectButton,
      description: [
        for (final skin in ConnectButtonSkin.values)
          connectButtonSkinName(skin, l10n),
        l10n.appearanceConnectButtonPicture,
      ].join(' · '),
    ),
    SettingLink.appearanceHomeFeatures => (
      title: l10n.appearanceHomeFeaturesShow,
      description: l10n.appearanceHomeFeaturesMessage,
    ),
    SettingLink.appearanceInterfaceScale => (
      title: l10n.appearanceInterfaceScale,
      description: l10n.appearanceInterfaceScaleMessage,
    ),
    SettingLink.appearanceWindowButtons => (
      title: l10n.appearanceWindowButtons,
      description: null,
    ),
    SettingLink.appearanceServerList => (
      title: l10n.serverListSettings,
      description: l10n.serverListSettingsMessage,
    ),
    SettingLink.appearanceServerListSkin => (
      title: l10n.serverListSkin,
      description: null,
    ),
    SettingLink.appearanceServerListPing => (
      title: l10n.serverListPing,
      description: l10n.serverListPingMixed,
    ),
    SettingLink.appearanceServerListUsage => (
      title: l10n.serverListUsageBar,
      description: null,
    ),
    SettingLink.appearanceServerListActive => (
      title: l10n.serverListActiveCard,
      description: l10n.serverListJump,
    ),
    SettingLink.appearanceHomeList => (
      title: l10n.homeListSettings,
      description: l10n.homeListSettingsMessage,
    ),
    SettingLink.appearanceHomeListSkin => (
      title: l10n.serverListSkin,
      description: l10n.homeListSettings,
    ),
    SettingLink.appearanceHomeListPing => (
      title: l10n.serverListPing,
      description: l10n.homeListSettings,
    ),
    SettingLink.appearanceHomeListRows => (
      title: l10n.serverListRows,
      description: l10n.homeListSettings,
    ),
    SettingLink.appearanceSwitches => (
      title: l10n.appearanceSwitches,
      description: l10n.switchLookSettingsMessage,
    ),
    SettingLink.appearanceSwitchesSkin => (
      title: l10n.serverListSkin,
      description: l10n.appearanceSwitches,
    ),
    SettingLink.appearanceFields => (
      title: l10n.appearanceFields,
      description: [
        l10n.fieldStyleClassic,
        l10n.fieldStyleWell,
        l10n.fieldStylePlate,
        l10n.fieldStyleRow,
      ].join(' · '),
    ),
    SettingLink.appearanceAppMonitor => (
      title: l10n.appMonitorTitle,
      description: l10n.appMonitorLookSettingsMessage,
    ),
    SettingLink.appearanceAppMonitorSkin => (
      title: l10n.serverListSkin,
      description: l10n.appMonitorTitle,
    ),
    SettingLink.appearanceModals => (
      title: l10n.modalLookSettings,
      description: l10n.modalLookSettingsMessage,
    ),
    SettingLink.appearanceModalsSkin => (
      title: l10n.serverListSkin,
      description: l10n.modalLookSettings,
    ),
    SettingLink.appearanceGlass => (
      title: l10n.appearanceThemeGlass,
      description: l10n.glassLookSettingsMessage,
    ),
    SettingLink.appearancePanel => (
      title: l10n.panelLookSettings,
      description: l10n.panelLookSettingsMessage,
    ),
    SettingLink.appearancePanelFrame => (
      title: l10n.panelLookFrame,
      description: l10n.panelLookSettings,
    ),
    SettingLink.appearancePanelLabels => (
      title: l10n.panelLookLabels,
      description: l10n.panelLookLabelsMessage,
    ),
    SettingLink.appearancePanelListWidth => (
      title: l10n.paneListWidth,
      description: l10n.paneListWidthMessage,
    ),
    SettingLink.appearanceSettingsTiles => (
      title: l10n.settingsTilesLook,
      description: null,
    ),
    SettingLink.appearanceModalsCommon => (
      title: l10n.modalToneOnTop,
      description: l10n.modalLookCommon,
    ),
    SettingLink.application => (
      title: l10n.screenApplication,
      description: l10n.settingsApplicationSubtitle,
    ),
    SettingLink.applicationAutostart => (
      title: l10n.settingsApplicationAutostart,
      description: null,
    ),
    SettingLink.applicationStartMinimized => (
      title: l10n.settingsApplicationStartMinimized,
      description: null,
    ),
    SettingLink.applicationCloseToTray => (
      title: l10n.settingsApplicationCloseToTray,
      description: null,
    ),
    SettingLink.applicationLegacyRenderer => (
      title: l10n.settingsApplicationLegacyRenderer,
      description: l10n.settingsApplicationLegacyRendererMessage,
    ),
    SettingLink.applicationAutoConnect => (
      title: l10n.settingsApplicationAutoConnect,
      description: l10n.settingsApplicationAutoConnectMessage,
    ),
    SettingLink.applicationBackgroundWork => (
      title: l10n.settingsApplicationBackgroundWork,
      description: null,
    ),
    SettingLink.applicationNotification => (
      title: l10n.screenTunnelNotification,
      description: null,
    ),
    SettingLink.applicationNotificationQuiet => (
      title: l10n.settingsApplicationQuietNotification,
      description: l10n.settingsApplicationQuietNotificationMessage,
    ),
    SettingLink.applicationNotificationLiveUpdate => (
      title: l10n.notificationLiveUpdate,
      description: l10n.notificationLiveUpdateMessage,
    ),
    SettingLink.applicationNotificationSpeed => (
      title: l10n.notificationSpeed,
      description: null,
    ),
    SettingLink.applicationNotificationPing => (
      title: l10n.notificationPing,
      description: l10n.notificationPingMessage,
    ),
    SettingLink.applicationNotificationSessionTime => (
      title: l10n.notificationSessionTime,
      description: null,
    ),
    SettingLink.applicationNotificationServerName => (
      title: l10n.notificationServerName,
      description: null,
    ),
    SettingLink.applicationNotificationProtocol => (
      title: l10n.notificationProtocol,
      description: null,
    ),
    SettingLink.applicationNotificationReconnect => (
      title: l10n.notificationReconnect,
      description: null,
    ),
    SettingLink.applicationNotificationNextServer => (
      title: l10n.notificationNextServer,
      description: l10n.notificationNextServerMessage,
    ),
    SettingLink.applicationHaptics => (
      title: l10n.settingsApplicationHaptics,
      description: null,
    ),
    SettingLink.applicationLinkActions => (
      title: l10n.settingsApplicationLinkActions,
      description: l10n.settingsApplicationLinkActionsMessage,
    ),
    SettingLink.applicationShortcut => (
      title: l10n.linkShortcutPin,
      description: l10n.linkShortcutMessage,
    ),
    SettingLink.applicationSshAsOpenSsh => (
      title: l10n.settingsApplicationSshAsOpenSsh,
      description: l10n.settingsApplicationSshAsOpenSshMessage,
    ),
    SettingLink.applicationSubscriptionReminders => (
      title: l10n.settingsApplicationSubscriptionReminders,
      description: l10n.settingsApplicationSubscriptionRemindersMessage,
    ),
    SettingLink.applicationProfiles => (
      title: l10n.settingsApplicationProfiles,
      description: l10n.settingsApplicationProfilesMessage,
    ),
    SettingLink.applicationExternalControl => (
      title: l10n.screenExternalControl,
      description: l10n.externalControlMessage,
    ),
    SettingLink.applicationExternalControlEnable => (
      title: l10n.externalControlEnable,
      description: null,
    ),
    SettingLink.applicationMcp => (
      title: l10n.screenMcp,
      description: l10n.settingsMcpSubtitle,
    ),
    SettingLink.applicationMcpEnable => (
      title: l10n.mcpEnable,
      description: l10n.mcpEnableMessage,
    ),
    SettingLink.applicationHotkeys => (
      title: l10n.screenHotkeys,
      description: l10n.settingsApplicationHotkeysMessage,
    ),
    SettingLink.applicationHotkeysGlobal => (
      title: hotkeyActionLabel(l10n, globalHotkeyAction),
      description: l10n.hotkeysGlobalMessage,
    ),
    SettingLink.applicationLanguage => (
      title: l10n.settingsApplicationLanguage,
      description: null,
    ),
    SettingLink.applicationReset => (
      title: l10n.settingsApplicationReset,
      description: l10n.settingsApplicationResetSubtitle,
    ),
    SettingLink.connection => (
      title: l10n.screenConnection,
      description: l10n.settingsConnectionSubtitle,
    ),
    SettingLink.connectionReconnect => (
      title: l10n.connectionReconnectTitle,
      description: l10n.connectionReconnectMessage,
    ),
    SettingLink.connectionWaitForNetwork => (
      title: l10n.connectionWaitForNetworkTitle,
      description: l10n.connectionWaitForNetworkMessage,
    ),
    SettingLink.connectionFallback => (
      title: l10n.connectionFallbackTitle,
      description: l10n.connectionFallbackMessage,
    ),
    SettingLink.connectionFreezeProbe => (
      title: l10n.connectionFreezeProbeTitle,
      description: l10n.connectionFreezeProbeHint,
    ),
    SettingLink.connectionLocalNetwork => (
      title: l10n.connectionLocalNetworkTitle,
      description: l10n.connectionLocalNetworkMessage,
    ),
    SettingLink.connectionDualPath => (
      title: l10n.connectionDualPathTitle,
      description: null,
    ),
    SettingLink.connectionIpv6 => (
      title: l10n.connectionIpv6Title,
      description: l10n.connectionIpv6Message,
    ),
    SettingLink.connectionMtu => (
      title: l10n.connectionMtuTitle,
      description: l10n.connectionMtuMessage,
    ),
    SettingLink.dns => (
      title: l10n.screenDns,
      description: l10n.settingsDnsSubtitle,
    ),
    SettingLink.dnsAmneziaDns => (
      title: l10n.dnsUseOwn,
      description: l10n.dnsUseOwnMessage,
    ),
    SettingLink.dnsInUse => (title: l10n.dnsInUseTitle, description: null),
    SettingLink.dnsResolvers => (
      title: l10n.dnsResolversTitle,
      description: l10n.dnsResolversMessage,
    ),
    SettingLink.dnsTransport => (
      title: l10n.dnsTransportTitle,
      description: null,
    ),
    SettingLink.dnsTunnelOnly => (
      title: l10n.dnsTunnelOnly,
      description: l10n.dnsTunnelOnlyMessage,
    ),
    SettingLink.dnsLocalResolver => (
      title: l10n.dnsLocalResolver,
      description: l10n.dnsLocalResolverMessage,
    ),
    SettingLink.dnsSystem => (
      title: l10n.dnsSystemTitle,
      description: l10n.dnsSystemMessage,
    ),
    SettingLink.dnsResolverRules => (
      title: l10n.dnsResolverRulesTitle,
      description: l10n.dnsResolverRulesMessage,
    ),
    SettingLink.dnsRecords => (
      title: l10n.dnsRecordsTitle,
      description: l10n.dnsRecordsMessage,
    ),
    SettingLink.splitTunneling => (
      title: l10n.screenSplitTunneling,
      description: l10n.settingsSplitTunnelingSubtitle,
    ),
    SettingLink.splitTunnelingEnabled => (
      title: l10n.splitEnabled,
      description: null,
    ),
    SettingLink.splitTunnelingDefault => (
      title: l10n.splitDefault,
      description: null,
    ),
    SettingLink.splitTunnelingStrategy => (
      title: l10n.splitStrategy,
      description: null,
    ),
    SettingLink.splitTunnelingStunInTunnel => (
      title: l10n.splitStunInTunnel,
      description: l10n.splitStunInTunnelMessage,
    ),
    SettingLink.splitTunnelingStalled => (
      title: l10n.splitStalled,
      description: l10n.splitStalledMessage,
    ),
    SettingLink.splitTunnelingSites => (
      title: l10n.screenSiteSplit,
      description: null,
    ),
    SettingLink.splitTunnelingApps => (
      title: l10n.screenAppSplit,
      description: null,
    ),
    SettingLink.splitTunnelingAppsEnabled => (
      title: l10n.appSplitEnabled,
      description: null,
    ),
    SettingLink.splitTunnelingAppsStrict => (
      title: l10n.appSplitStrict,
      description: l10n.appSplitStrictMessage,
    ),
    SettingLink.splitTunnelingBlockedApps => (
      title: l10n.screenAppBlock,
      description: l10n.appBlockMessage,
    ),
    SettingLink.splitTunnelingSelectors => (
      title: l10n.screenSelectors,
      description: l10n.selectorsEmptyMessage,
    ),
    SettingLink.splitTunnelingBlockedAppsNew => (
      title: l10n.appBlockNewApps,
      description: l10n.appBlockNewAppsMessage,
    ),
    SettingLink.splitTunnelingBlockedAppsNotify => (
      title: l10n.appBlockNotify,
      description: l10n.appBlockNotifyMessage,
    ),
    SettingLink.splitTunnelingControlNames => (
      title: l10n.screenControlNames,
      description: l10n.controlNamesMessage,
    ),
    SettingLink.splitTunnelingSitesFlows => (
      title: l10n.splitFlowConditions,
      description: l10n.splitFlowConditionsNote,
    ),
    SettingLink.splitTunnelingGeoCountries => (
      title: l10n.screenGeoCountries,
      description: l10n.geoCountriesMessage,
    ),
    SettingLink.dpiBypass => (
      title: l10n.commonAlphaOf(l10n.screenDpiBypass),
      description: l10n.settingsDpiBypassSubtitle,
    ),
    SettingLink.dpiBypassEnabled => (
      title: l10n.dpiBypassEnabled,
      description: null,
    ),
    SettingLink.dpiBypassEverything => (
      title: l10n.dpiBypassEverything,
      description: l10n.dpiBypassEverythingNote,
    ),
    SettingLink.dpiBypassServices => (
      title: l10n.dpiServicesTitle,
      description: null,
    ),
    SettingLink.dpiBypassTelegram => (
      title: l10n.dpiServiceTelegram,
      description: l10n.dpiServiceTelegramNote,
    ),
    SettingLink.dpiBypassAuto => (
      title: l10n.dpiAutoTitle,
      description: l10n.dpiAutoNote,
    ),
    SettingLink.dpiBypassMaxSegment => (
      title: l10n.dpiFieldMaxSegment,
      description: null,
    ),
    SettingLink.dpiBypassTls => (
      title: l10n.dpiSectionTls,
      description: l10n.dpiSectionTlsNote,
    ),
    SettingLink.dpiBypassTlsSplit => (
      title: l10n.dpiFieldSplit,
      description: l10n.dpiFieldSplitHelper,
    ),
    SettingLink.dpiBypassTlsRecords => (
      title: l10n.dpiFieldRecords,
      description: null,
    ),
    SettingLink.dpiBypassTlsDisorder => (
      title: l10n.dpiFieldDisorder,
      description: l10n.dpiFieldDisorderNote,
    ),
    SettingLink.dpiBypassTlsOutOfBand => (
      title: l10n.dpiFieldOutOfBand,
      description: l10n.dpiFieldOutOfBandNote,
    ),
    SettingLink.dpiBypassTlsFake => (
      title: l10n.dpiFieldStreamFake,
      description: l10n.dpiFieldStreamFakeNote,
    ),
    SettingLink.dpiBypassDatagram => (
      title: l10n.dpiSectionDatagram,
      description: l10n.dpiSectionDatagramNote,
    ),
    SettingLink.dpiBypassDatagramFake => (
      title: l10n.dpiFieldFake,
      description: l10n.dpiFieldFakeNote,
    ),
    SettingLink.dpiBypassProbe => (
      title: l10n.dpiProbeTitle,
      description: l10n.dpiProbeNote,
    ),
    SettingLink.dpiBypassManual => (
      title: l10n.dpiManualTitle,
      description: l10n.dpiManualNote,
    ),
    SettingLink.dpiBypassNames => (
      title: l10n.dpiAutoListTitle,
      description: l10n.dpiAutoListNote,
    ),
    SettingLink.dpiBypassExpert => (
      title: l10n.dpiSectionExpert,
      description: l10n.dpiSectionExpertNote,
    ),
    SettingLink.killSwitch => (
      title: l10n.screenKillSwitch,
      description: l10n.settingsKillSwitchSubtitle,
    ),
    SettingLink.killSwitchInvisible => (
      title: l10n.killSwitchInvisibleTitle,
      description: l10n.killSwitchInvisibleMessage,
    ),
    SettingLink.killSwitchDnsExceptions => (
      title: l10n.killSwitchDnsExceptions,
      description: l10n.killSwitchDnsExceptionsMessage,
    ),
    SettingLink.trustedNetworks => (
      title: l10n.screenTrustedNetworks,
      description: l10n.settingsTrustedNetworksSubtitle,
    ),
    SettingLink.trustedNetworksCurrent => (
      title: l10n.trustedNetworksCurrent,
      description: null,
    ),
    SettingLink.trustedNetworksSaved => (
      title: l10n.trustedNetworksSaved,
      description: null,
    ),
    SettingLink.trustedNetworksNames => (
      title: l10n.screenNetworkNames,
      description: null,
    ),
    SettingLink.proxy => (
      title: l10n.screenProxy,
      description: l10n.settingsProxyMessage,
    ),
    SettingLink.ports => (
      title: l10n.screenPortForwarding,
      description: l10n.settingsPortsMessage,
    ),
    SettingLink.privacy => (
      title: l10n.screenPrivacy,
      description: l10n.settingsPrivacySubtitle,
    ),
    SettingLink.privacyMode => (
      title: l10n.privacyMode,
      description: l10n.privacyModeMessage,
    ),
    SettingLink.privacyLockScreenNotification => (
      title: l10n.privacyLockScreenNotification,
      description: l10n.privacyLockScreenNotificationMessage,
    ),
    SettingLink.privacySecureScreen => (
      title: l10n.privacySecureScreen,
      description: l10n.privacySecureScreenMessage,
    ),
    SettingLink.privacyProtection => (
      title: l10n.protectionApp,
      description: l10n.protectionSection,
    ),
    SettingLink.privacyLocationOverride => (
      title: l10n.privacyLocationOverride,
      description: l10n.privacyLocationOverrideMessage,
    ),
    SettingLink.diagnostics => (
      title: l10n.screenDiagnostics,
      description: l10n.settingsDiagnosticsSubtitle,
    ),
    SettingLink.diagnosticsLogging => (
      title: l10n.loggingEnabled,
      description: null,
    ),
    SettingLink.diagnosticsLoggingLifetime => (
      title: l10n.loggingLifetimeTitle,
      description: l10n.loggingLifetimeHint,
    ),
    SettingLink.diagnosticsLoggingSizeLimit => (
      title: l10n.loggingSizeTitle,
      description: null,
    ),
    SettingLink.diagnosticsLogs => (
      title: l10n.screenLogging,
      description: null,
    ),
    SettingLink.backup => (
      title: l10n.screenBackup,
      description: l10n.settingsBackupSubtitle,
    ),
    SettingLink.backupExport => (
      title: l10n.backupExport,
      description: l10n.backupPassphraseHelper,
    ),
    SettingLink.backupRestore => (
      title: l10n.backupRestoreTitle,
      description: l10n.backupRestoreMessage,
    ),
    SettingLink.backupLocalCopies => (
      title: l10n.backupCopiesTitle,
      description: l10n.backupCopiesMessage,
    ),
    SettingLink.backupWebDav => (
      title: l10n.screenWebDav,
      description: l10n.webDavMessage,
    ),
    SettingLink.share => (
      title: l10n.screenShare,
      description: l10n.settingsShareSubtitle,
    ),
    SettingLink.about => (
      title: l10n.screenAbout,
      description: l10n.settingsAboutSubtitle,
    ),
    SettingLink.aboutVersion => (title: l10n.aboutVersion, description: null),
    SettingLink.aboutUpdates => (
      title: l10n.aboutUpdates,
      description: l10n.updateAutoCheckMessage,
    ),
    SettingLink.aboutIntro => (
      title: l10n.screenIntro,
      description: l10n.aboutIntroValue,
    ),
    SettingLink.aboutReleaseNotes => (
      title: l10n.aboutReleaseNotes,
      description: null,
    ),
    SettingLink.aboutLicences => (
      title: l10n.aboutLicences,
      description: l10n.aboutLicencesValue,
    ),
  };

  SettingLink get top => parent?.top ?? this;

  List<SettingLink> get ancestors => <SettingLink>[
    if (parent case final SettingLink parent) ...[...parent.ancestors, parent],
  ];

  IconData get icon => switch (top) {
    SettingLink.appearance => AppIcons.appearance,
    SettingLink.application => AppIcons.application,
    SettingLink.connection || SettingLink.proxy => AppIcons.connection,
    SettingLink.ports => AppIcons.entrancePort,
    SettingLink.dns => AppIcons.dns,
    SettingLink.splitTunneling => AppIcons.splitTunneling,
    SettingLink.dpiBypass => AppIcons.dpiBypass,
    SettingLink.killSwitch => AppIcons.killSwitch,
    SettingLink.trustedNetworks => AppIcons.trustedNetworks,
    SettingLink.privacy => AppIcons.privacy,
    SettingLink.diagnostics => AppIcons.diagnostics,
    SettingLink.backup => AppIcons.backup,
    SettingLink.share => AppIcons.share,
    SettingLink.about => AppIcons.about,
    _ => AppIcons.settings,
  };
}

/// The Android router's own: winws2 beside a Windows session has no serverless
/// session to bypass everything in, learns nothing, and writes
/// packets, not through a socket.
const Set<SettingLink> _routerOnly = {
  SettingLink.dpiBypassEverything,
  SettingLink.dpiBypassAuto,
  SettingLink.dpiBypassNames,
  SettingLink.dpiBypassMaxSegment,
  SettingLink.dpiBypassTlsRecords,
  SettingLink.dpiBypassTlsOutOfBand,
};

/// The platform has it, and the switch it goes with is on.
bool settingOffered(SettingLink link, ProviderReader read) =>
    _settingSupported(link, read) && _switchOff(link, read) == null;

/// The switch [link] is hidden behind until it is turned on, null where [link]
/// is offered already or this platform has none.
SettingLink? settingWaitingFor(SettingLink link, ProviderReader read) =>
    _settingSupported(link, read) ? _switchOff(link, read) : null;

SettingLink? _switchOff(SettingLink link, ProviderReader read) {
  if (link == SettingLink.connectionFreezeProbe) {
    return read(connectionFallbackEnabledControllerProvider)
        ? null
        : SettingLink.connectionFallback;
  }
  return link != SettingLink.dpiBypassEnabled &&
          link.ancestors.contains(SettingLink.dpiBypass) &&
          !read(dpiBypassEnabledControllerProvider)
      ? SettingLink.dpiBypassEnabled
      : null;
}

bool _settingSupported(SettingLink link, ProviderReader read) {
  if (link.parent case final SettingLink parent
      when !_settingSupported(parent, read)) {
    return false;
  }
  if (_routerOnly.contains(link)) return !read(onDesktopHostProvider);
  return switch (link) {
    SettingLink.applicationLegacyRenderer => hasRendererChoice,
    SettingLink.appearanceAppMonitor => appTrafficSupported,
    SettingLink.appearanceInterfaceScale ||
    SettingLink.appearanceWindowButtons ||
    SettingLink.applicationAutostart ||
    SettingLink.applicationStartMinimized ||
    SettingLink.applicationCloseToTray ||
    SettingLink.applicationHotkeys => isDesktopShellSupported,
    SettingLink.applicationExternalControl ||
    SettingLink.appearanceHomeWidget => Platform.isAndroid,
    SettingLink.applicationBackgroundWork => read(
      backgroundWorkSupportedProvider,
    ),
    SettingLink.applicationMcp => read(mcpSupportedProvider),
    SettingLink.applicationLinkActions => linkCommandsSupported,
    SettingLink.applicationShortcut => commandShortcutsSupported,
    SettingLink.dpiBypass => dpiBypassSupported,
    SettingLink.splitTunnelingApps ||
    SettingLink.splitTunnelingBlockedApps => appSplitSupported,
    SettingLink.splitTunnelingStunInTunnel ||
    SettingLink.splitTunnelingStalled ||
    SettingLink.splitTunnelingBlockedAppsNew ||
    SettingLink.splitTunnelingBlockedAppsNotify => !read(onDesktopHostProvider),

    SettingLink.applicationHaptics => read(hapticsSupportedProvider),
    SettingLink.applicationNotification ||
    SettingLink.privacyLockScreenNotification => read(
      tunnelNotificationSupportedProvider,
    ),
    SettingLink.applicationHotkeysGlobal => read(
      globalHotkeyChannelProvider,
    ).supported,
    SettingLink.connectionDualPath => read(dualPathSupportedProvider),
    SettingLink.connectionWaitForNetwork => read(
      waitForNetworkSupportedProvider,
    ),
    SettingLink.dnsLocalResolver ||
    SettingLink.dnsSystem ||
    SettingLink.killSwitchInvisible ||
    SettingLink.killSwitchDnsExceptions => read(onDesktopHostProvider),
    SettingLink.trustedNetworks => read(trustedNetworksSupportedProvider),
    SettingLink.trustedNetworksNames => !read(networkRulesInServiceProvider),
    SettingLink.proxy => read(proxyModeSupportedProvider),
    SettingLink.ports =>
      read(portMapperStatusControllerProvider).value?.allowed ?? false,
    SettingLink.backupRestore => read(
      deviceTraitsControllerProvider,
    ).opensDocuments,
    SettingLink.privacySecureScreen =>
      read(secureScreenSupportedProvider).value ?? false,
    SettingLink.privacyProtection =>
      read(userCheckSupportedProvider).value ?? false,
    SettingLink.privacyLocationOverride => read(
      locationOverrideSupportedProvider,
    ),
    SettingLink.aboutUpdates => read(updatesSupportedProvider),
    SettingLink.diagnosticsLoggingSizeLimit => read(
      tunnelChannelProvider,
    ).boundsLogSize,
    _ => true,
  };
}
