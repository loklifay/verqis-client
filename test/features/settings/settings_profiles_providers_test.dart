import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/backup/backup_repository.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/settings/settings_profiles_codec.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/domain/settings/settings_profile.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/settings/backup_restore_providers.dart';
import 'package:verqis_client/features/settings/section_reset_providers.dart';
import 'package:verqis_client/features/settings/settings_profiles_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

final class _SlowStore implements SecureStore {
  _SlowStore(Map<String, Object?> entries)
    : memory = InMemorySecureStore(entries: entries);

  final InMemorySecureStore memory;

  /// Set, a document already read waits for it.
  Completer<void>? held;

  @override
  Future<Result<Map<String, Object?>>> load() async {
    final read = await memory.load();
    await held?.future;
    return read;
  }

  @override
  Future<Result<void>> save(Map<String, Object?> entries) =>
      memory.save(entries);

  @override
  Future<Result<Map<String, Object?>>> update(
    Map<String, Object?>? Function(Map<String, Object?> entries) change,
  ) => memory.update(change);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTunnelChannel channel;
  late _SlowStore store;
  late ProviderContainer container;

  Map<String, Object?> documentOf(String id) => storedProfilesDocument(
    SettingsProfiles(
      profiles: [
        SettingsProfile(id: id, name: id, network: const SessionNetwork()),
      ],
    ),
  );

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    store = _SlowStore(documentOf('work'));
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    await preferences.setBool(profilesEnabledKey, true);
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(settingsProfiles: store).overrides,
      ],
    );
    await container.read(settingsProfilesControllerProvider.future);
    container.read(editedProfileIdProvider.notifier).edit('work');
  });

  tearDown(() async {
    await pumpEventQueue();
    container.dispose();
    await channel.dispose();
  });

  Future<void> reread() async {
    container.invalidate(settingsProfilesControllerProvider);
    await container.read(settingsProfilesControllerProvider.future);
  }

  Future<void> expectStandardEdited() async {
    expect(container.read(editedProfileIdProvider), isNull);
    final set = await container
        .read(editedSessionNetworkProvider.notifier)
        .setMtu(1300);
    expect(set, isA<Success<void>>());
    expect(container.read(mtuControllerProvider), 1300);
  }

  group('a profile gone while the screens edit it gives way to the '
      'standard settings', () {
    test('after a reset', () async {
      await container.read(sectionResetProvider.notifier).reset({
        BackupSection.profiles,
      });

      await expectStandardEdited();
    });

    test('after a backup without it replaced the document', () async {
      final restored = await container
          .read(backupRestoreProvider.notifier)
          .restore(documentOf('other'), (
            replace: true,
            sections: {BackupSection.profiles},
            keepRule: null,
          ), into: const RuleGroup(id: 'imported', name: 'Imported'));

      expect(restored, isA<Success<int>>());
      await expectStandardEdited();
    });
  });

  test('a profile still there stays the one edited', () async {
    await reread();

    expect(container.read(editedProfileIdProvider), 'work');
  });

  test('a document that did not read leaves the choice alone', () async {
    store.memory.loadFailure = const StorageFailure(
      StorageFailureReason.unreadable,
    );
    await reread();

    expect(container.read(editedProfileIdProvider), 'work');
  });

  test('a profile created and chosen during a reading stays chosen', () async {
    final held = store.held = Completer<void>();
    container.invalidate(settingsProfilesControllerProvider);
    final read = container.read(settingsProfilesControllerProvider.future);
    await pumpEventQueue();

    final created = await container
        .read(settingsProfilesControllerProvider.notifier)
        .create('New');
    final id = (created as Success<SettingsProfile>).value.id;
    container.read(editedProfileIdProvider.notifier).edit(id);
    store.held = null;
    held.complete();
    await read;
    await pumpEventQueue();

    expect(container.read(editedProfileIdProvider), id);
    expect(container.read(editedSettingsProfileProvider)?.name, 'New');
  });
}
