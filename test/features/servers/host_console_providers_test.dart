import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/host_console_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';

import '../../data/ssh/fake_ssh_session.dart';
import 'machine_container.dart';

void main() {
  late FakeSshSession session;
  late ProviderContainer container;
  late Completer<void> connected;

  setUp(() async {
    session = FakeSshSession();
    connected = Completer<void>()..complete();
    container = await machineContainer(
      session,
      connect: ({required hostName, required credentials, checkHostKey}) async {
        await connected.future;
        return session;
      },
    );
    await container.read(serversControllerProvider.future);
    await container
        .read(serversControllerProvider.notifier)
        .add(
          const Server(
            id: 'a',
            name: 'Berlin',
            hostName: '203.0.113.10',
            containers: [],
            credentials: ServerCredentials(
              userName: 'root',
              secretData: 'secret',
            ),
          ),
        );
  });

  final provider = hostConsoleControllerProvider('a');

  group('a console left', () {
    Future<(HostConsoleController, ProviderSubscription<Object?>)>
    opened() async {
      final screen = container.listen<Object?>(provider, (_, _) {});
      await container.read(provider.future);
      return (container.read(provider.notifier), screen);
    }

    Future<void> leave(ProviderSubscription<Object?> screen) async {
      screen.close();
      await pumpEventQueue();
    }

    for (final cut in [false, true]) {
      test('amid a command that ${cut ? 'is cut off' : 'still answers'} '
          'closes its session', () async {
        final (console, screen) = await opened();
        final answered = Completer<void>();
        session.hold('sleep 60', answered.future);
        if (cut) session.dropAfter('sleep 60');
        final running = console.run('sleep 60');
        await pumpEventQueue();

        await leave(screen);

        expect(session.isClosed, isTrue);
        answered.complete();
        await expectLater(running, completes);
      });
    }

    test('amid a reading closes its session', () async {
      final (console, screen) = await opened();
      final answered = Completer<void>();
      session.hold(RegExp('.'), answered.future);
      final reading = console.refresh();
      await pumpEventQueue();

      await leave(screen);

      expect(session.isClosed, isTrue);
      answered.complete();
      await expectLater(reading, completes);
    });

    test('while still connecting closes what then opens', () async {
      connected = Completer<void>();
      final screen = container.listen<Object?>(provider, (_, _) {});
      await pumpEventQueue();

      await leave(screen);
      connected.complete();
      await pumpEventQueue();

      expect(session.isClosed, isTrue);
    });
  });
}
