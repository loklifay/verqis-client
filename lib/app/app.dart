import 'dart:async';

import 'package:accessibility_tools/accessibility_tools.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/platform/platform_providers.dart';
import '../features/commands/command_shortcut_labels.dart';
import '../features/home/auto_connect.dart';
import '../features/home/backdrop_flares.dart';
import '../features/home/connection_haptics.dart';
import '../features/home/session_checks_notice.dart';
import '../features/home/reconnect_notice.dart';
import '../features/home/tunnel_failure_listener.dart';
import '../features/setup/install_outcome_listener.dart';
import '../features/import/system_import_listener.dart';
import '../features/import/lan_ports_setting.dart';
import '../features/networks/network_rules_setting.dart';
import '../features/ports/port_mapper_providers.dart';
import '../features/protection/protection_gate.dart';
import '../features/settings/update_notice.dart';
import '../features/settings/external_control_providers.dart';
import '../features/settings/log_deadline_setting.dart';
import '../features/settings/privacy_providers.dart';
import '../features/settings/settings_providers.dart';
import '../features/settings/modal_look_providers.dart';
import '../features/settings/field_style_providers.dart';
import '../features/settings/switch_style_providers.dart';
import '../features/traffic/invisibility_setting.dart';
import '../features/traffic/telegram_relay_setting.dart';
import '../features/traffic/kill_switch_setting.dart';
import '../features/traffic/geo_tables_background.dart';
import '../features/traffic/list_upkeep.dart';
import '../features/servers/subscription_providers.dart';
import '../features/servers/subscription_reminder_notice.dart';
import 'desktop/desktop_providers.dart';
import 'desktop/desktop_shell.dart';
import 'geo_tables_upkeep.dart';
import 'desktop/service_setting_sync.dart';
import 'desktop/storage_reload.dart';
import '../l10n/app_localizations.dart';
import '../shared/toast/toast_overlay.dart';
import '../shared/widgets/interface_scale.dart';
import '../shared/widgets/remote_navigation.dart';
import '../shared/widgets/theme_reveal.dart';
import 'app_shortcuts.dart';
import 'locale_resolution.dart';
import 'router.dart';
import 'theme/glass_providers.dart';
import 'theme/app_theme.dart';
import 'theme/custom_font_providers.dart';
import 'theme/theme_providers.dart';
import 'theme/tokens/typography.dart';
import '../shared/widgets/breakpoints.dart';

class VerqisApp extends ConsumerStatefulWidget {
  const VerqisApp({this.desktopShell = false, super.key});

  /// Set by the composition root: a widget test on Windows has no window or
  /// tray.
  final bool desktopShell;

  @override
  ConsumerState<VerqisApp> createState() => _VerqisAppState();
}

