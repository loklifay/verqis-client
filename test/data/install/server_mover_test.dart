import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/install_step.dart';
import 'package:verqis_client/data/install/rebuild_guard.dart';
import 'package:verqis_client/data/install/server_mover.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:verqis_client/data/ssh/ssh_session.dart';

import '../ssh/fake_ssh_session.dart';

/// `od -An -v -tx1` as the machine writes it.
const String _dump = ' 1f 8b 00 ff 41 42 43\n';

ContainerConfig _tunnel() => const ContainerConfig(
  containerName: 'amnezia-awg2',
  protocolConfig: AwgProtocolConfig(server: {}, client: {}),
);

ContainerConfig _service(String name) => ContainerConfig(
  containerName: name,
  protocolConfig: const AwgProtocolConfig(server: {}, client: {}),
);

Server _server({List<ContainerConfig>? containers}) => Server(
  id: 'a',
  name: 'Berlin',
  hostName: '203.0.113.10',
  containers: containers ?? [_tunnel()],
  credentials: const ServerCredentials(userName: 'root', secretData: 'old'),
);

const ServerCredentials _newCredentials = ServerCredentials(
  userName: 'root',
  secretData: 'new',
);

const ServerCredentials _sameCredentials = ServerCredentials(
  userName: 'root',
  secretData: 'old',
);

/// Records what a rebuild did with each container, in order, and answers as
/// told.
final class _FakeGuard implements RebuildGuard {
  _FakeGuard({
    this.keeps = true,
    this.givesBack = true,
    this.readyOnes = const {'amnezia-awg2', 'amnezia-socks5proxy'},
    this.settles = true,
    this.lostAnswers = const {},
    this.lostOnce = const {},
  });

  final bool keeps;
  final bool givesBack;
  final Set<String> readyOnes;
  final bool settles;

  /// The calls whose answer never comes, as [calls] names them.
  final Set<String> lostAnswers;

  /// As [lostAnswers], for the first call alone.
  final Set<String> lostOnce;
  final List<String> calls = <String>[];

  void _called(String call) {
    final first = !calls.contains(call);
    calls.add(call);
    if (lostAnswers.contains(call) || first && lostOnce.contains(call)) {
      throw const SshFailure(SshFailureReason.timeout);
    }
  }

  @override
  Future<void> recover(SshSession session, String containerName) async {
    calls.add('recover $containerName');
  }

  @override
  Future<bool> keep(SshSession session, String containerName) async {
    _called('keep $containerName');
    return keeps;
  }

  @override
  Future<GiveBack> giveBack(SshSession session, String containerName) async {
    _called('back $containerName');
    return givesBack ? GiveBack.returned : GiveBack.failed;
  }

  @override
  Future<bool> ready(SshSession session, String containerName) async {
    calls.add('ready $containerName');
    return readyOnes.contains(containerName);
  }

  @override
  Future<bool> settle(SshSession session, String containerName) async {
    _called('settle $containerName');
    return settles;
  }

  @override
  Future<void> release(SshSession session, String containerName) async {
    _called('release $containerName');
  }
}

