import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'app/app.dart';
import 'app/desktop/desktop_providers.dart';
import 'app/desktop/desktop_shell.dart';
import 'app/desktop/launch_hand_over.dart';
import 'app/desktop/window_geometry.dart';
import 'app/preferences.dart';
import 'app/provider_retry.dart';
import 'app/theme/custom_font_providers.dart';
import 'app/theme/wallpaper_providers.dart';
import 'app/theme/theme_providers.dart';
import 'data/desktop/desktop_window.dart';
import 'data/desktop/renderer_choice.dart';
import 'data/desktop/renderer_loss.dart';
import 'data/desktop/single_instance.dart';
import 'data/diagnostics/server_speed.dart';
import 'data/install/tunnel_download.dart';
import 'data/settings/preference_keys.dart';
import 'data/settings/preference_reader.dart';
import 'data/settings/preferences_document.dart';
import 'data/settings/preferences_migration_store.dart';
import 'data/settings/preferences_platform.dart';
import 'data/storage/platform_storage.dart';
import 'data/subscription/managed_rules_fetch.dart';
import 'data/traffic/exit_names_probe.dart';
import 'data/traffic/name_probe.dart';
import 'data/traffic/tunnel_exit.dart';
import 'data/update/update_key.dart';
import 'data/update/update_source.dart';
import 'domain/traffic/route_explanation.dart';
import 'data/net/port_mapper_client.dart';
import 'features/ports/port_mapper_providers.dart';
import 'features/home/connection_providers.dart';
import 'features/home/amnezia_dns_probe_providers.dart';
import 'features/home/exit_names_providers.dart';
import 'features/home/live_reconfigure_providers.dart';
import 'features/home/tunnel_exit_providers.dart';
import 'features/settings/route_check_providers.dart';
import 'features/settings/server_speed_providers.dart';
import 'features/settings/settings_providers.dart';
import 'features/settings/update_providers.dart';
import 'features/servers/managed_rules_providers.dart';
import 'features/servers/obfuscation_handover_providers.dart';
import 'features/servers/subscription_providers.dart';
import 'features/servers/subscription_reminder_providers.dart';
import 'features/traffic/geo_tables_background.dart';
import 'features/traffic/traffic_providers.dart';
import 'data/platform/global_hotkey_channel.dart';
import 'data/platform/import_channel.dart';
import 'data/platform/platform_providers.dart';
import 'data/desktop/windows_autostart.dart';
import 'data/licenses/third_party_notices.dart';
import 'data/platform/host_capabilities.dart' show hasDesktopService;
import 'data/ssh/server_session.dart';
import 'data/tunnel/tunnel_channel_provider.dart';

