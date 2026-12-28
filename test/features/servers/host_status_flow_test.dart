import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/core/text/ansi.dart';
import 'package:verqis_client/shared/widgets/ansi_text.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';

import '../../data/ssh/fake_ssh_session.dart';
import '../../shared/widgets/hold.dart';
import 'machine_container.dart';

/// What the one status command prints, as a machine prints it.
const String _status = '''
host vpn-1
os Ubuntu 24.04.1 LTS
kernel 6.8.0-45-generic
uptime 486213.44
load 0.08 0.12 0.09
cpu 2
memory 2061389824 1503248384
disk 25226960896 19388776448
container amnezia-awg\trunning\tUp 5 days
port tcp 0.0.0.0:22 users:(("sshd",pid=812,fd=3))
firewall ufw Status: active
interface eth0 91234567 10234567
''';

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
    session = FakeSshSession()..answer('hostname', stdout: _status);
    container = await machineContainer(
      session,
      // Some tests swap the machine before the first login.
      connect: ({
        required hostName,
        required credentials,
        checkHostKey,
      }) async => session,
    );
  });

  Future<void> open(WidgetTester tester) async {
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
  }

  testWidgets('the machine answers every question in one round trip', (
    tester,
  ) async {
    await open(tester);

    expect(find.text('Ubuntu 24.04.1 LTS · 6.8.0-45-generic'), findsOneWidget);
    expect(find.text('5 d 15 h'), findsOneWidget);
    expect(find.text('amnezia-awg'), findsOneWidget);
    expect(find.text('Up 5 days'), findsOneWidget);
    expect(find.text('Firewall: ufw is on'), findsOneWidget);
    expect(session.commands, hasLength(1));
  });

  testWidgets('the load is a share of the cores, the memory what is taken', (
    tester,
  ) async {
    await open(tester);

    expect(find.text('4% · 6% · 5%'), findsOneWidget);
    expect(find.text('532 MB / 1.9 GB'), findsOneWidget);
    expect(find.text('5.4 GB / 23 GB'), findsOneWidget);
  });

  testWidgets('the stage says the machine answers and fills what is taken', (
    tester,
  ) async {
    await open(tester);

    expect(find.text('Answering'), findsOneWidget);
    double? fillOf(String detail) => tester
        .widget<AppStageWell>(find.widgetWithText(AppStageWell, detail))
        .fill;
    expect(fillOf('Memory'), closeTo(0.27, 0.01));
    expect(fillOf('Disk'), closeTo(0.23, 0.01));
    expect(
      tester
          .widget<AppStageWell>(find.widgetWithText(AppStageWell, 'Disk'))
          .tone,
      AppStatusTone.neutral,
    );
  });

  testWidgets('a nearly full disk and a stopped container need a look', (
    tester,
  ) async {
    session = FakeSshSession()
      ..answer(
        'hostname',
        stdout:
            '${_status.replaceFirst('19388776448', '1388776448')}'
            'container amnezia-dns\texited\tExited (137) 2 hours ago\n',
      );
    await open(tester);

    expect(
      find.text('Answering · containers stopped: 1 · disk nearly full'),
      findsOneWidget,
    );
    final disk = tester.widget<AppStageWell>(
      find.widgetWithText(AppStageWell, 'Disk'),
    );
    expect(disk.tone, AppStatusTone.warning);
    expect(disk.fill, greaterThan(0.9));
  });

  testWidgets('reading again asks the machine over the same session', (
    tester,
  ) async {
    await open(tester);

    await tester.tap(find.byTooltip('Read again'));
    await tester.pumpAndSettle();

    expect(session.commands, hasLength(2));
  });

  testWidgets('the log of a container is a line in the console', (
    tester,
  ) async {
    session.answer('docker logs', stdout: 'listening on 51820');
    await open(tester);

    await tester.tap(find.widgetWithText(AppButton, 'Log'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('docker logs --tail 200 amnezia-awg'),
      findsWidgets,
    );
    expect(find.textContaining('listening on 51820'), findsOneWidget);
  });

  testWidgets('a container run without a log offers none to read', (
    tester,
  ) async {
    session = FakeSshSession()
      ..answer('hostname', stdout: '${_status}log amnezia-awg none\n');
    await open(tester);

    expect(find.widgetWithText(AppButton, 'Log'), findsNothing);
    expect(
      find.text('Runs without a log, so there is nothing to read'),
      findsOneWidget,
    );
  });

  testWidgets('a container up without its tunnel says so and reads its start', (
    tester,
  ) async {
    session = FakeSshSession()
      ..answer(
        'hostname',
        stdout:
            '${_status}log amnezia-awg none\n'
            'tunnel amnezia-awg log\n'
            'tunnel amnezia-awg down wg0\n',
      )
      ..answer('startup.log', stdout: 'readlink: Permission denied');
    await open(tester);

    expect(find.text('Answering · tunnels not up: 1'), findsOneWidget);
    expect(
      find.text(
        'The container runs, but wg0 is not up: no client can connect. '
        'The log says why',
      ),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(AppButton, 'Log'));
    await tester.pumpAndSettle();

    expect(find.textContaining('readlink: Permission denied'), findsOneWidget);
  });

  testWidgets('a restarted container shows how it came back', (tester) async {
    session = FakeSshSession()
      ..answerEach('hostname', [
        '${_status}tunnel amnezia-awg down wg0\n',
        _status,
      ]);
    await open(tester);
    expect(find.text('Answering · tunnels not up: 1'), findsOneWidget);

    await tester.tap(find.widgetWithText(AppButton, 'Restart'));
    await tester.pumpAndSettle();

    expect(find.textContaining('tunnels not up'), findsNothing);
    expect(find.textContaining('docker restart'), findsWidgets);
  });

  testWidgets('an image on an older base than a rebuild gives says so', (
    tester,
  ) async {
    session = FakeSshSession()
      ..answer(
        'hostname',
        stdout:
            '${_status}container amnezia-xray\trunning\tUp 2 days\n'
            'image amnezia-xray\t2026-03-12T10:20:30Z\talpine 3.15.11\t'
            'Xray 26.10.31 (Xray, Penetrates Everything.)\n',
      );
    await open(tester);

    expect(find.textContaining('Alpine 3.15.11 · image built'), findsOneWidget);
    expect(find.textContaining('Xray 26.10.31'), findsOneWidget);
    expect(find.textContaining('A rebuild puts it on Alpine 3.24'), findsOne);
    expect(find.widgetWithText(AppButton, 'Move or rebuild'), findsOneWidget);
  });

  testWidgets('an engine behind the current patch gets a quiet line only', (
    tester,
  ) async {
    session = FakeSshSession()
      ..answer(
        'hostname',
        stdout:
            '${_status}container amnezia-awg2\trunning\tUp 2 days\n'
            'image amnezia-awg2\t2026-10-30T10:00:00Z\talpine 3.24.4\t\t'
            'v3.1.20260828|1|1.27.3\n',
      );
    await open(tester);

    expect(
      find.textContaining('AmneziaWG v3.1.20260828 · patch 1 · Go 1.27.3'),
      findsOneWidget,
    );
    expect(
      find.text(
        'A rebuild brings it up to the current build; keys and accesses stay.',
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(AppButton, 'Move or rebuild'), findsNothing);
  });

  testWidgets('a command that failed keeps its output on the screen', (
    tester,
  ) async {
    session.answer(
      'nonsense',
      stdout: 'sh: nonsense: not found',
      exitCode: 127,
    );
    await open(tester);

    await tester.enterText(find.byType(AppTextField).last, 'nonsense');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.textContaining('not found'), findsOneWidget);
    expect(find.text('root@vpn-1:~# nonsense'), findsOneWidget);
    expect(find.text('exit 127'), findsOneWidget);
  });

  testWidgets('a command the machine stopped says so', (tester) async {
    session.answer('ping', exitCode: 124);
    await open(tester);

    await tester.enterText(find.byType(AppTextField).last, 'ping 1.1.1.1');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.text('Stopped after two minutes.'), findsOneWidget);
  });

  testWidgets('every command is bounded on the machine', (tester) async {
    await open(tester);

    await tester.enterText(find.byType(AppTextField).last, 'uname -a');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(session.commands.last, startsWith('timeout '));
    expect(session.commands.last, contains("sh -c 'uname -a'"));
  });

  Future<void> send(WidgetTester tester, String command) async {
    await tester.enterText(find.byType(AppTextField).last, command);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
  }

  String? typed(WidgetTester tester) => tester
      .widget<TextField>(
        find.descendant(
          of: find.byType(AppTextField).last,
          matching: find.byType(TextField),
        ),
      )
      .controller
      ?.text;

  testWidgets('a long answer stays folded and read once under the next '
      'commands, and is copied whole', (tester) async {
    final rows = [for (var i = 1; i <= 25; i++) 'row $i'];
    session.answer('seq', stdout: '\x1b[31m${rows.join('\n')}\x1b[0m');
    final copied = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied.add(call.arguments);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await open(tester);
    await send(tester, 'seq 25');
    List<AnsiLine> answer() =>
        tester.widget<AnsiText>(find.byType(AnsiText).first).lines;
    final folded = answer();
    expect([for (final line in folded) line.text], rows.take(20));

    await send(tester, 'uname -a');

    expect(answer(), same(folded));
    await tester.tap(
      find
          .descendant(
            of: find.ancestor(
              of: find.text('root@vpn-1:~# seq 25'),
              matching: find.byType(Row),
            ),
            matching: find.byTooltip('Copy'),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(copied, [
      {'text': '\$ seq 25\n${rows.join('\n')}'},
    ]);

    await tester.tap(find.text('Show all 25 lines'));
    await tester.pumpAndSettle();
    expect([for (final line in answer()) line.text], rows);
    expect(answer().last.runs.single.style.color, AnsiColor.red);
  });

  testWidgets('Shift+Enter breaks the line, and the script goes as one', (
    tester,
  ) async {
    await open(tester);

    await tester.enterText(find.byType(AppTextField).last, 'cd /tmp');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(session.commands.where((each) => each.contains('cd /tmp')), isEmpty);

    await send(tester, 'cd /tmp\nls');

    expect(session.commands.last, contains("sh -c 'cd /tmp\nls'"));
    expect(typed(tester), isEmpty);
  });

  testWidgets('the arrows walk back through what was typed', (tester) async {
    await open(tester);
    await send(tester, 'uptime');
    await send(tester, 'df -h');

    await tester.enterText(find.byType(AppTextField).last, 'fre');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(typed(tester), 'df -h');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(typed(tester), 'uptime');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(typed(tester), 'uptime');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(typed(tester), 'fre');
  });

  testWidgets('what a command prints shows while it still runs', (
    tester,
  ) async {
    session.answer('ping', stdout: '64 bytes from 1.1.1.1');
    await open(tester);
    final gate = Completer<void>();
    session.hold('ping', gate.future);

    await tester.enterText(find.byType(AppTextField).last, 'ping 1.1.1.1');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();

    expect(find.text('64 bytes from 1.1.1.1'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Apply'), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('64 bytes from 1.1.1.1'), findsOneWidget);
  });

  testWidgets('a running command is stopped from the screen', (tester) async {
    session.answer('ping', stdout: '64 bytes from 1.1.1.1', exitCode: 130);
    await open(tester);
    final gate = Completer<void>();
    session.hold('ping', gate.future);

    await tester.enterText(find.byType(AppTextField).last, 'ping 1.1.1.1');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump();
    await tester.tap(find.widgetWithText(AppButton, 'Stop'));
    await tester.pump();
    await tester.pump();

    final running = session.commands.firstWhere(
      (each) => each.contains('ping 1.1.1.1'),
    );
    final mark = RegExp(r'verqis-console-[0-9a-z]+').stringMatch(running);
    expect(mark, isNotNull);
    expect(session.commands.last, 'pkill -INT -f -- $mark');

    gate.complete();
    await tester.pumpAndSettle();

    expect(find.text('Stopped by hand.'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Apply'), findsOneWidget);
  });

  testWidgets('a long answer is folded until asked for whole', (tester) async {
    session.answer(
      'seq',
      stdout: [for (var line = 1; line <= 30; line++) 'line $line'].join('\n'),
    );
    await open(tester);

    await send(tester, 'seq 30');

    expect(find.textContaining('line 20'), findsOneWidget);
    expect(find.textContaining('line 21'), findsNothing);

    await tester.tap(find.text('Show all 30 lines'));
    await tester.pumpAndSettle();

    expect(find.textContaining('line 30'), findsOneWidget);
    expect(find.text('Collapse'), findsOneWidget);
  });

  testWidgets('a line is copied with its command, and the feed is cleared', (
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
    session.answer('uname', stdout: 'Linux');
    await open(tester);
    await send(tester, 'uname');

    await tester.tap(find.byTooltip('Copy'));
    await tester.pumpAndSettle();

    expect(copied, [
      r'$ uname'
          '\nLinux',
    ]);

    await tester.tap(find.widgetWithText(AppButton, 'Clear'));
    await tester.pumpAndSettle();

    expect(find.textContaining(r'$ uname'), findsNothing);
    expect(find.text('What the machine answers appears here.'), findsOneWidget);
  });

  testWidgets('terminal colours are drawn and copied away', (tester) async {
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
    session.answer('docker logs', stdout: '\x1b[32mready\x1b[0m\n');
    await open(tester);
    await send(tester, 'docker logs amnezia-awg');

    expect(find.textContaining('\x1b', findRichText: true), findsNothing);
    expect(find.textContaining('ready', findRichText: true), findsWidgets);

    await tester.tap(find.byTooltip('Copy'));
    await tester.pumpAndSettle();

    expect(copied, [
      r'$ docker logs amnezia-awg'
          '\nready',
    ]);
  });

  testWidgets('a command that can cut the way in asks first', (tester) async {
    await open(tester);

    await send(tester, 'sudo systemctl stop ssh');

    expect(find.text('Run this command?'), findsOneWidget);
    await tester.tap(find.widgetWithText(AppButton, 'Cancel'));
    await tester.pumpAndSettle();

    expect(
      session.commands.where((each) => each.contains('systemctl')),
      isEmpty,
    );

    await send(tester, 'sudo systemctl stop ssh');
    await tester.holdToConfirm(
      find.descendant(
        of: find.byType(AppDialog),
        matching: find.byType(AppHoldButton),
      ),
    );
    await tester.pumpAndSettle();

    expect(session.commands.last, contains('systemctl stop ssh'));
  });
}
