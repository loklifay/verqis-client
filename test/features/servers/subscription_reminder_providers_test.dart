import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/desktop/desktop_providers.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/storage/servers_repository.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/domain/server/subscription_reminders.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/servers/subscription_reminder_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';

import '../../app/desktop/fake_desktop.dart';

/// Android keeps them for its alarm, the desktop answers null.
final class _RemindersChannel extends SystemChannelDefaults {
  _RemindersChannel({required this.keeps});

  final bool keeps;
  final List<List<SubscriptionReminder>> handed = [];

  /// Those no notification may show, named at the next hand-over alone.
  Set<ReminderStage> missed = {};

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<List<String>?> setSubscriptionReminders(
    List<SubscriptionReminder> reminders,
  ) async {
    handed.add(reminders);
    if (!keeps) return null;
    final left = missed;
    missed = {};
    return [
      for (final reminder in reminders)
        if (left.contains(reminder.stage)) reminder.key,
    ];
  }
}

final class _Servers extends ServersController {
  _Servers(this.expire);

  final DateTime expire;

  @override
  Future<ServersState> build() async => ServersState(
    snapshot: ServersSnapshot(
      servers: const [],
      catalog: ServerCatalog([
        GroupEntry(
          ServerGroup(
            id: 'g1',
            name: 'Provider',
            source: SubscriptionSource(
              url: 'https://panel.example/s',
              arrival: SubscriptionArrival(
                usage: SubscriptionUsage(expire: expire),
              ),
            ),
          ),
        ),
      ]),
    ),
  );
}

Future<void> _reopenWindow() async {
  final binding = TestWidgetsFlutterBinding.instance;
  for (final state in const [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    binding.handleAppLifecycleStateChanged(state);
  }
  await pumpEventQueue();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeDesktopTray tray;

  Future<ProviderContainer> containerWith(_RemindersChannel channel) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        systemChannelProvider.overrideWithValue(channel),
        desktopTrayProvider.overrideWithValue(tray),
        serversControllerProvider.overrideWith(
          () => _Servers(DateTime.now().add(const Duration(days: 2))),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(subscriptionRemindersProvider, (_, _) {});
    await container.read(serversControllerProvider.future);
    await pumpEventQueue();
    return container;
  }

  setUp(() => tray = FakeDesktopTray());
  tearDown(() => tray.dispose());

  group('subscription reminders', () {
    test('on the desktop one due comes out of the tray once', () async {
      final container = await containerWith(_RemindersChannel(keeps: false));
      final due = container.read(subscriptionRemindersProvider);
      expect(due.map((reminder) => reminder.stage), [ReminderStage.threeDays]);

      await container
          .read(subscriptionRemindersProvider.notifier)
          .announce(due.single, title: 'Verqis', text: 'Ends soon');

      expect(tray.notices, [(title: 'Verqis', text: 'Ends soon')]);
      expect(container.read(subscriptionRemindersProvider), isEmpty);
      container.invalidate(subscriptionRemindersProvider);
      await pumpEventQueue();
      expect(container.read(subscriptionRemindersProvider), isEmpty);
    });

    test('without a tray icon the window says it', () async {
      tray.shows = false;
      final container = await containerWith(_RemindersChannel(keeps: false));
      final due = container.read(subscriptionRemindersProvider).single;

      await container
          .read(subscriptionRemindersProvider.notifier)
          .announce(due, title: 'Verqis', text: 'Ends soon');

      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        ['Ends soon'],
      );
    });

    test('on Android the alarm takes them all and the window none', () async {
      final channel = _RemindersChannel(keeps: true);
      final container = await containerWith(channel);

      expect(container.read(subscriptionRemindersProvider), isEmpty);
      expect(channel.handed.last.map((reminder) => reminder.stage), [
        ReminderStage.day,
        ReminderStage.ended,
        ReminderStage.threeDays,
      ]);
    });

    test(
      'one Android could not notify of is said by the window once',
      () async {
        tray.shows = false;
        final channel = _RemindersChannel(keeps: true);
        final container = await containerWith(channel);
        final reminders = container.read(
          subscriptionRemindersProvider.notifier,
        );

        channel.missed = {ReminderStage.threeDays};
        await _reopenWindow();
        final due = container.read(subscriptionRemindersProvider).single;
        expect(due.stage, ReminderStage.threeDays);
        await _reopenWindow();
        expect(container.read(subscriptionRemindersProvider), [due]);

        await reminders.announce(due, title: 'Verqis', text: 'Ends soon');
        await _reopenWindow();

        expect(container.read(subscriptionRemindersProvider), isEmpty);
        expect(
          container
              .read(toastQueueProvider)
              .visible
              .map((toast) => toast.title),
          ['Ends soon'],
        );
      },
    );

    test('switched off, one left to the window is not said', () async {
      final channel = _RemindersChannel(keeps: true)
        ..missed = {ReminderStage.threeDays};
      final container = await containerWith(channel);
      expect(container.read(subscriptionRemindersProvider), hasLength(1));

      await container
          .read(subscriptionRemindersControllerProvider.notifier)
          .set(enabled: false);
      container.read(subscriptionRemindersProvider);
      await pumpEventQueue();

      expect(container.read(subscriptionRemindersProvider), isEmpty);
    });

    test('switched off, none are handed on', () async {
      final channel = _RemindersChannel(keeps: true);
      final container = await containerWith(channel);

      await container
          .read(subscriptionRemindersControllerProvider.notifier)
          .set(enabled: false);
      container.read(subscriptionRemindersProvider);
      await pumpEventQueue();

      expect(channel.handed.last, isEmpty);
    });
  });
}
