import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/data/install/server_mover.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/migrate_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show SizedBox;

import '../../data/ssh/fake_ssh_session.dart';
import 'machine_container.dart';

/// `od -An -v -tx1` as the machine writes it: enough bytes to be an archive.
const String _dump = ' 1f 8b 00 ff 41 42 43\n';

Server _server() => const Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: [
    ContainerConfig(
      containerName: 'amnezia-awg2',
      protocolConfig: AwgProtocolConfig(server: {}, client: {}),
    ),
  ],
  defaultContainerName: 'amnezia-awg2',
  credentials: ServerCredentials(userName: 'root', secretData: 'secret'),
);

/// A move caught halfway: the screen clears only what is not running.
final class _UnderWay extends MigrateController {
  @override
  MigrationProgress? build() => const MigrationRunning(
    MigrationStage.installing,
    containerName: 'amnezia-awg2',
    done: 1,
    total: 3,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;
  late ProviderContainer container;

  setUp(() async {
    session = FakeSshSession()..answer('od -An -v -tx1', stdout: _dump);
    container = await machineContainer(session);
  });

  Future<void> open(WidgetTester tester) async {
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(_server());
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go('${AppRoutes.serverMove}?id=a');
    await tester.pumpAndSettle();
  }

  testWidgets('the screen says what a move carries before it starts', (
    tester,
  ) async {
    await open(tester);

    await tester.tap(find.textContaining('keys handed out keep working'));
    await tester.pumpAndSettle();

    expect(find.textContaining('carried over on top'), findsOneWidget);
    expect(
      find.textContaining('read before anything is installed'),
      findsOneWidget,
    );
    expect(find.widgetWithText(AppButton, 'Move'), findsOneWidget);
  });

  testWidgets('this machine is the destination it opens on', (tester) async {
    await open(tester);

    expect(find.text('This machine'), findsOneWidget);
    expect(find.text('Another machine'), findsOneWidget);
    expect(
      find.textContaining('built again from the current images'),
      findsOneWidget,
    );
    expect(find.text('Address'), findsNothing);
  });

  testWidgets('another machine asks for the way into it', (tester) async {
    await open(tester);

    await tester.tap(find.text('Another machine'));
    await tester.pumpAndSettle();

    expect(find.text('Address'), findsOneWidget);
    expect(find.text('User'), findsOneWidget);
    expect(find.text('Stop the old machine at the end'), findsOneWidget);
  });

  testWidgets('a destination with no address cannot be started', (
    tester,
  ) async {
    await open(tester);

    await tester.tap(find.text('Another machine'));
    await tester.pumpAndSettle();

    final button = tester.widget<AppButton>(
      find.widgetWithText(AppButton, 'Move'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('a destination is ready to start as soon as it is typed', (
    tester,
  ) async {
    await open(tester);

    await tester.tap(find.text('Another machine'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(AppTextField, 'Address'),
      '198.51.100.7',
    );
    await tester.enterText(
      find.widgetWithText(AppTextField, 'Password or private key'),
      'secret',
    );
    await tester.pumpAndSettle();

    final button = tester.widget<AppButton>(
      find.widgetWithText(AppButton, 'Move'),
    );
    expect(button.onPressed, isNotNull);
  });

  testWidgets('a move under way shows its stage and what can stop it', (
    tester,
  ) async {
    container = await machineContainer(
      session,
      overrides: [migrateControllerProvider.overrideWith(_UnderWay.new)],
    );
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(_server());
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go('${AppRoutes.serverMove}?id=a');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(tester.takeException(), isNull);
    expect(find.text('Installing the containers...'), findsOneWidget);
    expect(find.text('amnezia-awg2'), findsOneWidget);
    expect(
      find.widgetWithText(AppButton, 'Stop after this container'),
      findsOneWidget,
    );
    expect(find.widgetWithText(AppButton, 'Move'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
