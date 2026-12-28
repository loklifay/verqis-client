import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/setting_links.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/features/settings/settings_tile.dart';
import 'package:verqis_client/features/settings/settings_tiles_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late ProviderContainer container;

  Future<ProviderContainer> build({
    TrafficPolicy policy = TrafficPolicy.empty,
  }) async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    return ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        activeTrafficPolicyProvider.overrideWithValue(policy),
      ],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    container = await build();
  });

  tearDown(() => container.dispose());

  const ports = StatusTile(SettingsStatus.ports);
  const dns = LinkTile(SettingLink.dns);
  const traffic = StatusTile(SettingsStatus.traffic);

  test('a new installation pins nothing', () {
    expect(container.read(settingsTilesControllerProvider), isEmpty);
  });

  test(
    'set split rules bring their switch until the tiles are arranged',
    () async {
      container.dispose();
      container = await build(
        policy: TrafficPolicy.empty.copyWith(rulesEnabled: true),
      );
      const split = SwitchTile(SettingsSwitch.splitTunneling);

      expect(container.read(settingsTilesControllerProvider), const [
        SettingsTile(split, SettingsTileSize.small),
      ]);

      await container
          .read(settingsTilesControllerProvider.notifier)
          .unpin(split);
      expect(container.read(settingsTilesControllerProvider), isEmpty);
    },
  );

  test('an «only these» list of nobody brings no switch', () async {
    container.dispose();
    container = await build(
      policy: TrafficPolicy(appsEnabled: true, appsMode: AppsMode.onlyListed),
    );

    expect(container.read(settingsTilesControllerProvider), isEmpty);
  });

  test('the tiles, their order and sizes survive a restart', () async {
    final tiles = container.read(settingsTilesControllerProvider.notifier);
    await tiles.pin(ports);
    await tiles.pin(dns);
    await tiles.pin(traffic);
    await tiles.resize(ports);
    await tiles.move(2, 0);
    container.dispose();
    container = await build();

    expect(container.read(settingsTilesControllerProvider), const [
      SettingsTile(traffic, SettingsTileSize.wide),
      SettingsTile(ports, SettingsTileSize.full),
      SettingsTile(dns, SettingsTileSize.small),
    ]);
  });

  test('a tile is pinned once and taken off by what it shows', () async {
    final tiles = container.read(settingsTilesControllerProvider.notifier);
    await tiles.pin(dns);
    await tiles.pin(dns);
    expect(container.read(settingsTilesControllerProvider), hasLength(1));

    await tiles.unpin(dns);
    expect(container.read(settingsTilesControllerProvider), isEmpty);
  });

  test('the size goes round the ones the tile takes', () {
    const tile = SettingsTile(ports, SettingsTileSize.full);

    expect(tile.resized().size, SettingsTileSize.wide);
    expect(
      const SettingsTile(dns, SettingsTileSize.wide).resized().size,
      SettingsTileSize.small,
    );
  });

  test('a stored tile this version cannot show is skipped', () {
    expect(SettingsTile.decode('status.weather@wide'), isNull);
    expect(SettingsTile.decode('link.dns@full'), isNull);
    expect(SettingsTile.decode('link.no.such@small'), isNull);
    expect(
      SettingsTile.decode('link.dns.system@wide'),
      const SettingsTile(
        LinkTile(SettingLink.dnsSystem),
        SettingsTileSize.wide,
      ),
    );
    expect(
      SettingsTile.decode(
        const SettingsTile(dns, SettingsTileSize.small).encode(),
      ),
      const SettingsTile(dns, SettingsTileSize.small),
    );
  });
}
