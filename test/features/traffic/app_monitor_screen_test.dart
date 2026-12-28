import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/traffic/app_traffic.dart';
import 'package:verqis_client/domain/settings/app_monitor_look.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/traffic/app_monitor_look_providers.dart';
import 'package:verqis_client/features/traffic/app_monitor_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/format/byte_rate.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const String _chat = r'C:\Apps\chat.exe';
const String _browser = r'C:\Apps\browser.exe';

final class _OneProgram implements AppTrafficSource {
  bool sandboxed = false;
  int reads = 0;
  int accessAsked = 0;
  AppTrafficOwner? owner;

  /// Counted beside the chat program.
  List<AppTrafficCount> others = [];

  @override
  Duration period = const Duration(hours: 1);

  @override
  Future<bool> needsAccess() async {
    accessAsked++;
    return false;
  }

  @override
  Future<bool> requestAccess() async => false;

  @override
  Future<AppTrafficReading> read() async {
    reads++;
    return AppTrafficReading(
      since: DateTime(2026, 10, 23),
      counts: [
        AppTrafficCount(
          owner:
              owner ??
              ProgramOwner(path: _chat, name: 'chat.exe', sandboxed: sandboxed),
          received: 2048,
          sent: 512,
        ),
        ...others,
      ],
    );
  }
}

final class _NoApps extends SystemChannelDefaults {
  final List<String> shown = [];
  List<InstalledApp> installed = const [];

  @override
  Future<bool> showApp(String app) async {
    shown.add(app);
    return true;
  }

