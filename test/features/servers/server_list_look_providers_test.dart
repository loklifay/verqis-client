import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/settings/server_list_look.dart';
import 'package:verqis_client/features/servers/server_list_look_providers.dart';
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

  group('the look of the server list', () {
    test('a new installation has the standard rows and no card', () {
      expect(
        container.read(serverListLookControllerProvider),
        const ServerListLook(),
      );
      expect(const ServerListLook().activeCard, isFalse);
      expect(const ServerListLook().pingStyle, PingStyle.mixed);
    });

    test('every choice survives a restart of the container', () async {
      final look = container.read(serverListLookControllerProvider.notifier);
      await look.setSkin(ServerListSkin.compact);
      await look.setPingStyle(PingStyle.bars);
      await look.setTintedFigure(true);
      await look.setUsageBar(false);
      await look.setActiveCard(true);
      await look.setJumpToActive(false);
      await look.setStatusDot(false);
      await look.setDividers(true);
      await look.setShowAddress(false);
      await look.setByPing(true);
      container.dispose();

      container = await build();
      expect(
        container.read(serverListLookControllerProvider),
        const ServerListLook(
          skin: ServerListSkin.compact,
          pingStyle: PingStyle.bars,
          tintedFigure: true,
          usageBar: false,
          activeCard: true,
          jumpToActive: false,
          statusDot: false,
          dividers: true,
          showAddress: false,
          byPing: true,
        ),
      );
    });

    test('the look is reset with the settings, the open folders are not', () {
      expect(
        resettablePreferenceKeys.containsAll(serverListLookPreferenceKeys),
        isTrue,
      );
      expect(
        resettablePreferenceKeys.intersection(serverListStatePreferenceKeys),
        isEmpty,
      );
    });
  });

  group('the folders open in place', () {
    test('a folder toggled open stays open after a restart', () async {
      final folders = container.read(openFoldersControllerProvider.notifier);
      await folders.toggle('work');
      await folders.toggle('home');
      await folders.toggle('home');
      container.dispose();

      container = await build();
      expect(container.read(openFoldersControllerProvider), {'work'});
    });
  });
}