void main() {
  late FakeSshSession source;
  late FakeSshSession target;
  late List<String> installed;

  /// What each container install was handed.
  late List<ContainerConfig> configs;

  /// What was taken off the destination before it was installed again, in order.
  late List<String> cleared;

  late _FakeGuard guard;

  /// Whether each container install was told it rebuilds in place.
  late List<bool> toldInPlace;

  /// The records the move wrote down, and what writing one answers.
  late List<Server> recorded;
  late Result<void> recording;

  Future<Result<void>> record(Server moved) async {
    recorded.add(moved);
    return recording;
  }

  ServerMover moverWith({
    Stream<InstallProgress> Function()? onContainer,
    Stream<InstallProgress> Function()? onService,
    AppFailure? clearing,
    _FakeGuard? withGuard,
    void Function()? onRead,
  }) => ServerMover(
    openSource: () async {
      onRead?.call();
      return source;
    },
    openTarget: () async => target,
    guard: guard = withGuard ?? _FakeGuard(),
    clearContainer: (session, container, {required hostName}) async {
      cleared.add(container.wireName);
      if (clearing != null) throw clearing;
    },
    installContainer:
        (
          session,
          container,
          config, {
          required hostName,
          required credentials,
          required inPlace,
        }) {
          toldInPlace.add(inPlace);
          installed.add(config.containerName);
          configs.add(config);
          return onContainer?.call() ?? const Stream<InstallProgress>.empty();
        },
    installService: (session, server, service, config) {
      installed.add(config.containerName);
      return onService?.call() ?? const Stream<InstallProgress>.empty();
    },
  );

  setUp(() {
    installed = <String>[];
    configs = <ContainerConfig>[];
    cleared = <String>[];
    toldInPlace = <bool>[];
    recorded = <Server>[];
    recording = const Result.success(null);
    source = FakeSshSession()..answer('od -An -v -tx1', stdout: _dump);
    target = FakeSshSession()..answer('od -An -v -tx1', stdout: _dump);
  });

  group('a move onto another machine', () {
    test('reads, installs, restores and ends with the record moved', () async {
      final events = await moverWith()
          .move(
            _server(),
            hostName: '198.51.100.7',
            sameMachine: false,
            record: record,
            credentials: _newCredentials,
          )
          .toList();

      expect(
        events.whereType<MigrationRunning>().map((event) => event.stage),
        containsAllInOrder(<MigrationStage>[
          MigrationStage.reading,
          MigrationStage.installing,
          MigrationStage.restoring,
        ]),
      );

      final finished = events.last as MigrationSucceeded;
      expect(finished.server.hostName, '198.51.100.7');
      expect(finished.server.credentials?.secretData, 'new');
      expect(finished.server.id, 'a');
    });

    test('a server that cannot be read installs nothing anywhere', () async {
      source.answer('docker cp', exitCode: 1);

      final events = await moverWith()
          .move(
            _server(),
            hostName: '198.51.100.7',
            sameMachine: false,
            record: record,
            credentials: _newCredentials,
          )
          .toList();

      final failure = events.last as MigrationFailed;
      expect(failure.stage, MigrationStage.reading);
      expect(failure.sourceIsWhole, isTrue);
      expect(installed, isEmpty);
      expect(target.commands, isEmpty);
    });

    test('an earlier AmneziaDNS is laid out anew before it is read', () async {
      await moverWith()
          .move(
            _server(
              containers: [_tunnel(), _service(AmneziaDns.containerName)],
            ),
            hostName: '198.51.100.7',
            credentials: _newCredentials,
            sameMachine: false,
            record: record,
          )
          .toList();

      final adopt = source.commands.indexWhere(
        (command) => command.contains(AmneziaDns.includeLine),
      );
      final read = source.commands.indexWhere(
        (command) => command.contains(
          "'${AmneziaDns.containerName}:${AmneziaDns.dataDirectory}/.'",
        ),
      );
      expect(adopt, isNonNegative);
      expect(adopt, lessThan(read));
    });

    test(
      'an install that fails says the old machine is no longer alone',
      () async {
        final events =
            await moverWith(
                  onContainer: () => Stream<InstallProgress>.value(
                    const InstallFailed(
                      <InstallStep>[InstallStep.buildContainer],
                      InstallStep.buildContainer,
                      ServerFailure(ServerFailureReason.dockerFailed),
                    ),
                  ),
                )
                .move(
                  _server(),
                  hostName: '198.51.100.7',
                  sameMachine: false,
                  record: record,
                  credentials: _newCredentials,
                )
                .toList();

        final failure = events.last as MigrationFailed;
        expect(failure.stage, MigrationStage.installing);
        expect(failure.sourceIsWhole, isFalse);
      },
    );

    test('the old machine is stopped and nothing of it is removed', () async {
      final events = await moverWith()
          .move(
            _server(),
            hostName: '198.51.100.7',
            sameMachine: false,
            record: record,
            credentials: _newCredentials,
          )
          .toList();

      expect((events.last as MigrationSucceeded).sourceRetired, isTrue);
      expect(
        source.commands.where((command) => command.contains('docker stop')),
        hasLength(1),
      );
      expect(
        source.commands.any((command) => command.contains('docker rm')),
        isFalse,
      );
    });

    test(
      'the record points at the new machine before the old one stops',
      () async {
        var stoppedFirst = true;
        Future<Result<void>> recordBeforeStop(Server moved) async {
          stoppedFirst = source.commands.any(
            (command) => command.contains('docker stop'),
          );
          return record(moved);
        }

        final events = await moverWith()
            .move(
              _server(),
              hostName: '198.51.100.7',
              credentials: _newCredentials,
              sameMachine: false,
              record: recordBeforeStop,
            )
            .toList();

        expect((events.last as MigrationSucceeded).sourceRetired, isTrue);
        expect(recorded.single.hostName, '198.51.100.7');
        expect(stoppedFirst, isFalse);
      },
    );

    test('a record not written down leaves the old machine running', () async {
      recording = const Result.failure(
        StorageFailure(StorageFailureReason.writeFailed),
      );

      final events = await moverWith()
          .move(
            _server(),
            hostName: '198.51.100.7',
            credentials: _newCredentials,
            sameMachine: false,
            record: record,
          )
          .toList();

      final failed = events.last as MigrationFailed;
      expect(
        failed.failure,
        const StorageFailure(StorageFailureReason.writeFailed),
      );
      expect(failed.sourceIsWhole, isFalse);
      expect(events.whereType<MigrationSucceeded>(), isEmpty);
      expect(
        source.commands.any((command) => command.contains('docker stop')),
        isFalse,
      );
    });

    test('one machine reached by two addresses is refused untouched', () async {
      source.answer('docker inspect', stdout: 'c0ffee\n');
      target.answer('docker inspect', stdout: 'c0ffee\n');

      final events = await moverWith()
          .move(
            _server(),
            hostName: '198.51.100.7',
            credentials: _newCredentials,
            sameMachine: false,
            record: record,
          )
          .toList();

      final failed = events.last as MigrationFailed;
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.sameMachine),
      );
      expect(failed.sourceIsWhole, isTrue);
      expect(cleared, isEmpty);
      expect(installed, isEmpty);
      expect(recorded, isEmpty);
      expect(
        source.commands.any((command) => command.contains('docker stop')),
        isFalse,
      );
    });

    test(
      'two machines with containers of their own are moved between',
      () async {
        source.answer('docker inspect', stdout: 'c0ffee\n');
        target.answer('docker inspect', stdout: 'decade\n');

        final events = await moverWith()
            .move(
              _server(),
              hostName: '198.51.100.7',
              credentials: _newCredentials,
              sameMachine: false,
              record: record,
            )
            .toList();

        expect(events.last, isA<MigrationSucceeded>());
      },
    );

    test('a stop once read ends the move with nothing touched', () async {
      late ServerMover mover;
      mover = moverWith(onRead: () => mover.cancel());

      final events = await mover
          .move(
            _server(),
            hostName: '198.51.100.7',
            credentials: _newCredentials,
            sameMachine: false,
            record: record,
          )
          .toList();

      expect(
        events.last,
        isA<MigrationCancelled>().having(
          (event) => event.sourceIsWhole,
          'sourceIsWhole',
          isTrue,
        ),
      );
      expect(events.last.isRunning, isFalse);
      expect(target.commands, isEmpty);
    });

    test('leaving it running is a choice the caller makes', () async {
      final events = await moverWith()
          .move(
            _server(),
            hostName: '198.51.100.7',
            sameMachine: false,
            record: record,
            credentials: _newCredentials,
            retireSource: false,
          )
          .toList();

      expect((events.last as MigrationSucceeded).sourceRetired, isFalse);
      expect(
        source.commands.any((command) => command.contains('docker stop')),
        isFalse,
      );
    });
  });

  group('a move onto the same machine', () {
    test('installs again and puts the accesses back', () async {
      final events = await moverWith()
          .move(
            _server(),
            hostName: '203.0.113.10',
            sameMachine: true,
            record: record,
            credentials: const ServerCredentials(
              userName: 'root',
              secretData: 'old',
            ),
          )
          .toList();

      expect(installed, ['amnezia-awg2']);
      expect(
        events.whereType<MigrationRunning>().map((event) => event.stage),
        contains(MigrationStage.restoring),
      );
      expect(events.last, isA<MigrationSucceeded>());
    });

    test('leaves the record as it was, the access key included', () async {
      final server = _server().copyWith(accessKey: 'ssh-ed25519 AAAA verqis');

      final events = await moverWith()
          .move(
            server,
            hostName: '203.0.113.10',
            sameMachine: true,
            record: record,
            credentials: _sameCredentials,
          )
          .toList();

      expect(recorded, isEmpty);
      expect((events.last as MigrationSucceeded).server, same(server));
    });

    test('the destination is cleared on a move as well', () async {
      await moverWith()
          .move(
            _server(),
            hostName: '198.51.100.7',
            sameMachine: false,
            record: record,
            credentials: _newCredentials,
          )
          .toList();

      expect(cleared, ['amnezia-awg2']);
    });

    test('takes the container off before installing it again', () async {
      await moverWith()
          .move(
            _server(),
            hostName: '203.0.113.10',
            sameMachine: true,
            record: record,
            credentials: const ServerCredentials(
              userName: 'root',
              secretData: 'old',
            ),
          )
          .toList();

      expect(cleared, ['amnezia-awg2']);
    });

    test(
      'a failure whose old container would not go back does not call it whole',
      () async {
        final events =
            await moverWith(
                  clearing: const ServerFailure(
                    ServerFailureReason.dockerFailed,
                  ),
                  withGuard: _FakeGuard(givesBack: false),
                )
                .move(
                  _server(),
                  hostName: '203.0.113.10',
                  sameMachine: true,
                  record: record,
                  credentials: const ServerCredentials(
                    userName: 'root',
                    secretData: 'old',
                  ),
                )
                .toList();

        final failure = events.last as MigrationFailed;
        expect(failure.stage, MigrationStage.installing);
        expect(failure.sourceIsWhole, isFalse);
      },
    );

    test('says it was the same machine', () async {
      final events = await moverWith()
          .move(
            _server(),
            hostName: '203.0.113.10',
            sameMachine: true,
            record: record,
            credentials: const ServerCredentials(
              userName: 'root',
              secretData: 'old',
            ),
          )
          .toList();

      expect(
        events.last,
        isA<MigrationSucceeded>().having(
          (event) => event.sameMachine,
          'sameMachine',
          isTrue,
        ),
      );
    });

    test('nothing is stopped, whatever was asked for', () async {
      await moverWith()
          .move(
            _server(),
            hostName: '203.0.113.10',
            sameMachine: true,
            record: record,
            credentials: const ServerCredentials(
              userName: 'root',
              secretData: 'old',
            ),
          )
          .toList();

      expect(
        source.commands.any((command) => command.contains('docker stop')),
        isFalse,
      );
    });
  });

  group('a rebuild that can go back', () {
    Future<List<MigrationProgress>> rebuild(
      ServerMover mover, {
      List<ContainerConfig>? containers,
    }) => mover
        .move(
          _server(containers: containers),
          hostName: '203.0.113.10',
          sameMachine: true,
          record: record,
          credentials: _sameCredentials,
        )
        .toList();

    test(
      'sets each container aside, checks the new one and lets it go',
      () async {
        final events = await rebuild(moverWith());

        expect(guard.calls, [
          'recover amnezia-awg2',
          'keep amnezia-awg2',
          'ready amnezia-awg2',
          'settle amnezia-awg2',
          'release amnezia-awg2',
        ]);
        expect(toldInPlace, [isTrue]);
        expect(events.last, isA<MigrationSucceeded>());
      },
    );

    test('a move onto another machine sets nothing aside', () async {
      await moverWith()
          .move(
            _server(),
            hostName: '198.51.100.7',
            sameMachine: false,
            record: record,
            credentials: _newCredentials,
          )
          .toList();

      expect(guard.calls, isEmpty);
      expect(toldInPlace, [isFalse]);
    });

    test('a container that would not be kept is not touched at all', () async {
      final events = await rebuild(
        moverWith(withGuard: _FakeGuard(keeps: false)),
      );

      final failed = events.last as MigrationFailed;
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.rebuildImageNotKept),
      );
      expect(failed.sourceIsWhole, isTrue);
      expect(failed.notRolledBack, isNull);
      expect(installed, isEmpty);
    });

    test('a failed install puts the kept container back', () async {
      final events = await rebuild(
        moverWith(
          onContainer: () => Stream.value(
            const InstallFailed(
              <InstallStep>[],
              InstallStep.buildContainer,
              ServerFailure(ServerFailureReason.dockerFailed),
            ),
          ),
        ),
      );

      final failed = events.last as MigrationFailed;
      expect(guard.calls, [
        'recover amnezia-awg2',
        'keep amnezia-awg2',
        'back amnezia-awg2',
      ]);
      expect(failed.notRolledBack, isEmpty);
      expect(failed.sourceIsWhole, isTrue);
      expect(
        events.whereType<MigrationRunning>().map((event) => event.stage),
        contains(MigrationStage.rollingBack),
      );
    });

    test('a new container that does not come up puts every one back', () async {
      final events = await rebuild(
        moverWith(withGuard: _FakeGuard(readyOnes: const {'amnezia-awg2'})),
        containers: [_tunnel(), _service('amnezia-socks5proxy')],
      );

      final failed = events.last as MigrationFailed;
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.rebuildNotReady),
      );
      expect(
        guard.calls,
        containsAllInOrder(['back amnezia-socks5proxy', 'back amnezia-awg2']),
      );
      expect(guard.calls, isNot(contains(startsWith('release'))));
    });

    test('what would not go back is named', () async {
      final events = await rebuild(
        moverWith(withGuard: _FakeGuard(givesBack: false, readyOnes: const {})),
      );

      final failed = events.last as MigrationFailed;
      expect(failed.notRolledBack, ['amnezia-awg2']);
      expect(failed.sourceIsWhole, isFalse);
    });

    test('one that would not answer leaves the rest to go back', () async {
      final events = await rebuild(
        moverWith(
          withGuard: _FakeGuard(
            readyOnes: const {'amnezia-awg2'},
            lostAnswers: const {'back amnezia-socks5proxy'},
          ),
        ),
        containers: [_tunnel(), _service('amnezia-socks5proxy')],
      );

      final failed = events.last as MigrationFailed;
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.rebuildNotReady),
      );
      expect(failed.notRolledBack, ['amnezia-socks5proxy']);
      expect(failed.sourceIsWhole, isFalse);
      expect(guard.calls.last, 'back amnezia-awg2');
    });

    test('a connection lost for good names every container', () async {
      source.dropAfter('pidof');
      final events =
          await ServerMover(
                openSource: () async => source,
                openTarget: () async => target,
                clearContainer: (
                  session,
                  container, {
                  required hostName,
                }) async {},
                installContainer: moverWith().installContainer,
                installService: moverWith().installService,
              )
              .move(
                _server(
                  containers: [
                    _service('amnezia-xray'),
                    _service('amnezia-sftp'),
                  ],
                ),
                hostName: '203.0.113.10',
                sameMachine: true,
                record: record,
                credentials: _sameCredentials,
              )
              .toList();

      final failed = events.last as MigrationFailed;
      expect(failed.notRolledBack, ['amnezia-sftp', 'amnezia-xray']);
      expect(failed.sourceIsWhole, isFalse);
    });

    test('a container set aside with no answer goes back too', () async {
      final events = await rebuild(
        moverWith(
          withGuard: _FakeGuard(lostAnswers: const {'keep amnezia-awg2'}),
        ),
      );

      expect(guard.calls.last, 'back amnezia-awg2');
      expect((events.last as MigrationFailed).notRolledBack, isEmpty);
    });

    test('a replaced container that is not removed fails nothing', () async {
      final events = await rebuild(
        moverWith(
          withGuard: _FakeGuard(lostAnswers: const {'release amnezia-awg2'}),
        ),
        containers: [_tunnel(), _service('amnezia-socks5proxy')],
      );

      expect(events.last, isA<MigrationSucceeded>());
      expect(guard.calls, isNot(contains(startsWith('back'))));
      expect(guard.calls.last, 'release amnezia-socks5proxy');
    });

    test(
      'a finished rebuild is marked again when the answer is lost',
      () async {
        final events = await rebuild(
          moverWith(
            withGuard: _FakeGuard(lostOnce: const {'settle amnezia-awg2'}),
          ),
        );

        expect(events.last, isA<MigrationSucceeded>());
        expect(guard.calls.where((call) => call.startsWith('settle')), [
          'settle amnezia-awg2',
          'settle amnezia-awg2',
        ]);
      },
    );

    test('one that cannot be marked finished goes back', () async {
      final events = await rebuild(
        moverWith(withGuard: _FakeGuard(settles: false)),
        containers: [_tunnel(), _service('amnezia-socks5proxy')],
      );

      final failed = events.last as MigrationFailed;
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.dockerFailed),
      );
      expect(
        guard.calls,
        containsAllInOrder(['back amnezia-socks5proxy', 'back amnezia-awg2']),
      );
      expect(guard.calls, isNot(contains(startsWith('release'))));
    });

    test('a stop between containers puts back what it touched', () async {
      late ServerMover mover;
      mover = moverWith(
        onContainer: () {
          mover.cancel();
          return const Stream<InstallProgress>.empty();
        },
      );

      await rebuild(
        mover,
        containers: [_tunnel(), _service('amnezia-socks5proxy')],
      );

      expect(guard.calls, [
        'recover amnezia-awg2',
        'recover amnezia-socks5proxy',
        'keep amnezia-awg2',
        'back amnezia-awg2',
      ]);
      expect(installed, ['amnezia-awg2']);
    });

    test('a stop ends the move and names what would not go back', () async {
      late ServerMover mover;
      mover = moverWith(
        withGuard: _FakeGuard(givesBack: false),
        onContainer: () {
          mover.cancel();
          return const Stream<InstallProgress>.empty();
        },
      );

      final events = await rebuild(mover);

      final stopped = events.last as MigrationCancelled;
      expect(stopped.notRolledBack, ['amnezia-awg2']);
      expect(stopped.sourceIsWhole, isFalse);
      expect(stopped.isRunning, isFalse);
    });
  });

  group('a port moved on the machine', () {
    const conf = '/opt/amnezia/awg/awg0.conf';

    Server listening() => _server(
      containers: const [
        ContainerConfig(
          containerName: 'amnezia-awg2',
          protocolConfig: AwgProtocolConfig(
            server: {'port': '55424'},
            client: {},
          ),
        ),
      ],
    );

    Future<List<MigrationProgress>> movePort(ServerMover mover) => mover
        .movePort(listening(), containerName: 'amnezia-awg2', port: 2000)
        .toList();

    setUp(() {
      source.containerFiles[conf] = '[Interface]\nListenPort = 55424\n';
    });

    test('builds the container again on it, accesses and all', () async {
      final events = await movePort(moverWith());

      expect(guard.calls, [
        'recover amnezia-awg2',
        'keep amnezia-awg2',
        'ready amnezia-awg2',
        'settle amnezia-awg2',
        'release amnezia-awg2',
      ]);
      expect(configs.single.protocolConfig.server['port'], '2000');
      expect(
        source.containerFiles[conf],
        contains('ListenPort = 2000\n'),
        reason: 'the archive came back with the old port',
      );
      final moved = (events.last as MigrationSucceeded).server;
      expect(moved.defaultContainer?.protocolConfig.server['port'], '2000');
    });

    test('a port taken on the machine is refused untouched', () async {
      source.answer('lsof', stdout: 'nginx 700 root 3u IPv4 UDP *:2000\n');

      final events = await movePort(moverWith());

      final failed = events.last as MigrationFailed;
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.portInUse),
      );
      expect(failed.sourceIsWhole, isTrue);
      expect(guard.calls, ['recover amnezia-awg2']);
      expect(installed, isEmpty);
    });

    test('a container that does not come up goes back as it was', () async {
      final events = await movePort(
        moverWith(withGuard: _FakeGuard(readyOnes: const {})),
      );

      final failed = events.last as MigrationFailed;
      expect(
        failed.failure,
        const ServerFailure(ServerFailureReason.rebuildNotReady),
      );
      expect(guard.calls, contains('back amnezia-awg2'));
      expect(failed.notRolledBack, isEmpty);
    });

    test('a replaced container that is not removed fails nothing', () async {
      final events = await movePort(
        moverWith(
          withGuard: _FakeGuard(lostAnswers: const {'release amnezia-awg2'}),
        ),
      );

      expect(events.last, isA<MigrationSucceeded>());
      expect(guard.calls, isNot(contains('back amnezia-awg2')));
    });

    test('one that cannot be marked finished goes back', () async {
      final events = await movePort(
        moverWith(withGuard: _FakeGuard(settles: false)),
      );

      expect(
        (events.last as MigrationFailed).failure,
        const ServerFailure(ServerFailureReason.dockerFailed),
      );
      expect(guard.calls.last, 'back amnezia-awg2');
    });

    test('a container that would not go back is named', () async {
      final events = await movePort(
        moverWith(
          withGuard: _FakeGuard(
            readyOnes: const {},
            lostAnswers: const {'back amnezia-awg2'},
          ),
        ),
      );

      final failed = events.last as MigrationFailed;
      expect(failed.notRolledBack, ['amnezia-awg2']);
      expect(failed.sourceIsWhole, isFalse);
    });
  });

  group('the Docker guard', () {
    test(
      'keeps the container stopped under another name, then drops it',
      () async {
        final session = FakeSshSession()
          ..answer('docker inspect', stdout: 'sha256:abc\n');
        final docker = DockerRebuildGuard();

        expect(await docker.keep(session, 'amnezia-awg2'), isTrue);
        expect(await docker.settle(session, 'amnezia-awg2'), isTrue);
        await docker.release(session, 'amnezia-awg2');

        final sent = session.commands.join('\n');
        expect(
          sent,
          contains("docker rename 'amnezia-awg2' 'amnezia-awg2-unfinished'"),
        );
        expect(
          sent,
          contains(
            "docker rename 'amnezia-awg2-unfinished' "
            "'amnezia-awg2-pre-rebuild'",
          ),
        );
        expect(sent, contains("docker rm 'amnezia-awg2-pre-rebuild'"));
        expect(sent, contains("docker rmi 'sha256:abc'"));
      },
    );

    test('brings back what an interrupted rebuild left aside', () async {
      final session = FakeSshSession();

      await DockerRebuildGuard().recover(session, 'amnezia-awg2');

      expect(
        session.commands.single,
        stringContainsInOrder([
          "if sudo -n docker container inspect 'amnezia-awg2-unfinished'; then",
          "docker rm -f 'amnezia-awg2'",
          "docker rename 'amnezia-awg2-unfinished' 'amnezia-awg2'",
        ]),
      );
    });

    test('what an earlier client left aside goes back only under a free '
        'name', () async {
      final session = FakeSshSession();

      await DockerRebuildGuard().recover(session, 'amnezia-awg2');

      expect(
        session.commands.single,
        stringContainsInOrder([
          "elif ! sudo -n docker container inspect 'amnezia-awg2'; then",
          "docker rename 'amnezia-awg2-pre-rebuild' 'amnezia-awg2'",
          "docker start 'amnezia-awg2'",
        ]),
      );
    });

    test('one still aside is not replaced by another', () async {
      final session = FakeSshSession();

      await DockerRebuildGuard().keep(session, 'amnezia-awg2');

      final sent = session.commands.last;
      expect(
        sent,
        startsWith(
          '! sudo -n docker container inspect '
          "'amnezia-awg2-unfinished' > /dev/null 2>&1 && {",
        ),
      );
      expect(sent, isNot(contains("rm -f 'amnezia-awg2-unfinished'")));
    });

    test('a container that is not there is not kept', () async {
      final session = FakeSshSession()..answer('docker inspect', exitCode: 1);

      expect(await DockerRebuildGuard().keep(session, 'amnezia-awg2'), isFalse);
      expect(
        session.commands.any((command) => command.contains('rename')),
        isFalse,
      );
    });

    test('gives back by name in place of the new container', () async {
      final session = FakeSshSession();

      expect(
        await DockerRebuildGuard().giveBack(session, 'amnezia-xray'),
        GiveBack.returned,
      );

      final sent = session.commands.single;
      expect(sent, contains("docker rm -f 'amnezia-xray'"));
      expect(
        sent,
        contains("docker rename 'amnezia-xray-unfinished' 'amnezia-xray'"),
      );
      expect(sent, contains("docker start 'amnezia-xray'"));
    });

    test('removes nothing where nothing was kept', () async {
      final session = FakeSshSession()
        ..answer('docker', stdout: 'never-aside\n');

      expect(
        await DockerRebuildGuard().giveBack(session, 'amnezia-xray'),
        GiveBack.neverAside,
      );
      expect(
        session.commands.single,
        startsWith(
          'if sudo -n docker container inspect '
          "'amnezia-xray-unfinished' > /dev/null 2>&1; then "
          "sudo -n docker rm -f 'amnezia-xray'",
        ),
      );
    });

    test('a container neither kept nor standing is a failure', () async {
      final session = FakeSshSession()..answer('docker', exitCode: 1);

      expect(
        await DockerRebuildGuard().giveBack(session, 'amnezia-xray'),
        GiveBack.failed,
      );
    });
  });

  group('what travels', () {
    test('a tunnel and the services that carry an identity', () {
      final paths = migratedPathsOf(
        _server(
          containers: [
            _tunnel(),
            _service('amnezia-torwebsite'),
            _service('amnezia-sftp'),
          ],
        ),
      );

      expect(paths['amnezia-awg2'], '/opt/amnezia/awg');
      expect(paths['amnezia-torwebsite'], '/var/lib/tor/hidden_service');
      expect(paths.containsKey('amnezia-sftp'), isFalse);
    });

    test('a container this build does not know is left alone', () {
      final paths = migratedPathsOf(
        _server(
          containers: [
            const ContainerConfig(
              containerName: 'amnezia-somethingelse',
              protocolConfig: AwgProtocolConfig(server: {}, client: {}),
            ),
          ],
        ),
      );

      expect(paths, isEmpty);
    });
  });
}
