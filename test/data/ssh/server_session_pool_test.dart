import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/ssh/server_session.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/domain/server/server.dart';

import '../../features/servers/machine_container.dart';
import 'fake_ssh_session.dart';

const Server _server = Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: [],
  credentials: ServerCredentials(userName: 'root', secretData: 'password'),
);

/// Gone with its last listener, as the controller of a screen is.
final _screen = Provider.autoDispose<Ref>((ref) => ref);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a connection cut while idle is opened again for whoever waits, the '
      'screen that asked first left meanwhile', () async {
    final probed = Completer<void>();
    final idle = FakeSshSession()
      ..answering = false
      ..probing = probed.future;
    final fresh = FakeSshSession();
    final logins = [idle, fresh].iterator;
    final pool = SshSessionPool();
    final container = await machineContainer(
      fresh,
      connect: ({required hostName, required credentials, checkHostKey}) async {
        logins.moveNext();
        return logins.current;
      },
      pool: pool,
    );
    addTearDown(pool.close);
    final left = container.listen(_screen, (_, _) {});
    final staying = container.listen(
      Provider.autoDispose<Ref>((ref) => ref),
      (_, _) {},
    );
    await withServerSession(left.read(), _server, (_) async {});

    final first = withServerSession(left.read(), _server, (s) => s.run('one'));
    final second = withServerSession(
      staying.read(),
      _server,
      (session) => session.run('two'),
    );
    left.close();
    await container.pump();
    probed.complete();

    await Future.wait([first, second]);
    expect(fresh.commands, ['one', 'two']);
  });
}