  @override
  Future<List<InstalledApp>> installedApps() async => installed;

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;
}

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late _OneProgram source;
  late _NoApps system;
  late bool onDesktop;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    channel = FakeTunnelChannel();
    source = _OneProgram();
    system = _NoApps();
    onDesktop = true;
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores().overrides,
        onDesktopHostProvider.overrideWith((ref) => onDesktop),
        systemChannelProvider.overrideWithValue(system),
        appTrafficSourceProvider.overrideWithValue(source),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pump(WidgetTester tester, {double width = 1200}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.appMonitor);
    await tester.pumpAndSettle();
  }

  // The binding looks for the monitor's timer before any tear-down runs.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    container.dispose();
  }

  testWidgets('a program is sent outside the tunnel from its row', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text('chat.exe'), findsOneWidget);
    expect(find.text('Tunnel'), findsOneWidget);
    expect(
      find.text(
        'Splitting by application is off: it will be turned on as '
        '«All but the chosen».',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('chat.exe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send outside the tunnel'));
    await tester.pumpAndSettle();

    final policy = await container.read(trafficPolicyControllerProvider.future);
    expect(policy.appsEnabled, isTrue);
    expect(policy.appsMode, AppsMode.allExceptListed);
    expect(policy.appPaths, [_chat]);
    expect(find.text('Outside'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('an empty «only these» list says what its first app does', (
    tester,
  ) async {
    final controller = container.read(trafficPolicyControllerProvider.notifier);
    await controller.setAppsEnabled(enabled: true);
    await controller.setAppsMode(AppsMode.onlyListed);
    await pump(tester);

    expect(find.text('Tunnel'), findsOneWidget);
    expect(
      find.text(
        'Splitting by application is off: it will be turned on as '
        '«All but the chosen».',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('chat.exe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send outside the tunnel'));
    await tester.pumpAndSettle();

    expect(find.text('Outside'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a window closed into the tray stops asking, and asks again '
      'once it is back', (tester) async {
    source.period = const Duration(seconds: 1);
    await pump(tester);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    final hidden = source.reads;
    await tester.pump(const Duration(seconds: 5));
    expect(source.reads, hidden);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(source.reads, hidden + 1);
    await leave(tester);
  });

  testWidgets('coming back keeps the pause the system needs between two '
      'readings, and looks at the access at once', (tester) async {
    source.period = const Duration(seconds: 16);
    await pump(tester);
    final monitor = container.read(appMonitorProvider.notifier);
    Future<void> away(Duration time) async {
      monitor.setVisible(visible: false);
      await tester.pump(time);
      monitor.setVisible(visible: true);
      await tester.pump();
    }

    await tester.pump(const Duration(seconds: 16));
    final first = source.reads;
    final asked = source.accessAsked;

    await away(const Duration(seconds: 8));
    expect(source.reads, first);
    expect(source.accessAsked, asked + 1);

    await tester.pump(const Duration(seconds: 8));
    expect(source.reads, first + 1, reason: '16 seconds after the first');

    await away(const Duration(seconds: 20));
    expect(source.reads, first + 2, reason: 'a reading was due long ago');

    await tester.pump(const Duration(seconds: 15));
    expect(source.reads, first + 2);
    await tester.pump(const Duration(seconds: 1));
    expect(source.reads, first + 3);
    await leave(tester);
  });

  testWidgets('a listed program is taken off the list', (tester) async {
    await container.read(trafficPolicyControllerProvider.future);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .listApp(_chat, onDesktop: true);
    await pump(tester);

    await tester.tap(find.text('chat.exe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take off the list'));
    await tester.pumpAndSettle();

    final policy = await container.read(trafficPolicyControllerProvider.future);
    expect(policy.appPaths, isEmpty);
    await leave(tester);
  });

  group('packages of one Android uid', () {
    InstalledApp app(String package, String name, {bool launchable = true}) =>
        InstalledApp(
          packageName: package,
          name: name,
          hasIcon: false,
          isLaunchable: launchable,
          isSystem: false,
          uid: 10300,
        );

    Future<TrafficPolicy> under(AppsMode mode) async {
      onDesktop = false;
      source.owner = const UidOwner(10300);
      system.installed = [
        app('org.example.chat', 'Chat'),
        app('org.example.helper', 'Helper', launchable: false),
      ];
      final controller = container.read(
        trafficPolicyControllerProvider.notifier,
      );
      await controller.setAppsEnabled(enabled: true);
      await controller.setAppsMode(mode);
      await controller.setAppPackages(['org.example.helper', 'org.other']);
      return container.read(trafficPolicyControllerProvider.future);
    }

    testWidgets('go through the tunnel as the listed one does, and leave it '
        'together', (tester) async {
      await under(AppsMode.onlyListed);
      await pump(tester);
      expect(find.text('Tunnel'), findsOneWidget);

      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Goes as the chosen Helper'), findsOneWidget);
      await tester.tap(find.text('Take off the list'));
      await tester.pumpAndSettle();

      final policy = await container.read(
        trafficPolicyControllerProvider.future,
      );
      expect(policy.appPackages, ['org.other']);
      expect(find.text('Outside'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('stay outside as the listed one does', (tester) async {
      await under(AppsMode.allExceptListed);
      await pump(tester);

      expect(find.text('Outside'), findsOneWidget);
      await tester.tap(find.text('Route'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tunnel').last);
      await tester.pumpAndSettle();
      expect(find.text('Chat'), findsNothing);
      await leave(tester);
    });
  });

  testWidgets('a sandboxed program says why it offers nothing', (tester) async {
    source.sandboxed = true;
    await pump(tester);

    expect(find.text('Not split'), findsOneWidget);
    await tester.tap(find.text('chat.exe'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Flatpak and Snap programs are not split'),
      findsOneWidget,
    );
    expect(find.text('Send outside the tunnel'), findsNothing);
    await leave(tester);
  });

  testWidgets('a program is copied by name and path and shown in its folder', (
    tester,
  ) async {
    final copied = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await pump(tester);

    for (final item in ['Copy the name', 'Copy the path', 'Show in folder']) {
      await tester.tap(find.text('chat.exe'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    expect(copied, ['chat.exe', _chat]);
    expect(system.shown, [_chat]);
    await leave(tester);
  });

  testWidgets('a wide window names its columns', (tester) async {
    await pump(tester);
    expect(find.text('Received'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a narrow window has no column heads', (tester) async {
    await pump(tester, width: 400);

    expect(find.text('chat.exe'), findsOneWidget);
    expect(find.text('Received'), findsNothing);
    expect(find.textContaining('Through the tunnel'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('the route filter leaves out what takes the other route', (
    tester,
  ) async {
    await pump(tester);

    await tester.tap(find.text('Route'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Outside'));
    await tester.pumpAndSettle();

    expect(find.text('chat.exe'), findsNothing);
    expect(find.text('Nothing found'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a head sorts by its column, and a second press turns the '
      'order round', (tester) async {
    source.others = [
      AppTrafficCount(
        owner: const ProgramOwner(path: _browser, name: 'browser.exe'),
        received: 100,
        sent: 100,
      ),
    ];
    await pump(tester);
    double top(String name) => tester.getTopLeft(find.text(name)).dy;
    expect(top('chat.exe'), lessThan(top('browser.exe')));

    await tester.tap(find.text('Total'));
    await tester.pumpAndSettle();
    expect(top('browser.exe'), lessThan(top('chat.exe')));

    await tester.tap(find.text('Application'));
    await tester.pumpAndSettle();
    expect(top('browser.exe'), lessThan(top('chat.exe')));
    await tester.tap(find.text('Application'));
    await tester.pumpAndSettle();
    expect(top('chat.exe'), lessThan(top('browser.exe')));
    await leave(tester);
  });

  testWidgets('the search leaves what has the query in its name or path', (
    tester,
  ) async {
    source.others = [
      AppTrafficCount(
        owner: const ProgramOwner(path: _browser, name: 'browser.exe'),
        received: 100,
        sent: 100,
      ),
    ];
    await pump(tester);

    await tester.enterText(find.byType(TextField), 'BROW');
    await tester.pumpAndSettle();
    expect(find.text('browser.exe'), findsOneWidget);
    expect(find.text('chat.exe'), findsNothing);

    await tester.enterText(find.byType(TextField), 'nowhere');
    await tester.pumpAndSettle();
    expect(find.text('Nothing found'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('the switch of a row sends a program outside the tunnel', (
    tester,
  ) async {
    await container
        .read(appMonitorLookControllerProvider.notifier)
        .setSkin(AppMonitorSkin.speedFirst);
    await pump(tester);

    expect(find.byType(AppSwitch), findsOneWidget);
    await tester.tap(find.byType(AppSwitch));
    await tester.pumpAndSettle();

    final policy = await container.read(trafficPolicyControllerProvider.future);
    expect(policy.appPaths, [_chat]);
    expect(tester.widget<AppSwitch>(find.byType(AppSwitch)).value, isFalse);
    await leave(tester);
  });

  testWidgets('the last program of «only these» leaves the tunnel after a '
      'question', (tester) async {
    final controller = container.read(trafficPolicyControllerProvider.notifier);
    await controller.setAppsEnabled(enabled: true);
    await controller.setAppsMode(AppsMode.onlyListed);
    await controller.setAppPaths(const [_chat]);
    await container
        .read(appMonitorLookControllerProvider.notifier)
        .setSkin(AppMonitorSkin.speedFirst);
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    await pump(tester);
    Future<TrafficPolicy> policy() =>
        container.read(trafficPolicyControllerProvider.future);

    await tester.tap(find.byType(AppSwitch));
    await tester.pumpAndSettle();
    expect(find.text(l10n.appMonitorEmptiesList), findsOneWidget);
    expect((await policy()).appsMode, AppsMode.onlyListed);

    await tester.tap(find.text(l10n.appMonitorExclude).last);
    await tester.pumpAndSettle();
    expect((await policy()).appsMode, AppsMode.allExceptListed);
    expect((await policy()).appPaths, [_chat]);
    expect(tester.widget<AppSwitch>(find.byType(AppSwitch)).value, isFalse);
    await leave(tester);
  });

  testWidgets('a narrow window filters by route from the screen menu', (
    tester,
  ) async {
    await pump(tester, width: 400);

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('By amount'), findsOneWidget);
    await tester.tap(find.text('Outside'));
    await tester.pumpAndSettle();

    expect(find.text('chat.exe'), findsNothing);
    expect(find.text('Nothing found'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('the activity filter leaves out an app with no rate yet', (
    tester,
  ) async {
    await pump(tester);

    await tester.tap(find.text('Sending now').first);
    await tester.pumpAndSettle();
    expect(find.text('chat.exe'), findsNothing);

    await tester.tap(find.text('Quiet').first);
    await tester.pumpAndSettle();
    expect(find.text('chat.exe'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('one unit for the table stands under the heads', (tester) async {
    await container
        .read(appMonitorLookControllerProvider.notifier)
        .edit((table) => table.copyWith(units: AppMonitorUnits.kilobytes));
    await pump(tester);

    expect(find.text('KB'), findsNWidgets(3));
    expect(find.text('KB/s'), findsNWidgets(2));
    expect(find.text('2.5'), findsOneWidget);
    expect(find.text('2.0'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('the grouped table folds a route under its head', (tester) async {
    await container
        .read(appMonitorLookControllerProvider.notifier)
        .setSkin(AppMonitorSkin.grouped);
    await pump(tester);

    expect(find.text('Through the tunnel · 1'), findsOneWidget);
    expect(find.text('chat.exe'), findsOneWidget);
    await tester.tap(find.text('Through the tunnel · 1'));
    await tester.pumpAndSettle();
    expect(find.text('chat.exe'), findsNothing);
    await leave(tester);
  });

  testWidgets('a chosen program says what it took on the split list', (
    tester,
  ) async {
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    await container.read(trafficPolicyControllerProvider.notifier).setAppPaths(
      const [_chat],
    );
    await pump(tester);
    container.read(routerProvider).go(AppRoutes.appSplitTunneling);
    await tester.pumpAndSettle();

    expect(find.textContaining(formatByteAmount(2560, l10n)), findsOneWidget);
    await leave(tester);
  });
}