class _VerqisAppState extends ConsumerState<VerqisApp>
    with WidgetsBindingObserver {
  static const Duration _themeTransition = Duration(milliseconds: 250);

  late bool _reduceMotion = _systemReduceMotion;

  /// A theme spreading from a press must not also fade in.
  bool _revealing = false;

  Timer? _logExpiry;

  static bool get _systemReduceMotion => WidgetsBinding
      .instance
      .platformDispatcher
      .accessibilityFeatures
      .disableAnimations;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_expireLog());
    ref.listenManual(loggingUntilProvider, (_, until) => _expireLogAt(until));
    unawaited(ref.read(secureScreenControllerProvider.notifier).apply());
    // In-app: a background task would be a subsystem per platform.
    ref.read(listUpkeepProvider.notifier).start();
    ref.read(subscriptionUpkeepProvider.notifier).start();
    ref.read(geoTablesBackgroundProvider.notifier).start();
    ref.listenManual(commandShortcutLabelsProvider, (_, _) {});
    ref.listenManual(sessionPortProvider, (_, _) {});
    ref.listenManual(serverNameHidingProvider, (_, _) {});
    // The receiver keeps its own copy of the switch and secret.
    unawaited(ref.read(externalControlControllerProvider.notifier).apply());
    unawaited(ref.read(autoConnectControllerProvider.notifier).apply());
    unawaited(ref.read(languageControllerProvider.notifier).apply());
    unawaited(ref.read(themeModeControllerProvider.notifier).apply());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _logExpiry?.cancel();
    super.dispose();
  }

  Future<void> _expireLog() async {
    await ref.read(loggingEnabledControllerProvider.notifier).expireIfStale();
    if (!mounted) return;
    // A log with no stamp has just got one.
    ref.invalidate(loggingSinceProvider);
    _expireLogAt(ref.read(loggingUntilProvider));
  }

  void _expireLogAt(DateTime? until) {
    _logExpiry?.cancel();
    _logExpiry = until == null
        ? null
        : Timer(
            until.difference(DateTime.now()),
            () => unawaited(_expireLog()),
          );
  }

  /// The Windows taskbar icon is drawn in the system theme's ink.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    unawaited(_expireLog());
    // A phone's timers stop while it sleeps, so a return to the app checks too.
    unawaited(ref.read(geoTablesBackgroundProvider.notifier).checkIfDue());
  }

  @override
  void didChangePlatformBrightness() {
    unawaited(
      ref.read(appMarkControllerProvider.notifier).apply(launcher: false),
    );
  }

  /// The per-app language set in system settings arrives as a locale change.
  @override
  void didChangeLocales(List<Locale>? locales) {
    unawaited(ref.read(languageControllerProvider.notifier).apply());
  }

  /// Read from the binding: the theme animation lives above every
  /// [MediaQuery].
  @override
  void didChangeAccessibilityFeatures() {
    final value = _systemReduceMotion;
    if (value != _reduceMotion) setState(() => _reduceMotion = value);
  }

  @override
  Widget build(BuildContext context) {
    final fontFamily =
        ref.watch(customFontControllerProvider).value?.family ?? appFontFamily;
    final modals = ref.watch(modalLookControllerProvider);
    final switchLook = ref.watch(
      switchStyleControllerProvider.select((style) => style.look),
    );
    final fieldStyle = ref.watch(fieldStyleControllerProvider);
    final television = ref.watch(deviceTraitsControllerProvider).isTelevision;
    final interfaceScale = widget.desktopShell
        ? ref.watch(interfaceScaleControllerProvider)
        : 100;

    return MaterialApp.router(
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      routerConfig: ref.watch(routerProvider),
      themeMode: ref.watch(themeModeControllerProvider),
      theme: buildAppTheme(
        palette: ref.watch(themePaletteProvider(Brightness.light)),
        fontFamily: fontFamily,
        modals: modals,
        glass: ref.watch(themeGlassProvider(Brightness.light)),
        blurs: !television,
        switchLook: switchLook,
        fieldStyle: fieldStyle,
      ),
      darkTheme: buildAppTheme(
        palette: ref.watch(themePaletteProvider(Brightness.dark)),
        fontFamily: fontFamily,
        modals: modals,
        glass: ref.watch(themeGlassProvider(Brightness.dark)),
        blurs: !television,
        switchLook: switchLook,
        fieldStyle: fieldStyle,
      ),
      themeAnimationDuration: _reduceMotion || _revealing
          ? Duration.zero
          : _themeTransition,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      localeListResolutionCallback: resolveAppLocale,
      locale: ref.watch(languageControllerProvider).locale,
      builder: (context, child) {
        final content = RemoteNavigation(
          enabled: television,
          child: AppShortcuts(
            child: AutoConnect(
              child: BackdropFlares(
                child: ConnectionHaptics(
                  child: TunnelFailureListener(
                    child: InstallOutcomeListener(
                      child: SystemImportListener(
                        child: ServiceSettingSync(
                          setting: const KillSwitchSetting(),
                          child: ServiceSettingSync(
                            setting: const NetworkRulesSetting(),
                            child: ServiceSettingSync(
                              setting: const InvisibilitySetting(),
                              child: ServiceSettingSync(
                                setting: const LanPortsSetting(),
                                child: ServiceSettingSync(
                                  setting: const TelegramRelaySetting(),
                                  child: ServiceSettingSync(
                                    setting: const LogDeadlineSetting(),
                                    child: GeoTablesUpkeep(
                                      child: ReconnectNotice(
                                        child: SessionChecksNotice(
                                          child: UpdateNotice(
                                            child: SubscriptionReminderNotice(
                                              child:
                                                  child ??
                                                  const SizedBox.shrink(),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final Widget shell = SidebarFold(
          folded: ref.watch(sidebarCollapsedControllerProvider),
          // The glass panes, routes and toasts alike, read the screen once.
          child: BackdropGroup(
            child: ToastOverlay(
              child: widget.desktopShell
                  ? StorageReloadWatch(child: DesktopShell(child: content))
                  : content,
            ),
          ),
        );
        final locked = AppLock(child: shell);
        final scaled = widget.desktopShell
            ? InterfaceScale(scale: interfaceScale / 100, child: locked)
            : locked;
        // No `AppBar` anywhere sets this otherwise.
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: _systemOverlay(Theme.of(context).brightness),
          // Silent, or every semantics test prints the findings.
          child: ThemeRevealHost(
            onRevealing: (revealing) => setState(() => _revealing = revealing),
            child: kDebugMode
                ? AccessibilityTools(
                    checkFontOverflows: true,
                    logLevel: LogLevel.none,
                    child: scaled,
                  )
                : scaled,
          ),
        );
      },
    );
  }
}

SystemUiOverlayStyle _systemOverlay(Brightness brightness) {
  final onDark = brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: onDark ? Brightness.light : Brightness.dark,
    // iOS names the background, not the ink.
    statusBarBrightness: brightness,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: onDark
        ? Brightness.light
        : Brightness.dark,
  );
}
