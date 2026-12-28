import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/data/install/server_packages.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';

import '../../data/ssh/fake_ssh_session.dart';
import '../../shared/widgets/hold.dart';
import 'machine_container.dart';

Server _server() => const Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: [
    ContainerConfig(
      containerName: 'amnezia-awg',
      protocolConfig: AwgProtocolConfig(server: {}, client: {}),
    ),
  ],
  defaultContainerName: 'amnezia-awg',
  credentials: ServerCredentials(userName: 'root', secretData: 'secret'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;
  late ProviderContainer container;

  setUp(() async {
    rootBundle.clear();
    session = FakeSshSession();
    container = await machineContainer(session);
  });

  Future<void> hold(WidgetTester tester, String label) async {
    final button = find.widgetWithText(AppHoldButton, label);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.holdToConfirm(button);
  }

  Future<void> update(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(_server());
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go('${AppRoutes.hostStatus}?id=a');
    await tester.pumpAndSettle();

    await hold(tester, 'Update server packages');
    await tester.pumpAndSettle();
  }

  group('updating the packages of a server', () {
    testWidgets('a new kernel says the reboot it waits for, and sends none', (
      tester,
    ) async {
      session.answer(
        packagesUpdatedMarker,
        stdout: '$packagesUpdatedMarker\nREBOOT_REQUIRED=yes\n',
      );
      await update(tester);

      expect(
        find.textContaining('start working after a reboot'),
        findsOneWidget,
      );
      expect(session.commands, isNot(contains('sudo reboot')));
    });

    testWidgets('the reboot it offers is sent', (tester) async {
      session.answer(
        packagesUpdatedMarker,
        stdout: '$packagesUpdatedMarker\nREBOOT_REQUIRED=unknown\n',
      );
      await update(tester);

      expect(find.textContaining('such as a new kernel'), findsOneWidget);
      await hold(tester, 'Reboot the server');
      await tester.pumpAndSettle();

      expect(session.commands, contains('sudo reboot'));
      expect(find.textContaining('such as a new kernel'), findsNothing);
    });

    testWidgets('a machine that needs no reboot is not asked about one', (
      tester,
    ) async {
      session.answer(
        packagesUpdatedMarker,
        stdout: '$packagesUpdatedMarker\nREBOOT_REQUIRED=no\n',
      );
      final shown = <String>[];
      container.listen(
        toastQueueProvider,
        (_, next) => shown.addAll(next.visible.map((toast) => toast.title)),
      );
      await update(tester);

      expect(shown, contains('Packages updated, no reboot needed'));
      expect(find.textContaining('after a reboot'), findsNothing);
    });

    testWidgets('a failed update stays open beside what the server said', (
      tester,
    ) async {
      session.answer(
        packagesUpdatedMarker,
        stdout: 'E: Unable to fetch some archives\nPACKAGES_UPDATE_FAILED\n',
        exitCode: 1,
      );
      await update(tester);

      expect(find.text('The update stopped'), findsOneWidget);
      expect(
        find.textContaining('could not finish the update'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Unable to fetch some archives'),
        findsOneWidget,
      );

      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.text('The update stopped'), findsNothing);
    });
  });
}
