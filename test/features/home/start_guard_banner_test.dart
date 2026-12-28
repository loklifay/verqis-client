import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/settings/start_record_codec.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/connection/start_guard.dart';
import 'package:verqis_client/features/home/home_cause_banner.dart';
import 'package:verqis_client/features/home/start_guard_banner.dart';
import 'package:verqis_client/features/home/start_guard_providers.dart';
import 'package:verqis_client/features/servers/liveness_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/servers/servers_screen.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const StartRecord _twiceDown = StartRecord(failures: 2, serverId: 'a');

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  Future<void> build(StartRecord left) async {
    channel = FakeTunnelChannel();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({
          startRecordKey: encodeStartRecord(left),
        });
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        probeRunnerProvider.overrideWithValue(
          (target, {until}) async => const ProbeSilence(),
        ),
        ...TestStores().overrides,
      ],
    );
  }

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> addServers(List<String> ids, {bool autoConnect = true}) async {
    final servers = container.read(serversControllerProvider.notifier);
    for (final id in ids) {
      await servers.add(
        decodeServer(
          id: id,
          json: amneziaServerJson(name: 'Server $id'),
        ),
      );
    }
    await servers.activate(ids.first);
    await container
        .read(autoConnectControllerProvider.notifier)
        .set(enabled: autoConnect);
  }

  /// Frames only, the connecting dots never settle.
  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(720, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Finder inBanner(String text) => find.descendant(
    of: find.byType(StartGuardBanner),
    matching: find.text(text),
  );

  testWidgets('a server the engine went down under twice is not raised, '
      'and the screen says why', (tester) async {
    await build(_twiceDown);
    await addServers(['a']);

    await pumpApp(tester);

    expect(channel.startedWith, isEmpty);
    expect(inBanner('Automatic connection is on hold'), findsOneWidget);
    expect(inBanner('Connect'), findsOneWidget);
    expect(inBanner('Change server'), findsNothing);
  });

  testWidgets('the banner raises the tunnel by hand', (tester) async {
    await build(_twiceDown);
    await addServers(['a', 'b']);
    await pumpApp(tester);

    await tester.ensureVisible(inBanner('Connect'));
    await tester.tap(inBanner('Connect'));
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }

    expect(channel.startedWith, hasLength(1));
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the banner leads to the other servers', (tester) async {
    await build(_twiceDown);
    await addServers(['a', 'b']);
    await pumpApp(tester);

    await tester.ensureVisible(inBanner('Change server'));
    await tester.tap(inBanner('Change server'));
    await tester.pumpAndSettle();

    expect(find.byType(ServersScreen), findsOneWidget);
  });

  testWidgets('a tunnel that holds takes the banner away', (tester) async {
    await build(_twiceDown);
    await addServers(['a']);
    await pumpApp(tester);

    channel.emitStatus(ConnectionStatus.connected);
    await tester.pump();
    await tester.pump(startSurvival);
    await tester.pump();

    expect(find.text('Automatic connection is on hold'), findsNothing);
    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('with the setting off there is nothing to hold back', (
    tester,
  ) async {
    await build(_twiceDown);
    await addServers(['a'], autoConnect: false);

    await pumpApp(tester);

    expect(find.byType(HomeCauseBanner), findsWidgets);
    expect(find.text('Automatic connection is on hold'), findsNothing);
  });
}
