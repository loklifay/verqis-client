import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/commands/command_shortcuts.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';

final class _AppShortcutsChannel extends SystemChannelDefaults {
  final List<(String, String, String, String)> pinned = [];
  bool accepts = true;

  @override
  Future<bool> pinOpenAppShortcut(
    String id,
    String serverId,
    String packageName,
    String label,
  ) async {
    pinned.add((id, serverId, packageName, label));
    return accepts;
  }

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;
}

const Server _server = Server(
  id: 'a',
  name: 'Home',
  hostName: '198.51.100.7',
  containers: [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _AppShortcutsChannel channel;
  late ProviderContainer container;

  /// Pins the application once from a widget, which is where a menu has its ref.
  Future<void> pin(
    WidgetTester tester, {
    Server? active = _server,
    TrafficPolicy? policy,
    Map<String, List<InstalledApp>> uidGroups = const {},
  }) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    await preferences.setString(languageKey, 'en');
    channel = _AppShortcutsChannel();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          systemChannelProvider.overrideWithValue(channel),
          uidGroupsProvider.overrideWithValue(uidGroups),
          activeServerProvider.overrideWithValue(active),
          activeTrafficPolicyProvider.overrideWithValue(
            policy ?? TrafficPolicy(),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => unawaited(
                pinOpenAppShortcut(
                  ref,
                  AppLocalizations.of(context),
                  packageName: 'com.example.office',
                  label: 'Office',
                ),
              ),
              child: const Text('Pin'),
            ),
          ),
        ),
      ),
    );
    container = ProviderScope.containerOf(tester.element(find.text('Pin')));
    await tester.tap(find.text('Pin'));
    await tester.pump();
  }

  List<String> toasts() => [
    for (final toast in container.read(toastQueueProvider).visible) toast.title,
  ];

  String? description() =>
      container.read(toastQueueProvider).visible.single.description;

  group('pinOpenAppShortcut', () {
    testWidgets('pins the application with the server chosen now', (
      tester,
    ) async {
      await pin(tester);

      expect(channel.pinned, [
        (
          openAppShortcutId('a', 'com.example.office'),
          'a',
          'com.example.office',
          'Office',
        ),
      ]);
      expect(toasts(), ['Offered to the launcher']);
      expect(
        description(),
        isNot('The app is outside the tunnel and will open without it'),
      );
    });

    testWidgets('warns when the application is outside the tunnel', (
      tester,
    ) async {
      await pin(
        tester,
        policy: TrafficPolicy(
          appsEnabled: true,
          appsMode: AppsMode.allExceptListed,
          appPackages: const ['com.example.office'],
        ),
      );

      expect(channel.pinned, hasLength(1));
      expect(toasts(), ['Offered to the launcher']);
      expect(
        description(),
        'The app is outside the tunnel and will open without it',
      );
    });

    testWidgets('warns of an application another package of its uid keeps '
        'outside', (tester) async {
      InstalledApp app(String package) => InstalledApp(
        packageName: package,
        name: null,
        hasIcon: false,
        isLaunchable: true,
        isSystem: false,
      );
      await pin(
        tester,
        policy: TrafficPolicy(
          appsEnabled: true,
          appsMode: AppsMode.allExceptListed,
          appPackages: const ['com.example.mail'],
        ),
        uidGroups: {
          'com.example.office': [
            app('com.example.office'),
            app('com.example.mail'),
          ],
        },
      );

      expect(
        description(),
        'The app is outside the tunnel and will open without it',
      );
    });

    testWidgets('says so when no server is there to connect to', (
      tester,
    ) async {
      await pin(tester, active: null);

      expect(channel.pinned, isEmpty);
      expect(toasts(), ['No server to connect to']);
    });

    testWidgets('does not call a refusal of the launcher a shortcut added', (
      tester,
    ) async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      await pin(tester);
      channel.accepts = false;
      await tester.tap(find.text('Pin'));
      await tester.pump();

      expect(toasts().last, isNot('Offered to the launcher'));
    });
  });

  test('a shortcut is one per application and server', () {
    expect(
      openAppShortcutId('a', 'com.example.office'),
      isNot(openAppShortcutId('b', 'com.example.office')),
    );
    expect(
      openAppShortcutId('a', 'com.example.office'),
      isNot(openAppShortcutId('a', 'com.example.mail')),
    );
  });
}
