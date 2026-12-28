import 'dart:convert';

import 'dart:async';

import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/install_foreground.dart';
import 'package:verqis_client/data/install/install_record.dart';
import 'package:verqis_client/data/install/install_step.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/features/setup/setup_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/install/recording_install_foreground.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';

const InstallNotice _notice = InstallNotice(
  title: 'Installing',
  running: 'Running',
  failed: 'Failed',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferencesWithCache preferences;

  Future<ProviderContainer> boot({
    List<FakeSshSession> sessions = const [],
    InstallForeground? foreground,
    Future<SecureStore> Function()? knownHosts,
  }) async {
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final dialled = sessions.iterator;
    return ProviderContainer(
      retry: (retryCount, error) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestStores().overrides,
        if (knownHosts != null)
          knownHostsRepositoryProvider.overrideWith(
            (ref) async => KnownHostsRepository(await knownHosts()),
          ),
        installForegroundProvider.overrideWithValue(
          foreground ?? RecordingInstallForeground(),
        ),
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(({
          required String hostName,
          required credentials,
          checkHostKey,
        }) async {
          if (!dialled.moveNext()) fail('one connection too many');
          await checkHostKey?.admit(hostName, 'ssh-ed25519', 'SHA256:key');
          return dialled.current;
        }),
      ],
    );
  }

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('a launch with no note has nothing to say', () async {
    final container = await boot();
    addTearDown(container.dispose);

    expect(container.read(installControllerProvider).job, isNull);
  });

  test(
    'a note left by a run that vanished comes back as interrupted',
    () async {
      var container = await boot();
      await preferences.setString(
        installRecordKey,
        jsonEncode(
          const InstallRecord(
            wireName: 'amnezia-awg',
            hostName: '203.0.113.10',
          ).toJson(),
        ),
      );
      container.dispose();

      container = await boot();
      addTearDown(container.dispose);
      final activity = container.read(installControllerProvider);

      expect(activity.progress, isA<InstallInterrupted>());
      expect(activity.job?.hostName, '203.0.113.10');
      expect(activity.job?.target, isA<ProtocolInstall>());
    },
  );

  test('the note is spent when it is read', () async {
    var container = await boot();
    await preferences.setString(
      installRecordKey,
      jsonEncode(
        const InstallRecord(
          wireName: 'amnezia-sftp',
          hostName: '203.0.113.10',
        ).toJson(),
      ),
    );
    container.dispose();

    container = await boot();
    expect(container.read(installControllerProvider).job, isNotNull);
    await Future<void>.delayed(Duration.zero);
    container.dispose();

    container = await boot();
    addTearDown(container.dispose);
    expect(container.read(installControllerProvider).job, isNull);
  });

  test('a retry asked while the failed run still closes keeps its own note and '
      'notice', () async {
    final closing = Completer<void>();
    final failing = FakeSshSession()
      ..failWith(RegExp('.'), const SshFailure(SshFailureReason.connectionLost))
      ..closing = closing.future;
    final working = Completer<void>();
    final retried = FakeSshSession()..hold(RegExp('.'), working.future);
    final foreground = RecordingInstallForeground();
    final container = await boot(
      sessions: [failing, retried],
      foreground: foreground,
    );
    addTearDown(container.dispose);
    final controller = container.read(installControllerProvider.notifier);

    final first = controller.install(
      const SetupDraft(hostName: '203.0.113.10', secret: 'password'),
      _notice,
    );
    while (container.read(installControllerProvider).progress
        is! InstallFailed) {
      await pumpEventQueue();
    }
    final retry = controller.retry();
    await pumpEventQueue();
    closing.complete();
    await first;
    await pumpEventQueue();

    expect(container.read(installControllerProvider).isRunning, isTrue);
    expect(preferences.getString(installRecordKey), isNotNull);
    expect(foreground.held, isTrue);

    working.complete();
    await retry;
  });

  group('known hosts that cannot be asked take the note and the notice '
      'with them', () {
    const draft = SetupDraft(hostName: '203.0.113.10', secret: 'password');
    const unreadable = StorageFailure(StorageFailureReason.unreadable);

    for (final (name, knownHosts) in <(String, Future<SecureStore> Function())>[
      ('unread', () async => InMemorySecureStore(loadFailure: unreadable)),
      ('unopened', () async => throw unreadable),
    ]) {
      test(name, () async {
        final foreground = RecordingInstallForeground();
        final container = await boot(
          sessions: [FakeSshSession()],
          foreground: foreground,
          knownHosts: knownHosts,
        );
        addTearDown(container.dispose);

        await container
            .read(installControllerProvider.notifier)
            .install(draft, _notice);

        expect(
          container.read(installControllerProvider).progress,
          isA<InstallFailed>().having(
            (failed) => failed.failure,
            'failure',
            unreadable,
          ),
        );
        expect(foreground.shown, hasLength(1));
        expect(foreground.held, isFalse);
        expect(foreground.failedWith, _notice.failed);
        expect(preferences.getString(installRecordKey), isNull);
      });
    }

    test('unopened by something the app has no name for', () async {
      final foreground = RecordingInstallForeground();
      final container = await boot(
        foreground: foreground,
        knownHosts: () async => throw StateError('no directory'),
      );
      addTearDown(container.dispose);

      await container
          .read(installControllerProvider.notifier)
          .install(draft, _notice);

      final activity = container.read(installControllerProvider);
      expect(
        activity.progress,
        isA<InstallFailed>().having(
          (failed) => failed.failure,
          'failure',
          const PlatformFailure(PlatformFailureReason.unexpected),
        ),
      );
      expect(activity.isRunning, isFalse);
      expect(foreground.shown, hasLength(1));
      expect(foreground.held, isFalse);
      expect(foreground.failedWith, _notice.failed);
      expect(preferences.getString(installRecordKey), isNull);
    });
  });

  test(
    'a note about a container this build does not know is ignored',
    () async {
      var container = await boot();
      await preferences.setString(
        installRecordKey,
        jsonEncode(
          const InstallRecord(
            wireName: 'amnezia-something-else',
            hostName: '203.0.113.10',
          ).toJson(),
        ),
      );
      container.dispose();

      container = await boot();
      addTearDown(container.dispose);

      expect(container.read(installControllerProvider).job, isNull);
    },
  );
}
