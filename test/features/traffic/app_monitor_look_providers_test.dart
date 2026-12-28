import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/settings/app_monitor_look.dart';
import 'package:verqis_client/features/traffic/app_monitor_look_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late ProviderContainer container;

  Future<ProviderContainer> build() async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    return ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    container = await build();
  });

  tearDown(() => container.dispose());

  group('the look of the app monitor', () {
    test('a new installation wears the dense grid', () {
      final look = container.read(appMonitorLookControllerProvider);
      expect(look.skin, AppMonitorSkin.dense);
      expect(look.table, AppMonitorTable.densePreset);
    });

    test('a change to a preset makes it the user\'s own, and a restart '
        'keeps it', () async {
      final look = container.read(appMonitorLookControllerProvider.notifier);
      await look.setSkin(AppMonitorSkin.share);
      await look.edit(
        (table) => table
            .toggled(AppMonitorColumn.sent, on: true)
            .copyWith(
              shading: AppMonitorShading.activity,
              ratesFirst: true,
              units: AppMonitorUnits.megabytes,
              activityDot: true,
            ),
      );
      final own = AppMonitorTable.sharePreset
          .toggled(AppMonitorColumn.sent, on: true)
          .copyWith(
            shading: AppMonitorShading.activity,
            ratesFirst: true,
            units: AppMonitorUnits.megabytes,
            activityDot: true,
          );
      expect(
        container.read(appMonitorLookControllerProvider),
        AppMonitorLook(skin: AppMonitorSkin.custom, custom: own),
      );
      container.dispose();

      container = await build();
      expect(
        container.read(appMonitorLookControllerProvider),
        AppMonitorLook(skin: AppMonitorSkin.custom, custom: own),
      );
    });

    test(
      'a preset worn for a while leaves the own table to come back to',
      () async {
        final look = container.read(appMonitorLookControllerProvider.notifier);
        await look.edit((table) => table.copyWith(grouped: true));
        final own = container.read(appMonitorLookControllerProvider).custom;

        await look.setSkin(AppMonitorSkin.classic);
        expect(
          container.read(appMonitorLookControllerProvider).table,
          AppMonitorTable.classicPreset,
        );
        await look.setSkin(AppMonitorSkin.custom);
        expect(container.read(appMonitorLookControllerProvider).table, own);
      },
    );
  });

  test('the rates stand ahead of the amounts only when asked', () {
    const table = AppMonitorTable.classicPreset;
    expect(table.ordered, [
      AppMonitorColumn.received,
      AppMonitorColumn.sent,
      AppMonitorColumn.rate,
    ]);
    expect(table.copyWith(ratesFirst: true).ordered, [
      AppMonitorColumn.rate,
      AppMonitorColumn.received,
      AppMonitorColumn.sent,
    ]);
    expect(table.toggled(AppMonitorColumn.rate, on: false).ordered, [
      AppMonitorColumn.received,
      AppMonitorColumn.sent,
    ]);
  });
}
