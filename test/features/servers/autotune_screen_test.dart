import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/data/config/awg_autotune.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/protocol_codec.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/autotune_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../data/ssh/fake_ssh_session.dart';
import 'machine_container.dart';

const String _containerName = 'amnezia-awg2';
const String _ownKey = 'aFbCd3EfGh4IjKlMnOpQrStUvWxYz012345678abcd=';
const String _otherKey = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';
const String _serverKey = 'QwErTy1UiOpAsDfGhJkLzXcVbNm0987654321QwErT=';

const String _serverConf =
    '''
[Interface]
PrivateKey = $_serverKey
Address = 10.8.1.1/24
ListenPort = 55424
Jc = 4
S1 = 30
H1 = 1
HeaderProtectionKey = MPp5aDTY9YkMw3qsx/V7pgV034uLTiFEMDZcuVoTeUM=
ContentPaddingAddition = 10-100

[Peer]
PublicKey = $_ownKey
AllowedIPs = 10.8.1.2/32

[Peer]
PublicKey = $_otherKey
AllowedIPs = 10.8.1.3/32
''';

const String _clientConf =
    '''
[Interface]
Address = 10.8.1.2/32
PrivateKey = $_serverKey
Jc = 4

[Peer]
PublicKey = $_serverKey
AllowedIPs = 0.0.0.0/0
Endpoint = 203.0.113.10:55424
PersistentKeepalive = 25
''';

String get _confPath => containerPathsOf(DockerContainer.awg2).config;

Map<String, Object?> _client() => <String, Object?>{
  ConfigKeys.config: _clientConf,
  ConfigKeys.hostName: '203.0.113.10',
  ConfigKeys.port: 55424,
  ConfigKeys.clientIp: '10.8.1.2',
  ConfigKeys.clientPrivKey: _serverKey,
  ConfigKeys.clientPubKey: _ownKey,
  ConfigKeys.serverPubKey: _serverKey,
  ConfigKeys.allowedIps: const ['0.0.0.0/0'],
  ConfigKeys.junkPacketCount: '4',
};

Server _server() {
  final client = _client();
  return Server(
    id: 'server-1',
    name: 'Test server',
    hostName: '203.0.113.10',
    containers: [
      ContainerConfig(
        containerName: _containerName,
        protocolConfig: AwgProtocolConfig(
          server: const <String, Object?>{ConfigKeys.port: '55424'},
          client: client,
          clientConfig: decodeWireGuardClient(client),
        ),
      ),
    ],
    defaultContainerName: _containerName,
    credentials: const ServerCredentials(userName: 'root', secretData: 'x'),
  );
}

final class _InPhase extends ObfuscationTuningController {
  _InPhase(this.phase);

  final TuningPhase phase;

  @override
  TuningProgress build(String serverId, String containerName) =>
      TuningProgress(phase: phase, total: 4);
}

void main() {
  late AppLocalizations l10n;
  late FakeSshSession session;
  late ProviderContainer container;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    session = FakeSshSession()..containerFiles[_confPath] = _serverConf;
    container = await machineContainer(session);
  });

  /// The fake answers on the real event loop, so frames get real turns.
  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    await tester.pump();
  }

  Future<void> openAutotune(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(_server());
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go('${AppRoutes.autotune}?id=server-1');
    await settle(tester);
  }

  testWidgets('the price is named before anything can be pressed', (
    tester,
  ) async {
    await openAutotune(tester);

    expect(find.text(l10n.autotuneStartConsequence), findsOneWidget);
    expect(find.text(l10n.autotuneWellAccessesDetail), findsOneWidget);
    expect(
      find.text(l10n.autotuneWellSets(plannedRunCount(criteria()))),
      findsOneWidget,
    );
  });

  testWidgets('a tap on start starts nothing: it is held', (tester) async {
    await openAutotune(tester);

    final start = find.widgetWithText(AppHoldButton, l10n.autotuneStart);
    await tester.ensureVisible(start);
    await tester.pumpAndSettle();
    await tester.tap(start);
    await settle(tester);

    expect(find.text(l10n.commonHoldToConfirm), findsOneWidget);
    expect(
      container
          .read(obfuscationTuningControllerProvider('server-1', _containerName))
          .isRunning,
      isFalse,
    );
  });

  testWidgets('a run elsewhere holding the tunnel leaves this one waiting', (
    tester,
  ) async {
    final elsewhere = Object();
    await openAutotune(tester);
    container.read(tuningOwnerProvider.notifier).claim(elsewhere);
    await settle(tester);

    final start = find.widgetWithText(AppHoldButton, l10n.autotuneStart);
    expect(tester.widget<AppHoldButton>(start).onConfirmed, isNull);
    expect(find.text(l10n.autotuneBusyElsewhere), findsOneWidget);

    container.read(tuningOwnerProvider.notifier).release(elsewhere);
    await settle(tester);

    expect(tester.widget<AppHoldButton>(start).onConfirmed, isNotNull);
    expect(find.text(l10n.autotuneBusyElsewhere), findsNothing);
  });

  testWidgets('a run offers to stop until its winner goes on', (tester) async {
    for (final (phase, offered) in [
      (TuningPhase.repeating, true),
      (TuningPhase.applying, false),
    ]) {
      container = await machineContainer(
        session,
        overrides: [
          obfuscationTuningControllerProvider(
            'server-1',
            _containerName,
          ).overrideWith(() => _InPhase(phase)),
        ],
      );
      await openAutotune(tester);

      final times = offered ? findsOneWidget : findsNothing;
      expect(find.text(l10n.autotuneStop), times, reason: phase.name);
      expect(find.text(l10n.autotuneStopHint), times, reason: phase.name);
    }
  });

  testWidgets('a server with nothing measured says so', (tester) async {
    await openAutotune(tester);

    expect(find.text(l10n.autotuneJournalEmpty), findsOneWidget);
  });

  testWidgets('the criteria are the ones a run is told to look for', (
    tester,
  ) async {
    await openAutotune(tester);

    expect(find.text(l10n.autotuneFloor), findsOneWidget);
    expect(find.text(l10n.autotuneRequireSignature), findsOneWidget);
    expect(find.text(l10n.autotuneHold), findsOneWidget);
    expect(
      find.text(l10n.autotuneHoldMinutes(TuningCriteria.defaultHold.inMinutes)),
      findsOneWidget,
    );
  });
}

TuningCriteria criteria() => const TuningCriteria();
