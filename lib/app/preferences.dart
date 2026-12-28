import '../data/install/install_record.dart';
import '../data/geo/geo_providers.dart';
import '../features/home/connection_fallback_providers.dart';
import '../features/home/start_guard_providers.dart';
import '../features/networks/network_rules_setting.dart';
import '../features/servers/autotune_providers.dart';
import '../features/servers/home_list_look_providers.dart';
import '../features/traffic/app_monitor_look_providers.dart';
import '../features/servers/server_list_look_providers.dart';
import '../features/ports/port_mapper_providers.dart';
import '../features/servers/service_mark_providers.dart';
import '../features/servers/subscription_reminder_providers.dart';
import '../features/settings/tunnel_game_screen.dart';
import '../features/settings/external_control_providers.dart';
import '../features/settings/hotkey_providers.dart';
import '../features/settings/modal_look_providers.dart';
import '../features/settings/connect_button_look_providers.dart';
import '../features/settings/field_style_providers.dart';
import '../features/settings/switch_style_providers.dart';
import '../features/settings/privacy_providers.dart';
import '../features/settings/proxy_actions.dart';
import '../features/settings/settings_providers.dart';
import '../features/settings/settings_tiles_providers.dart';
import '../features/settings/settings_tiles_skin_providers.dart';
import '../features/settings/update_providers.dart';
import '../features/traffic/apps_providers.dart';
import '../features/traffic/selector_providers.dart';
import '../features/traffic/dpi_auto_providers.dart';
import '../features/traffic/invisibility_setting.dart';
import '../features/traffic/kill_switch_actions.dart';
import '../features/traffic/sites_providers.dart';
import '../features/traffic/telegram_community_providers.dart';
import 'desktop/desktop_providers.dart';
import 'theme/glass_providers.dart';
import 'theme/theme_providers.dart';

/// What resetting the application's settings clears: choices made on its
/// screens, not what it learned, measured or agreed to.
const Set<String> resettablePreferenceKeys = <String>{
  ...appearancePreferenceKeys,
  ...desktopSettingKeys,
  ...settingsPreferenceKeys,
  ...hotkeyPreferenceKeys,
  ...privacyPreferenceKeys,
  ...appsPreferenceKeys,
  ...sitesPreferenceKeys,
  ...tuningPreferenceKeys,
  ...serverListLookPreferenceKeys,
  ...homeListLookPreferenceKeys,
  ...appMonitorLookPreferenceKeys,
  ...modalLookPreferenceKeys,
  ...glassLookPreferenceKeys,
  ...switchStylePreferenceKeys,
  ...fieldStylePreferenceKeys,
  ...connectButtonLookPreferenceKeys,
  ...settingsTilesSkinPreferenceKeys,
  ...settingsTilesPreferenceKeys,
  ...killSwitchActionKeys,
  ...proxyActionKeys,
  updateAutoCheckKey,
  geoBackgroundUpdateKey,
};

/// The cache allowlist: a key missing here throws on its first read.
const Set<String> appPreferenceKeys = <String>{
  installRecordKey,
  ...appearancePreferenceKeys,
  ...connectionPreferenceKeys,
  ...startGuardPreferenceKeys,
  ...desktopPreferenceKeys,
  ...settingsPreferenceKeys,
  ...externalControlPreferenceKeys,
  ...hotkeyPreferenceKeys,
  ...privacyPreferenceKeys,
  ...appsPreferenceKeys,
  ...dpiAutoPreferenceKeys,
  ...telegramCommunityPreferenceKeys,
  ...telegramRelayCredentialKeys,
  ...geoPreferenceKeys,
  ...sitesPreferenceKeys,
  ...tuningPreferenceKeys,
  ...serverListLookPreferenceKeys,
  ...serverListStatePreferenceKeys,
  ...subscriptionReminderPreferenceKeys,
  ...tunnelGamePreferenceKeys,
  ...modalLookPreferenceKeys,
  ...glassLookPreferenceKeys,
  ...switchStylePreferenceKeys,
  ...fieldStylePreferenceKeys,
  ...connectButtonLookPreferenceKeys,
  ...settingsTilesSkinPreferenceKeys,
  ...homeListLookPreferenceKeys,
  ...homeListStatePreferenceKeys,
  ...appMonitorLookPreferenceKeys,
  ...updatePreferenceKeys,
  ...selectorPreferenceKeys,
  ...serviceMarkPreferenceKeys,
  ...sessionPortPreferenceKeys,
  ...settingsTilesPreferenceKeys,
  ...killSwitchActionKeys,
  ...proxyActionKeys,
  ...networkRulesPreferenceKeys,
  ...invisibilityPreferenceKeys,
};

/// The part of a backup called the look: every choice of how the app looks.
const Set<String> lookPreferenceKeys = <String>{
  ...appearancePreferenceKeys,
  ...glassLookPreferenceKeys,
  ...modalLookPreferenceKeys,
  ...switchStylePreferenceKeys,
  ...fieldStylePreferenceKeys,
  ...connectButtonLookPreferenceKeys,
  ...settingsTilesSkinPreferenceKeys,
  ...serverListLookPreferenceKeys,
  ...homeListLookPreferenceKeys,
  ...appMonitorLookPreferenceKeys,
};