/// Preferences are read before the first frame so the app never flashes the
/// default theme before the stored one arrives.
Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  registerThirdPartyNotices(rootBundle);
  // Before any setting is read: the console binary writes the same document.
  final document = hasDesktopService
      ? PreferencesDocument.inside(await platformSupportDirectory())
      : null;
  if (document != null) {
    SharedPreferencesAsyncPlatform.instance = DocumentPreferencesStore(
      document,
    );
  }

  // A second copy hands its link to the running one and exits.
  final link = launchLinkOf(arguments);
  if (isDesktopShellSupported) {
    Future<PreferenceReader> language() async => MapPreferences({
      languageKey: await SharedPreferencesAsync().getString(languageKey),
    });
    switch (claimSingleInstance()) {
      case InstanceLockHeld():
        break;
      case InstanceLockTaken():
        if (await leaveForRunningCopy(
          ChannelDesktopWindow(),
          link: link,
          preferences: language,
          claimAgain: claimSingleInstance,
        )) {
          exit(0);
        }
      case InstanceLockUnavailable(:final code):
        await refuseWithoutLock(
          ChannelDesktopWindow(),
          code: code,
          preferences: language,
        );
        exit(1);
    }
  }
  if (isDesktopShellSupported) {
    await ChannelDesktopWindow.tellLockHeld(held: true);
  }

  if (document != null) {
    document.migrate();
  } else {
    await migrateStoredPreferences(SharedPreferencesAsync());
  }
  final preferences = await SharedPreferencesWithCache.create(
    cacheOptions: SharedPreferencesWithCacheOptions(
      allowList: appPreferenceKeys,
    ),
  );

  await applyInstallerAutostartRequest(preferences);
  final hidden = startsInTray(arguments);

  final container = ProviderContainer(
    retry: appProviderRetry,
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      launchLinkProvider.overrideWithValue(link),
      if (isDesktopShellSupported)
        importChannelProvider.overrideWith(
          (ref) => DesktopImportChannel(
            launches: ref.watch(desktopWindowProvider).launchedLinks,
            launchLink: ref.watch(launchLinkProvider),
            drops: ref.watch(desktopWindowProvider).drops,
          ),
        ),
      if (isDesktopShellSupported)
        startedAfterRendererRestartsProvider.overrideWithValue(
          rendererRestartsOf(arguments),
        ),
      if (hasRendererChoice)
        startedOnLegacyRendererProvider.overrideWithValue(
          arguments.contains(legacyRendererArgument) ||
              const RegistryRendererChoice().legacy,
        ),
      if (Platform.isWindows)
        globalHotkeyChannelProvider.overrideWith(
          (ref) => WindowsGlobalHotkeyChannel(),
        ),
      // Wired here, never defaulted, so tests stay offline.
      nameProbeProvider.overrideWithValue(namesResolve),
      exitNamesProbeProvider.overrideWith(
        (ref) =>
            () async => await _staysInTunnel(ref, Uri(host: exitNamesHost))
            ? probeExitNames()
            : null,
      ),
      exitProbeProvider.overrideWith(
        (ref) =>
            (server) => probeTunnelExit(
              server,
              withSession: <T>(server, action) =>
                  withServerSession(ref, server, action),
              channel: ref.read(tunnelChannelProvider),
            ),
      ),
      serverSpeedSourcesProvider.overrideWith(
        (ref) => ServerSpeedSources(
          withSession: <T>(server, action) =>
              withServerSession(ref, server, action),
          downloader: const HttpTunnelDownloader(),
          upload: postTunnelRound,
          clock: timeTunnelResponse,
          route: (address) =>
              routeOfAddress(ref.read(routeExplainerProvider), address),
        ),
      ),
      reconfigureSettleProvider.overrideWithValue(
        const Duration(milliseconds: 1500),
      ),
      resolverProbeProvider.overrideWith(
        (ref) => ref.watch(tunnelChannelProvider).probeResolver,
      ),
      managedRulesFetchProvider.overrideWith(
        (ref) => (uri) async {
          if (!await _staysInTunnel(ref, uri)) return null;
          return fetchManagedRules(uri);
        },
      ),
      portMapperReachProvider.overrideWith(
        (ref) =>
            (address) async => await _staysInTunnel(ref, Uri(host: address))
            ? HttpPortMapper(address)
            : null,
      ),
      obfuscationFetchProvider.overrideWith(
        (ref) => (Uri uri) async {
          if (!await _staysInTunnel(ref, uri)) return const ResponderSilent();
          return fetchFromResponder(uri);
        },
      ),
      ruleSourceTickProvider.overrideWithValue(ruleSourceSweepEvery),
      subscriptionTickProvider.overrideWithValue(ruleSourceSweepEvery),
      geoBackgroundTickIntervalProvider.overrideWithValue(geoBackgroundTick),
      subscriptionReminderWaitProvider.overrideWithValue(
        subscriptionReminderLongestWait,
      ),
      if (updateRepository.isNotEmpty && updatePublicKeys.isNotEmpty) ...[
        updateSourceProvider.overrideWithValue(
          GithubUpdateSource(
            repository: updateRepository,
            publicKeys: [
              for (final key in updatePublicKeys) base64.decode(key),
            ],
          ),
        ),
        updateCheckTickIntervalProvider.overrideWithValue(updateCheckTick),
      ],
    ],
  );

  // Switches the log on, or every line written before the first frame is lost.
  container.read(loggingEnabledControllerProvider);
  // The window icon and the launcher alias do not persist across launches.
  await container.read(appMarkControllerProvider.notifier).apply();
  await container.read(deviceTraitsControllerProvider.notifier).load();
  await container.read(customFontControllerProvider.future);
  if (container.read(wallpaperKindControllerProvider) ==
      WallpaperKind.picture) {
    await container.read(wallpaperControllerProvider.future);
  }
  if (Platform.isWindows) {
    await container.read(desktopWindowProvider).watchForeignShows();
  }
  if (isDesktopShellSupported) {
    await container
        .read(desktopWindowProvider)
        .wearWindow(
          minimumSize:
              minimumWindowSize *
              (container.read(interfaceScaleControllerProvider) / 100),
        );
  }

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: VerqisApp(desktopShell: isDesktopShellSupported),
    ),
  );

  if (isDesktopShellSupported && !hidden) await _revealWhenDrawn(container);
}

/// Under a bypass of the local network a responder's address may leave the
/// tunnel, and the request would then ask the home network.
Future<bool> _staysInTunnel(Ref ref, Uri uri) async {
  final way = await routeOfAddress(ref.read(routeExplainerProvider), uri.host);
  return way == null || way == RouteDirection.tunnel;
}

/// Shown earlier, the window is an empty frame until the first picture.
Future<void> _revealWhenDrawn(ProviderContainer container) async {
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
  await revealWindow(
    container.read(desktopWindowProvider),
    container.read(windowGeometryProvider),
    scale: container.read(interfaceScaleControllerProvider) / 100,
  );
}
