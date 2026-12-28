import 'dart:async';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/desktop/desktop_providers.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/desktop/elevation.dart';
import 'package:verqis_client/data/desktop/service_providers.dart';
import 'package:verqis_client/data/desktop/service_registration.dart';
import 'package:verqis_client/data/platform/link_opener.dart';
import 'package:verqis_client/features/home/service_banner.dart';
import 'package:verqis_client/features/settings/update_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

final Uri _releases = Uri.https('github.com', '/owner/name/releases/latest');

final class FakeElevator implements Elevator {
  FakeElevator(this.outcome, {this.answered});

  final ElevationOutcome outcome;

  /// Held back until it completes, as a UAC prompt waits on the person.
  final Future<void>? answered;

  final List<List<String>> commands = [];

  final List<bool> waitedToTheEnd = [];

  @override
  Future<ElevationOutcome> run(
    List<String> arguments, {
    bool acceptExposure = false,
    bool untilEnded = false,
  }) async {
    commands.add(arguments);
    waitedToTheEnd.add(untilEnded);
    await answered;
    return outcome;
  }
}

void main() {
  late FakeTunnelChannel channel;
  late StreamController<ServiceStatus> statuses;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    statuses = StreamController<ServiceStatus>.broadcast();
  });

  tearDown(() async {
    await statuses.close();
    await channel.dispose();
  });

  Future<ProviderContainer> containerWith(
    Elevator elevator, {
    ServiceRegistered? registered,
    bool replaced = true,
    List<Uri>? opened,
  }) async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    return ProviderContainer(
      overrides: [
        ...TestStores().overrides,
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel, statuses: statuses.stream).overrides,
        elevatorProvider.overrideWithValue(elevator),
        executableReplacedProvider.overrideWith((ref) async => replaced),
        releasesPageProvider.overrideWithValue(_releases),
        linkOpenerProvider.overrideWithValue((url) async {
          opened?.add(url);
          return true;
        }),
        serviceRegistrationProbeProvider.overrideWithValue(
          () async => registered,
        ),
      ],
    );
  }

  Future<void> pump(
    WidgetTester tester,
    ProviderContainer container, {
    double textScale = 1,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: const VerqisApp(),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a missing service is announced with a way out', (tester) async {
    final container = await containerWith(
      FakeElevator(ElevationOutcome.succeeded),
    );
    addTearDown(container.dispose);
    await pump(tester, container);

    statuses.add(ServiceStatus.unavailable);
    await tester.pumpAndSettle();

    expect(find.byType(ServiceBanner), findsOneWidget);
    expect(find.text('The service is not installed'), findsOneWidget);
    expect(find.text('Install the service'), findsOneWidget);
  });

  testWidgets('a service that answers says nothing at all', (tester) async {
    final container = await containerWith(
      FakeElevator(ElevationOutcome.succeeded),
    );
    addTearDown(container.dispose);
    await pump(tester, container);

    statuses.add(ServiceStatus.ready);
    await tester.pumpAndSettle();

    expect(find.text('The service is not installed'), findsNothing);
    expect(find.text('Install the service'), findsNothing);
  });

  /// The pipe answers «nobody there» for a missing and for a stopped service.
  testWidgets('a service that is there and stopped is not called missing', (
    tester,
  ) async {
    final container = await containerWith(
      FakeElevator(ElevationOutcome.succeeded),
      registered: const ServiceRegistered(),
    );
    addTearDown(container.dispose);
    await pump(tester, container);

    statuses.add(ServiceStatus.unavailable);
    await tester.pumpAndSettle();

    expect(find.text('The service is not running'), findsOneWidget);
    expect(find.text('Start the service'), findsOneWidget);
    expect(find.text('The service is not installed'), findsNothing);
  });

  group('a service that stopped with a reason of its own', () {
    Future<void> showStopped(
      WidgetTester tester,
      ServiceStartRefusal refusal,
    ) async {
      final container = await containerWith(
        FakeElevator(ElevationOutcome.succeeded),
        registered: ServiceRegistered(refusal),
      );
      addTearDown(container.dispose);
      await pump(tester, container);
      statuses.add(ServiceStatus.unavailable);
      await tester.pumpAndSettle();
    }

    testWidgets('an open folder says where to install, with nothing to press', (
      tester,
    ) async {
      await showStopped(tester, ServiceStartRefusal.folderExposed);

      expect(
        find.text('The service will not run from this folder'),
        findsOneWidget,
      );
      expect(find.text('Start the service'), findsNothing);
    });

    testWidgets('a taken pipe names the other copy, with nothing to press', (
      tester,
    ) async {
      await showStopped(tester, ServiceStartRefusal.pipeUnavailable);

      expect(
        find.text('Another copy of the service is running'),
        findsOneWidget,
      );
      expect(find.text('Start the service'), findsNothing);
    });

    testWidgets('a failed start can be tried again', (tester) async {
      await showStopped(tester, ServiceStartRefusal.startFailed);

      expect(find.text('The service is not running'), findsOneWidget);
      expect(
        find.text(
          'The service stopped before it had started. Starting it again may '
          'help; if it does not, reinstalling the application should.',
        ),
        findsOneWidget,
      );
      expect(find.text('Start the service'), findsOneWidget);
    });
  });

  testWidgets('an outdated service asks to be replaced, not installed', (
    tester,
  ) async {
    final container = await containerWith(
      FakeElevator(ElevationOutcome.succeeded),
    );
    addTearDown(container.dispose);
    await pump(tester, container);

    statuses.add(ServiceStatus.outdated);
    await tester.pumpAndSettle();

    expect(find.text('The service is out of date'), findsOneWidget);
  });

  testWidgets('a newer service asks for the window to restart', (tester) async {
    final elevator = FakeElevator(ElevationOutcome.succeeded);
    final container = await containerWith(elevator);
    addTearDown(container.dispose);
    await pump(tester, container);

    statuses.add(ServiceStatus.newer);
    await tester.pumpAndSettle();

    expect(find.text('The application was updated'), findsOneWidget);
    expect(find.text('Restart the window'), findsOneWidget);
    expect(find.text('Install the service'), findsNothing);
  });

  testWidgets('a newer service over the same file leads to the releases, not '
      'to a restart', (tester) async {
    final opened = <Uri>[];
    final container = await containerWith(
      FakeElevator(ElevationOutcome.succeeded),
      replaced: false,
      opened: opened,
    );
    addTearDown(container.dispose);
    await pump(tester, container);

    statuses.add(ServiceStatus.newer);
    await tester.pumpAndSettle();

    expect(
      find.text('This copy of the application is out of date'),
      findsOneWidget,
    );
    expect(find.text('Restart the window'), findsNothing);
    await tester.tap(find.text('Releases page'));
    await tester.pump();
    expect(opened, [_releases]);
  });

  testWidgets('the button runs the installer', (tester) async {
    final elevator = FakeElevator(ElevationOutcome.succeeded);
    final container = await containerWith(elevator);
    addTearDown(container.dispose);
    await pump(tester, container);
    statuses.add(ServiceStatus.unavailable);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Install the service'));
    await tester.pump();

    expect(elevator.commands, [
      ['install'],
    ]);
  });

  testWidgets('a declined elevation passes without a word', (tester) async {
    final container = await containerWith(
      FakeElevator(ElevationOutcome.declined),
    );
    addTearDown(container.dispose);
    await pump(tester, container);
    statuses.add(ServiceStatus.unavailable);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Install the service'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('The installation could not be started.'), findsNothing);
    expect(find.text('The service is not installed'), findsOneWidget);
  });

  testWidgets('a refused installation names the service log', (tester) async {
    final container = await containerWith(
      FakeElevator(ElevationOutcome.refused),
    );
    addTearDown(container.dispose);
    await pump(tester, container);
    statuses.add(ServiceStatus.unavailable);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Install the service'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.text(
        'The installation was refused. The service log says why: '
        'Settings → Logs → Service.',
      ),
      findsOneWidget,
    );
    expect(find.text('The installation could not be started.'), findsNothing);
  });

  testWidgets('a second press while the prompt is up asks nothing more', (
    tester,
  ) async {
    final prompt = Completer<void>();
    final elevator = FakeElevator(
      ElevationOutcome.declined,
      answered: prompt.future,
    );
    final container = await containerWith(elevator);
    addTearDown(container.dispose);
    await pump(tester, container);
    statuses.add(ServiceStatus.unavailable);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Install the service'));
    await tester.pump();
    await tester.tap(find.text('Install the service'), warnIfMissed: false);
    await tester.pump();
    prompt.complete();
    await tester.pumpAndSettle();

    expect(elevator.commands, hasLength(1));
    expect(elevator.waitedToTheEnd, [true]);
  });

  testWidgets('a folder this account can write to is refused, not asked', (
    tester,
  ) async {
    final elevator = FakeElevator(ElevationOutcome.exposed);
    final container = await containerWith(elevator);
    addTearDown(container.dispose);
    await pump(tester, container);
    statuses.add(ServiceStatus.unavailable);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Install the service'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.textContaining('installed under Program Files with the installer'),
      findsOneWidget,
    );
    expect(
      find.text('This account can change the application folder'),
      findsNothing,
    );
    expect(elevator.commands, hasLength(1));
  });

  testWidgets('a build without the service says so', (tester) async {
    final container = await containerWith(
      FakeElevator(ElevationOutcome.missing),
    );
    addTearDown(container.dispose);
    await pump(tester, container);
    statuses.add(ServiceStatus.unavailable);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Install the service'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.text('The service file is missing from this build.'),
      findsOneWidget,
    );
  });

  testWidgets('the banner survives a 200% system font', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);

    final container = await containerWith(
      FakeElevator(ElevationOutcome.succeeded),
    );
    addTearDown(container.dispose);
    await pump(tester, container, textScale: 2);

    statuses.add(ServiceStatus.unavailable);
    await tester.pumpAndSettle();

    expect(find.byType(ServiceBanner), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
