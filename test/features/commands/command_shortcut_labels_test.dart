import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/storage/servers_repository.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/features/commands/command_shortcut_labels.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';

final class _ShortcutsChannel extends SystemChannelDefaults {
  final List<Map<String, String>> told = [];
  bool renames = true;

  /// Holds the next rename until completed.
  Completer<void>? renaming;

  @override
  Future<bool> renameCommandShortcuts(Map<String, String> labels) async {
    told.add(labels);
    await renaming?.future;
    return renames;
  }

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;
}

final class _Servers extends ServersController {
  @override
  Future<ServersState> build() async => ServersState(
    snapshot: ServersSnapshot(
      servers: const [
        Server(
          id: 'a',
          name: '198.51.100.7',
          hostName: '198.51.100.7',
          containers: [],
        ),
        Server(id: 'b', name: 'Home', hostName: '198.51.100.8', containers: []),
        Server(
          id: 'c',
          name: 'Netherlands',
          hostName: '198.51.100.9',
          containers: [],
        ),
      ],
      catalog: const ServerCatalog([
        ServerEntry('a'),
        ServerEntry('b'),
        GroupEntry(
          ServerGroup(
            id: 'g1',
            name: 'Provider',
            serverIds: ['c'],
            source: SubscriptionSource(url: 'https://panel.example/s'),
          ),
        ),
      ]),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const names = {
    'server.a': '198.51.100.7',
    'server.b': 'Home',
    'server.c': 'Netherlands',
  };

  late _ShortcutsChannel channel;
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    await preferences.setString(languageKey, 'en');
    channel = _ShortcutsChannel();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        systemChannelProvider.overrideWithValue(channel),
        commandShortcutLabelsKeptProvider.overrideWithValue(true),
        serversControllerProvider.overrideWith(_Servers.new),
      ],
    );
    container.listen(commandShortcutLabelsProvider, (_, _) {});
    await container.read(serversControllerProvider.future);
    await pumpEventQueue();
  });

  tearDown(() => container.dispose());

  Future<void> hide(Set<PrivacyCategory> categories) async {
    final privacy = container.read(privacyControllerProvider.notifier);
    await privacy.setCategories(categories);
    await privacy.setEnabled(enabled: true);
    await pumpEventQueue();
  }

  test('a start tells the names as they are', () {
    expect(channel.told, [names]);
  });

  for (final (category, id) in const [
    (PrivacyCategory.addresses, 'server.a'),
    (PrivacyCategory.names, 'server.b'),
    (PrivacyCategory.subscriptionServerNames, 'server.c'),
  ]) {
    test('hiding ${category.name} covers $id alone', () async {
      await hide({category});

      expect(channel.told.last, {...names, id: 'Verqis server'});
    });
  }

  test('the names come back with the mode off', () async {
    await hide({PrivacyCategory.names});

    await container
        .read(privacyControllerProvider.notifier)
        .setEnabled(enabled: false);
    await pumpEventQueue();

    expect(channel.told.last, names);
  });

  test('only the newest labels follow a slow rename', () async {
    channel.renaming = Completer();
    await hide({PrivacyCategory.names});
    final told = channel.told.length;
    await hide({PrivacyCategory.addresses});
    await hide({});
    expect(channel.told, hasLength(told));

    channel.renaming?.complete();
    await pumpEventQueue();

    expect(channel.told.skip(told), [names]);
  });

  test('a launcher that kept the names is said to have', () async {
    channel.renames = false;

    await hide({PrivacyCategory.names});

    expect(
      container.read(toastQueueProvider).visible.map((toast) => toast.title),
      ['Home screen shortcuts kept their former names'],
    );
  });
}
