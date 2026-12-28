abstract final class AppRoutes {
  static const String home = '/';
  static const String servers = '/servers';
  static const String serverDetails = '/servers/details';
  static const String serverGroup = '/servers/group';
  static const String subscriptionRules = '/servers/rules';
  static const String serverAccess = '/servers/access';
  static const String hostStatus = '/servers/host';
  static const String serviceAvailability = '/servers/reach';
  static const String serverMove = '/servers/move';
  static const String obfuscation = '/servers/obfuscation';
  static const String autotune = '/servers/obfuscation/autotune';

  /// Not under patches: cover changes nothing on any server.
  static const String trafficCover = '/servers/cover';
  static const String patches = '/servers/patches';
  static const String portForwarding = '/servers/patches/ports';
  static const String portRange = '/servers/patches/range';
  static const String outboundAddress = '/servers/patches/outbound';
  static const String multihop = '/servers/patches/multihop';
  static const String managedRules = '/servers/patches/managed-rules';
  static const String warpExit = '/servers/patches/warp';
  static const String exitBan = '/servers/patches/ban';
  static const String services = '/servers/services';
  static const String serviceSettings = '/servers/services/settings';
  static const String serviceInstalling = '/servers/services/installing';
  static const String setupSource = '/setup';
  static const String setupCredentials = '/setup/credentials';
  static const String setupProtocols = '/setup/protocols';
  static const String setupProtocolSettings = '/setup/protocol-settings';
  static const String setupInstalling = '/setup/installing';
  static const String setupAdding = '/setup/adding';
  static const String intro = '/intro';
  static const String connectButtonPlacement = '/connect-button';
  static const String importTextKey = '/import/text-key';
  static const String premiumConnect = '/import/premium';
  static const String importQr = '/import/qr';
  static const String importLan = '/import/lan';
  static const String importPreview = '/import/preview';
  static const String share = '/share';
  static const String shareKeyRules = '/share/key-rules';

  /// Sharing opened from the settings list while it is a tab of its own, so
  /// the list stays beside it.
  static const String settingsShare = '/settings/share';
  static const String protocols = '/protocols';
  static const String protocolAwg = '/protocols/awg';
  static const String awgGenerator = '/awg-generator';
  static const String awgConf = '/protocols/awg/conf';
  static const String protocolWireGuard = '/protocols/wireguard';
  static const String wireGuardConf = '/protocols/wireguard/conf';
  static const String protocolXray = '/protocols/xray';

  /// Without `id`, a new server.
  static const String protocolIkev2 = '/protocols/ikev2';
  static const String settings = '/settings';
  static const String appearance = '/settings/appearance';
  static const String themeEditor = '/settings/appearance/theme';
  static const String serverListLook = '/settings/appearance/server-list';
  static const String homeListLook = '/settings/appearance/home-list';
  static const String appMonitorLook = '/settings/appearance/app-monitor';
  static const String modalLook = '/settings/appearance/modals';
  static const String glassLook = '/settings/appearance/glass';
  static const String panelLook = '/settings/appearance/panel';
  static const String settingsTilesLook = '/settings/appearance/tiles';
  static const String switchLook = '/settings/appearance/switches';
  static const String externalControl = '/settings/external-control';
  static const String mcp = '/settings/mcp';
  static const String application = '/settings/application';
  static const String hotkeys = '/settings/application/hotkeys';
  static const String tunnelNotification = '/settings/application/notification';
  static const String connection = '/settings/connection';
  static const String dns = '/settings/dns';

  /// Takes the profile's id as the route's extra.
  static const String profileDraft = '/settings/profile-draft';
  static const String splitTunneling = '/settings/split-tunneling';
  static const String siteSplitTunneling = '/settings/split-tunneling/sites';
  static const String geoCountries =
      '/settings/split-tunneling/sites/countries';

  /// Opened with the edit it shows as `extra`.
  static const String ruleDraft = '/settings/split-tunneling/sites/draft';
  static const String controlNames = '/settings/split-tunneling/sites/names';

  /// Takes the id of the category as `id`.
  static const String heldUpdate = '/settings/split-tunneling/sites/update';
  static const String appSplitTunneling = '/settings/split-tunneling/apps';
  static const String appMonitor = '/settings/split-tunneling/apps/monitor';

  /// Opened with the apps it is about as `extra`.
  static const String appWay = '/settings/split-tunneling/apps/profiles';
  static const String appBlock = '/settings/split-tunneling/blocked-apps';
  static const String selectors = '/settings/split-tunneling/selectors';

  /// Takes the selector's id as the route's extra.
  static const String selectorEditor =
      '/settings/split-tunneling/selectors/edit';
  static const String dpiBypass = '/settings/dpi';
  static const String dpiNames = '/settings/dpi/names';
  static const String dpiManual = '/settings/dpi/manual';
  static const String killSwitch = '/settings/kill-switch';
  static const String trustedNetworks = '/settings/trusted-networks';
  static const String networkNames = '/settings/trusted-networks/names';
  static const String privacy = '/settings/privacy';
  static const String proxy = '/settings/proxy';
  static const String ports = '/settings/ports';
  static const String diagnostics = '/settings/diagnostics';
  static const String logging = '/settings/diagnostics/logs';
  static const String tunnelConfig = '/settings/diagnostics/config';
  static const String routeCheck = '/settings/diagnostics/route';
  static const String networkCheck = '/settings/diagnostics/check';
  static const String serverSpeed = '/settings/diagnostics/speed';
  static const String diagnosticsSnapshot = '/settings/diagnostics/snapshot';
  static const String backup = '/settings/backup';
  static const String webDav = '/settings/backup/webdav';
  static const String about = '/settings/about';
  static const String licences = '/settings/about/licences';
  static const String tunnelGame = '/settings/about/tunnel';
}
