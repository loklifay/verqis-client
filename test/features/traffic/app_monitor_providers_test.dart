import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/traffic/app_traffic.dart';
import 'package:verqis_client/features/traffic/app_monitor_providers.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final class _FakeSource implements AppTrafficSource {
  bool locked = false;
  AppFailure? failure;
  List<AppTrafficReading> readings = [];
  int reads = 0;

  @override
  Duration get period => const Duration(hours: 1);

  @override
  Future<bool> needsAccess() async => locked;

  @override
  Future<bool> requestAccess() async => true;

  @override
  Future<AppTrafficReading> read() async {
    if (failure case final AppFailure failure) throw failure;
    return readings[reads++ % readings.length];
  }
}

InstalledApp _app(
  String packageName, {
  String? name,
  int? uid,
  bool isLaunchable = true,
  bool isSystem = false,
}) => InstalledApp(
  packageName: packageName,
  name: name,
  hasIcon: false,
  isLaunchable: isLaunchable,
  isSystem: isSystem,
  uid: uid,
);

AppTrafficCount _count(AppTrafficOwner owner, int received, int sent) =>
    AppTrafficCount(owner: owner, received: received, sent: sent);

final DateTime _since = DateTime(2026, 10, 23, 12);
final List<InstalledApp> _shared = [
  _app('org.example.system', isLaunchable: false, isSystem: true, uid: 10300),
  _app('org.example.settings', name: 'Settings', uid: 10300),
];
const ProgramOwner _browser = ProgramOwner(
  path: r'C:\Apps\browser.exe',
  name: 'browser.exe',
);
const ProgramOwner _chat = ProgramOwner(
  path: r'C:\Apps\chat.exe',
  name: 'chat.exe',
);

