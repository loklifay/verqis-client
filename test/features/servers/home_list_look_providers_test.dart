import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/settings/home_list_look.dart';
import 'package:verqis_client/domain/settings/server_list_look.dart';
import 'package:verqis_client/features/servers/home_list_look_providers.dart';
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

  group('the look of the dropdown on home', () {
    test('a new installation keeps the classic dropdown with the figure', () {
      expect(
        container.read(homeListLookControllerProvider),
        const HomeListLook(),
      );
      expect(const HomeListLook().skin, HomeListSkin.classic);
      expect(const HomeListLook().pingStyle, PingStyle.figure);
      expect(const HomeListLook().folders, HomeListFolders.active);
    });

    test('every choice survives a restart of the container', () async {
      final look = container.read(homeListLookControllerProvider.notifier);
      await look.setSkin(HomeListSkin.railDense);
      await look.setPingStyle(PingStyle.bars);
      await look.setTintedFigure(true);
      await look.setFolders(HomeListFolders.remembered);
      await look.setShowAddress(false);
      await look.setStatusDot(false);
      await look.setProtocolColumn(false);
      await look.setRegionChips(false);
      await look.setHeight(HomeListHeight.tall);
      await look.setRailLabels(true);
      await look.setBacking(HomeListBacking.glass);
      container.dispose();

      container = await build();
      expect(
        container.read(homeListLookControllerProvider),
        const HomeListLook(
          skin: HomeListSkin.railDense,
          pingStyle: PingStyle.bars,
          tintedFigure: true,
          folders: HomeListFolders.remembered,
          showAddress: false,
          statusDot: false,
          protocolColumn: false,
          regionChips: false,
          height: HomeListHeight.tall,
          railLabels: true,
          backing: HomeListBacking.glass,
        ),
      );
    });

    test('the look is reset with the settings, the open folders are not', () {
      expect(
        resettablePreferenceKeys.containsAll(homeListLookPreferenceKeys),
        isTrue,
      );
      expect(
        resettablePreferenceKeys.intersection(homeListStatePreferenceKeys),
        isEmpty,
      );
    });

    test('a skin offers only the choices it draws', () {
      const rail = HomeListLook(skin: HomeListSkin.rail);
      expect(rail.drawsFolderRows, isFalse);
      expect(rail.drawsAddress, isTrue);
      expect(rail.drawsProtocolColumn, isFalse);

      const dense = HomeListLook(skin: HomeListSkin.dense);
      expect(dense.drawsAddress, isFalse);
      expect(dense.drawsProtocolColumn, isTrue);
      expect(dense.drawsRailLabels, isFalse);

      const borrowed = HomeListLook(skin: HomeListSkin.serverList);
      expect(borrowed.drawsPing, isFalse);
      expect(borrowed.drawsFolderRows, isTrue);
      expect(const HomeListLook(pingStyle: PingStyle.bars).drawsTint, isFalse);
    });
  });

  group('the folders the dropdown remembers', () {
    test('the set it was closed with stays after a restart', () async {
      await container
          .read(homeListOpenFoldersControllerProvider.notifier)
          .remember({'work', 'home'});
      container.dispose();

      container = await build();
      expect(container.read(homeListOpenFoldersControllerProvider), {
        'work',
        'home',
      });
    });
  });
}