void main() {
  group('rows of a reading', () {
    test('there is no rate before a second reading', () {
      final rows = appTrafficRows(
        AppTrafficReading(
          since: _since,
          counts: [_count(_chat, 10, 10), _count(_browser, 900, 100)],
        ),
      );

      expect(rows.map((row) => row.total), [20, 1000]);
      expect(rows.map((row) => row.receivedPerSecond), [null, null]);
    });

    test('the rate is what grew since the reading before', () {
      final rows = appTrafficRows(
        AppTrafficReading(
          since: _since,
          counts: [_count(_browser, 3000, 400), _count(_chat, 50, 0)],
        ),
        previous: AppTrafficReading(
          since: _since,
          counts: [_count(_browser, 1000, 200)],
        ),
        elapsed: const Duration(seconds: 2),
      );

      expect(rows.first.receivedPerSecond, 1000);
      expect(rows.first.sentPerSecond, 100);
      expect(rows.last.receivedPerSecond, 25);
    });

    test('the rate divides by the time between the readings, not their '
        'arrivals', () {
      final rows = appTrafficRows(
        AppTrafficReading(
          since: _since,
          counts: [_count(_browser, 3000, 0)],
          sampledAt: const Duration(seconds: 11),
        ),
        previous: AppTrafficReading(
          since: _since,
          counts: [_count(_browser, 1000, 0)],
          sampledAt: const Duration(seconds: 10),
        ),
        elapsed: const Duration(milliseconds: 200),
      );

      expect(rows.single.receivedPerSecond, 2000);
    });

    test('a count that started over has no rate', () {
      final rows = appTrafficRows(
        AppTrafficReading(since: _since, counts: [_count(_browser, 10, 0)]),
        previous: AppTrafficReading(
          since: _since.subtract(const Duration(minutes: 1)),
          counts: [_count(_browser, 5000, 0)],
        ),
        elapsed: const Duration(seconds: 1),
      );

      expect(rows.single.receivedPerSecond, isNull);
    });

    test('a network type summed in at last has no rate until the next '
        'reading', () {
      const app = UidOwner(10100);
      AppTrafficReading reading(int received, Set<int> networkTypes) =>
          AppTrafficReading(
            since: _since,
            counts: [_count(app, received, 0)],
            networkTypes: networkTypes,
          );
      final wifiOnly = reading(400, const {1});
      final whole = reading(1000, const {0, 1});

      final joined = appTrafficRows(
        whole,
        previous: wifiOnly,
        elapsed: const Duration(seconds: 16),
      );
      final next = appTrafficRows(
        reading(1016, const {1, 0}),
        previous: whole,
        elapsed: const Duration(seconds: 16),
      );

      expect(joined.single.receivedPerSecond, isNull);
      expect(next.single.receivedPerSecond, 1);
    });
  });

  group('the rows on screen', () {
    MonitoredApp monitored(ProgramOwner owner, int received, int sent) =>
        MonitoredApp(
          app: _app(owner.path, name: owner.name),
          row: AppTrafficRow(owner: owner, received: received, sent: sent),
        );

    final browser = monitored(_browser, 900, 10);
    final chat = monitored(_chat, 50, 400);
    bool chatTunnelled(MonitoredApp app) => app == chat;

    List<String> arranged(
      AppMonitorOrder order,
      AppMonitorRoute route, {
      bool reversed = false,
      String query = '',
      List<MonitoredApp>? apps,
    }) => [
      for (final app in arrangeMonitoredApps(
        apps ?? [chat, browser],
        order: order,
        route: route,
        reversed: reversed,
        query: query,
        throughTunnel: chatTunnelled,
      ))
        app.app.label,
    ];

    test('follow the order asked for, busiest first among equals', () {
      expect(arranged(AppMonitorOrder.total, AppMonitorRoute.all), [
        'browser.exe',
        'chat.exe',
      ]);
      expect(arranged(AppMonitorOrder.sent, AppMonitorRoute.all), [
        'chat.exe',
        'browser.exe',
      ]);
      expect(arranged(AppMonitorOrder.rate, AppMonitorRoute.all), [
        'browser.exe',
        'chat.exe',
      ], reason: 'no rate yet: the busiest stays first');
    });

    test('turned round, amounts run from the least and names from Z', () {
      expect(
        arranged(AppMonitorOrder.total, AppMonitorRoute.all, reversed: true),
        ['chat.exe', 'browser.exe'],
      );
      expect(arranged(AppMonitorOrder.name, AppMonitorRoute.all), [
        'browser.exe',
        'chat.exe',
      ]);
      expect(
        arranged(AppMonitorOrder.name, AppMonitorRoute.all, reversed: true),
        ['chat.exe', 'browser.exe'],
      );
    });

    test('each direction of the rate orders by itself', () {
      MonitoredApp rated(ProgramOwner owner, double received, double sent) =>
          MonitoredApp(
            app: _app(owner.path, name: owner.name),
            row: AppTrafficRow(
              owner: owner,
              received: 0,
              sent: 0,
              receivedPerSecond: received,
              sentPerSecond: sent,
            ),
          );
      final apps = [rated(_browser, 900, 10), rated(_chat, 50, 400)];

      expect(
        arranged(AppMonitorOrder.receivedRate, AppMonitorRoute.all, apps: apps),
        ['browser.exe', 'chat.exe'],
      );
      expect(
        arranged(AppMonitorOrder.sentRate, AppMonitorRoute.all, apps: apps),
        ['chat.exe', 'browser.exe'],
      );
    });

    test('the activity filter splits by whether the rate is above zero', () {
      MonitoredApp rated(ProgramOwner owner, double? received) => MonitoredApp(
        app: _app(owner.path, name: owner.name),
        row: AppTrafficRow(
          owner: owner,
          received: 10,
          sent: 10,
          receivedPerSecond: received,
          sentPerSecond: received == null ? null : 0,
        ),
      );
      List<String> by(AppMonitorActivity activity, List<MonitoredApp> apps) => [
        for (final app in arrangeMonitoredApps(
          apps,
          order: AppMonitorOrder.name,
          route: AppMonitorRoute.all,
          activity: activity,
          throughTunnel: chatTunnelled,
        ))
          app.app.label,
      ];
      final apps = [rated(_browser, 300), rated(_chat, 0)];

      expect(by(AppMonitorActivity.running, apps), ['browser.exe']);
      expect(by(AppMonitorActivity.quiet, apps), ['chat.exe']);
      expect(
        by(AppMonitorActivity.running, [rated(_browser, null)]),
        isEmpty,
        reason: 'no rate before a second reading',
      );
    });

    test('the query is looked for in the name and the path, in any case', () {
      expect(
        arranged(AppMonitorOrder.total, AppMonitorRoute.all, query: 'CHAT'),
        ['chat.exe'],
      );
      expect(
        arranged(
          AppMonitorOrder.total,
          AppMonitorRoute.all,
          query: r' c:\apps\b ',
        ),
        ['browser.exe'],
      );
      expect(
        arranged(AppMonitorOrder.total, AppMonitorRoute.all, query: 'zzz'),
        isEmpty,
      );
    });

    test('leave out what takes the other route', () {
      expect(arranged(AppMonitorOrder.total, AppMonitorRoute.tunnel), [
        'chat.exe',
      ]);
      expect(arranged(AppMonitorOrder.total, AppMonitorRoute.bypassing), [
        'browser.exe',
      ]);
    });
  });

  test('a shared user is shown as the app a person launches', () {
    final picked = representativeOf([
      _app('android.uid.system', isLaunchable: false, isSystem: true),
      _app('com.example.settings', name: 'Settings', isSystem: true),
      _app('com.example.helper', name: 'Helper', isLaunchable: false),
    ]);

    expect(picked?.packageName, 'com.example.settings');
    expect(representativeOf(null), isNull);
  });

  group('the monitor', () {
    late _FakeSource source;
    late List<InstalledApp> installed;
    late ProviderContainer container;

    setUp(() {
      source = _FakeSource();
      installed = [
        _app('org.example.browser', name: 'Browser', uid: 10100),
        _app('org.example.chat', name: 'Chat', uid: 10200),
      ];
      container = ProviderContainer(
        overrides: [
          appTrafficSourceProvider.overrideWithValue(source),
          installedAppsProvider.overrideWith((ref) async => installed),
        ],
      );
      addTearDown(container.dispose);
    });

    Future<AppMonitorState> settled() async {
      container.listen(appMonitorProvider, (_, _) {});
      await container.read(installedAppsProvider.future);
      await pumpEventQueue();
      return container.read(appMonitorProvider);
    }

    test('without usage access it says so instead of counting', () async {
      source.locked = true;

      expect(await settled(), isA<AppMonitorNeedsAccess>());
      expect(source.reads, 0);
    });

    test('a failed reading is shown, not swallowed', () async {
      source.failure = const PlatformFailure(PlatformFailureReason.callFailed);

      expect(
        await settled(),
        isA<AppMonitorFailed>().having(
          (state) => state.failure,
          'failure',
          source.failure,
        ),
      );
    });

    test(
      'a uid is shown as its app, and one nobody installed is not',
      () async {
        source.readings = [
          AppTrafficReading(
            since: _since,
            counts: [
              _count(const UidOwner(10200), 500, 20),
              _count(const UidOwner(1000), 9000, 9000),
            ],
          ),
        ];

        expect(await settled(), isA<AppMonitorCounting>());
        final apps = container.read(monitoredAppsProvider);
        expect(apps.map((monitored) => monitored.app.packageName), [
          'org.example.chat',
        ]);
        expect(apps.single.row.received, 500);
      },
    );

    test('the app of a shared uid is chosen again only with a new installed '
        'list', () async {
      installed = [
        ..._shared,
        _app('org.example.chat', name: 'Chat', uid: 10200),
      ];
      source.readings = [
        AppTrafficReading(
          since: _since,
          counts: [_count(const UidOwner(10300), 10, 1)],
        ),
        AppTrafficReading(
          since: _since,
          counts: [_count(const UidOwner(10300), 20, 2)],
        ),
      ];

      container.listen(monitoredAppsProvider, (_, _) {});
      await settled();
      final chosen = container.read(uidRepresentativesProvider);
      container.invalidate(appMonitorProvider);
      await settled();

      expect(source.reads, 2);
      expect(container.read(monitoredAppsProvider).single.row.received, 20);
      expect(container.read(uidRepresentativesProvider), same(chosen));
      expect(chosen[10300]?.packageName, 'org.example.settings');

      installed = [_app('org.example.notes', name: 'Notes', uid: 10300)];
      container.invalidate(installedAppsProvider);
      await settled();

      expect(
        container.read(monitoredAppsProvider).single.app.packageName,
        'org.example.notes',
      );
    });

    test('a program nobody installed by name keeps its file name', () async {
      source.readings = [
        AppTrafficReading(since: _since, counts: [_count(_chat, 1, 1)]),
      ];

      await settled();

      final app = container.read(monitoredAppsProvider).single.app;
      expect(app.packageName, _chat.path);
      expect(app.label, 'chat.exe');
    });
  });
}
