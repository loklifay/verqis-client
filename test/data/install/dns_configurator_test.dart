import 'dart:convert';
import 'dart:io';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/amnezia_dns_upstream.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:flutter_test/flutter_test.dart';

import '../posix_shell.dart';
import '../ssh/fake_ssh_session.dart';

const String _upstream = '''
forward-zone:
   name: .
   forward-tls-upstream: yes
   forward-addr: 1.1.1.1@853#cloudflare-dns.com
''';

const String _forwardRecords =
    '${AmneziaDns.edeLine}\n${AmneziaDns.includeLine}\n'
    '${AmneziaDns.forwardIncludeLine}\n';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSshSession session;

  setUp(() {
    session = FakeSshSession();
    session.containerFiles[AmneziaDns.forwardFile] = _forwardRecords;
    session.containerFiles[AmneziaDns.upstreamFile] = _upstream;
  });

  group('the refusal list', () {
    test('a name becomes one line the resolver understands', () {
      final config = unboundZones(['xn--p1ai', 'example.ru']);

      expect(config, contains('local-zone: "xn--p1ai." always_nxdomain'));
      expect(config, contains('local-zone: "example.ru." always_nxdomain'));
    });

    test('the same name twice is one line', () {
      final config = unboundZones(['ru', 'ru']);

      expect('local-zone'.allMatches(config).length, 1);
    });

    test('an empty list is still a file, and says who wrote it', () {
      final config = unboundZones(const []);

      expect(config, contains('Verqis'));
      expect(config, isNot(contains('local-zone')));
    });
  });

  group('telling the resolver', () {
    test('the include the image wrote is left alone', () async {
      await writeRefusedZones(session: session, names: ['ru']);

      expect(session.containerFiles[AmneziaDns.forwardFile], _forwardRecords);
      expect(session.commands, isNot(contains(contains('sed -i'))));
    });
  });

  group('a list the resolver does not take', () {
    setUp(() {
      session.containerFiles[AmneziaDns.zonesFile] = unboundZones(['ru']);
    });

    test('the whole write runs under one lock on the host', () async {
      await writeRefusedZones(session: session, names: ['cn']);

      final locked = session.commands.where(
        (command) => command.startsWith('sudo flock'),
      );
      expect(locked, hasLength(1));
      expect(
        locked.single,
        allOf(contains('unbound-checkconf'), contains('docker restart')),
      );
      expect(
        session.containerFiles[AmneziaDns.zonesFile],
        contains('"cn." always_nxdomain'),
      );
    });

    test(
      'the new list is taken once unbound answers over both transports',
      () async {
        await writeRefusedZones(session: session, names: ['cn']);

        expect(
          session.commands.single,
          allOf(
            contains('answers -u localhost'),
            contains('answers -t localhost'),
          ),
        );
      },
    );

    for (final (said, what) in [
      ('verqis_dns=refused', 'one unbound-checkconf refuses'),
      ('verqis_dns=rolled_back', 'one unbound does not come back with'),
    ]) {
      test('$what is a failure, and the list stays', () async {
        session.answer('sudo flock', stdout: '$said\n');

        await expectLater(
          writeRefusedZones(session: session, names: ['cn']),
          throwsA(const ServerFailure(ServerFailureReason.containerRefused)),
        );
        expect(
          session.containerFiles[AmneziaDns.zonesFile],
          isNot(contains('"cn."')),
        );
      });
    }

    test(
      'each write stages under a name of its own and swaps only that',
      () async {
        await writeRefusedZones(session: session, names: ['cn']);
        await writeRefusedZones(session: session, names: ['ir']);

        final staged = [
          for (final upload in session.containerUploads) upload.path,
        ];
        expect(staged, hasLength(2));
        expect(staged.toSet(), hasLength(2));
        final transactions = session.commands.where(
          (command) => command.startsWith('sudo flock'),
        );
        for (final (index, transaction) in transactions.indexed) {
          expect(transaction, contains('mv -f ${staged[index]} '));
          expect(transaction, isNot(contains(staged[1 - index])));
        }
        expect(
          session.containerFiles[AmneziaDns.zonesFile],
          contains('"ir." always_nxdomain'),
        );
      },
    );

    test('a write marks itself unfinished until unbound answers', () async {
      await writeRefusedZones(session: session, names: ['cn']);

      final transaction = session.commands.single;
      const pending = '${AmneziaDns.zonesFile}.pending';
      final marked = transaction.indexOf('> $pending');
      final swapped = transaction.indexOf(
        'mv -f ${session.containerUploads.single.path} ',
      );
      final cleared = transaction.lastIndexOf('rm -f $pending');
      expect(marked, isNonNegative);
      expect(marked, lessThan(swapped));
      expect(cleared, greaterThan(transaction.indexOf(amneziaDnsReady)));
    });

    test(
      'an unfinished write of any file is put back first, under the lock',
      () async {
        await writeRefusedZones(session: session, names: ['cn']);

        final transaction = session.commands.single;
        final swap = transaction.indexOf(
          'mv -f ${session.containerUploads.single.path} ',
        );
        for (final file in [
          AmneziaDns.upstreamFile,
          AmneziaDns.zonesFile,
          AmneziaDns.devicesFile,
        ]) {
          final recovered = transaction.indexOf('[ -f $file.pending ]');
          expect(recovered, isNonNegative, reason: file);
          expect(recovered, lessThan(swap), reason: file);
        }
        expect(transaction, contains('verqis_dns=recovered'));
      },
    );

    test('a restart that fails puts the list back', () async {
      session.answer(
        'sudo flock',
        exitCode: 1,
        stdout:
            'Error response from daemon: Cannot restart container amnezia-dns\n'
            'verqis_dns=rolled_back\n',
      );

      await expectLater(
        writeRefusedZones(session: session, names: ['cn']),
        throwsA(const ServerFailure(ServerFailureReason.containerRefused)),
      );
    });

    test('a list put back that unbound does not come back with is said '
        'apart', () async {
      session.answer('sudo flock', stdout: 'verqis_dns=stuck\n');

      await expectLater(
        writeRefusedZones(session: session, names: ['cn']),
        throwsA(const ServerFailure(ServerFailureReason.serviceNotListening)),
      );
    });

    test('a list changed since it was read is not written over', () async {
      final read = await readRefusedZones(session);
      session.containerFiles[AmneziaDns.zonesFile] = unboundZones(['ru', 'by']);

      await expectLater(
        writeRefusedZones(
          session: session,
          names: [...read.names, 'cn'],
          replacing: read.file,
        ),
        throwsA(const ServerFailure(ServerFailureReason.changedElsewhere)),
      );
      expect(
        session.containerFiles[AmneziaDns.zonesFile],
        unboundZones(['ru', 'by']),
      );
      expect(session.commands, isNot(contains(startsWith('sudo flock'))));
    });

    test('the list read is compared again under the lock', () async {
      final read = await readRefusedZones(session);

      await writeRefusedZones(
        session: session,
        names: [...read.names, 'cn'],
        replacing: read.file,
      );

      final copy = session.containerUploads.last;
      expect(copy.path, endsWith('.read'));
      expect(copy.text, read.file);
      expect(
        session.commands.single,
        allOf(contains('cmp -s ${copy.path} '), contains('rm -f ${copy.path}')),
      );
    });

    test('a list changed while waiting for the lock is a failure', () async {
      final read = await readRefusedZones(session);
      session.answer('sudo flock', stdout: 'verqis_dns=changed\n');

      await expectLater(
        writeRefusedZones(
          session: session,
          names: [...read.names, 'cn'],
          replacing: read.file,
        ),
        throwsA(const ServerFailure(ServerFailureReason.changedElsewhere)),
      );
      expect(
        session.containerFiles[AmneziaDns.zonesFile],
        isNot(contains('"cn."')),
      );
    });

    test('a container that is gone is said to be gone', () async {
      session.answer(
        'sudo flock',
        exitCode: 1,
        stdout: 'Error response from daemon: No such container: amnezia-dns',
      );

      await expectLater(
        writeRefusedZones(session: session, names: ['cn']),
        throwsA(const ServerFailure(ServerFailureReason.containerMissing)),
      );
    });

    test('the list already there is not written again', () async {
      await writeRefusedZones(session: session, names: ['ru']);

      expect(
        session.commands.where((command) => command.startsWith('sudo flock')),
        isEmpty,
      );
    });

    test('the list already there but left unfinished is written again, so '
        'the unfinished write is put back first', () async {
      session.containerFiles['${AmneziaDns.zonesFile}.pending'] = 'existed\n';

      await writeRefusedZones(session: session, names: ['ru']);

      expect(
        session.commands.where((command) => command.startsWith('sudo flock')),
        hasLength(1),
      );
    });

    test('an unfinished write that could not be put back is a failure, '
        'and nothing is written', () async {
      session.answer(
        'sudo flock',
        exitCode: 1,
        stdout: 'verqis_dns=unrecovered\n',
      );

      await expectLater(
        writeRefusedZones(session: session, names: ['cn']),
        throwsA(const ServerFailure(ServerFailureReason.dockerFailed)),
      );
    });
  });

  group('an unfinished write in a stopped resolver', () {
    setUp(() => session.containerFiles.remove(AmneziaDns.forwardFile));

    test('is put back by a helper with its volumes before the write', () async {
      await writeRefusedZones(session: session, names: ['cn']);

      final helper = session.commands.indexWhere(
        (command) =>
            command.contains('--volumes-from ${AmneziaDns.containerName}'),
      );
      final write = session.commands.indexWhere(
        (command) => command.contains('unbound-checkconf'),
      );
      expect(helper, isNonNegative);
      expect(helper, lessThan(write));
    });

    test('that cannot be put back stops the write', () async {
      session.answer('sudo flock', stdout: 'verqis_dns=unrecovered\n');

      await expectLater(
        writeRefusedZones(session: session, names: ['cn']),
        throwsA(const ServerFailure(ServerFailureReason.dockerFailed)),
      );
      expect(
        session.commands.where(
          (command) => command.contains('unbound-checkconf'),
        ),
        isEmpty,
      );
    });
  });

  group('an unfinished write under a shell', () {
    final String? shell = posixShell();
    late Directory sandbox;

    const String unfinished = '"cn." refuse\n';
    const String previous = '"ru." refuse\n';

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('amnezia-dns');
      Directory('${sandbox.path}/bin').createSync();
      for (final MapEntry(key: name, value: script) in _stubs.entries) {
        File('${sandbox.path}/bin/$name').writeAsStringSync(script);
      }
      final marked = Process.runSync(
        shell!,
        ['-c', 'chmod +x bin/*'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );
      expect(marked.exitCode, 0, reason: '${marked.stderr}');
      File('${sandbox.path}/stuck').createSync();

      session.containerFiles[AmneziaDns.zonesFile] = unfinished;
      _sandboxed(sandbox, AmneziaDns.zonesFile).writeAsStringSync(unfinished);
      _sandboxed(
        sandbox,
        '${AmneziaDns.zonesFile}.bak',
      ).writeAsStringSync(previous);
      _sandboxed(
        sandbox,
        '${AmneziaDns.zonesFile}.pending',
      ).writeAsStringSync('existed\n');
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    Future<ProcessResult> inSandbox(String command) =>
        _inSandbox(shell!, sandbox, command);

    /// The transaction a write of `ir` sends, run in [sandbox].
    Future<ProcessResult> transaction() async {
      await writeRefusedZones(session: session, names: ['ir']);
      final staged = session.containerUploads.single;
      _sandboxed(sandbox, staged.path).writeAsStringSync(staged.text);
      return inSandbox(
        session.commands.singleWhere(
          (command) => command.contains('unbound-checkconf'),
        ),
      );
    }

    test(
      'keeps its mark and its previous file, and is not written over',
      () async {
        final result = await transaction();

        expect(result.stdout, isNot(contains(amneziaDnsWritten)));
        expect(result.stdout, contains('verqis_dns=unrecovered'));
        expect(result.exitCode, isNot(0));
        expect(
          _sandboxed(sandbox, '${AmneziaDns.zonesFile}.pending').existsSync(),
          isTrue,
        );
        expect(
          _sandboxed(sandbox, '${AmneziaDns.zonesFile}.bak').readAsStringSync(),
          previous,
        );
        expect(
          _sandboxed(sandbox, AmneziaDns.zonesFile).readAsStringSync(),
          unfinished,
        );
      },
      skip: shellSkip(shell),
    );

    test('one in a stopped resolver is put back by a helper, and the resolver '
        'started', () async {
      File('${sandbox.path}/stuck').deleteSync();
      session.containerFiles.remove(AmneziaDns.forwardFile);
      await writeRefusedZones(session: session, names: ['ir']);

      final result = await inSandbox(
        session.commands.singleWhere(
          (command) => command.contains('--volumes-from'),
        ),
      );

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(
        _sandboxed(sandbox, AmneziaDns.zonesFile).readAsStringSync(),
        previous,
      );
      expect(
        _sandboxed(sandbox, '${AmneziaDns.zonesFile}.pending').existsSync(),
        isFalse,
      );
      expect(File('${sandbox.path}/restarted').existsSync(), isTrue);
    }, skip: shellSkip(shell));

    test(
      'a refused write whose put-back fails keeps its mark for the next one',
      () async {
        _sandboxed(sandbox, '${AmneziaDns.zonesFile}.pending').deleteSync();
        _sandboxed(sandbox, '${AmneziaDns.zonesFile}.bak').deleteSync();
        File('${sandbox.path}/refuse').createSync();

        final result = await transaction();

        expect(result.stdout, isNot(contains('verqis_dns=refused')));
        expect(result.exitCode, isNot(0));
        expect(
          _sandboxed(sandbox, '${AmneziaDns.zonesFile}.pending').existsSync(),
          isTrue,
        );
        expect(
          _sandboxed(sandbox, '${AmneziaDns.zonesFile}.bak').readAsStringSync(),
          unfinished,
        );
      },
      skip: shellSkip(shell),
    );

    test('copies staged and left an hour ago go, nothing else', () async {
      final stale = [
        '${AmneziaDns.upstreamFile}.new.0a1b2c3d',
        '${AmneziaDns.zonesFile}.new.0a1b2c3d.read',
        '${AmneziaDns.devicesFile}.new.ffffffff',
      ];
      final kept = [
        '${AmneziaDns.zonesFile}.new.12345678',
        '${AmneziaDns.upstreamFile}.new.0a1b2c3d.other',
        AmneziaDns.keptForwardingFile,
      ];
      final hourAgo = DateTime.now().subtract(const Duration(minutes: 61));
      for (final path in [...stale, ...kept]) {
        _sandboxed(sandbox, path).writeAsStringSync('staged\n');
      }
      for (final path in [...stale, ...kept.skip(1)]) {
        _sandboxed(sandbox, path).setLastModifiedSync(hourAgo);
      }

      await transaction();

      for (final path in stale) {
        expect(_sandboxed(sandbox, path).existsSync(), isFalse, reason: path);
      }
      for (final path in [...kept, '${AmneziaDns.zonesFile}.pending']) {
        expect(_sandboxed(sandbox, path).existsSync(), isTrue, reason: path);
      }
    }, skip: shellSkip(shell));
  });

  group('a resolver installed before the data directory', () {
    setUp(() {
      session.containerFiles[AmneziaDns.forwardFile] =
          'include: ${AmneziaDns.configDirectory}/amnezia-zones.conf\n'
          '$_upstream';
    });

    test('has its files moved before anything is written', () async {
      await writeRefusedZones(session: session, names: ['ru']);

      final adopt = session.commands.indexWhere(
        (command) => command.contains('sed -i'),
      );
      final restart = session.commands.indexWhere(
        (command) => command.contains('docker restart'),
      );
      expect(adopt, isNonNegative);
      expect(adopt, lessThan(restart));
      expect(
        session.commands[adopt],
        allOf(
          contains('amnezia-zones.conf ${AmneziaDns.zonesFile}'),
          contains("1i ${AmneziaDns.includeLine}"),
        ),
      );
    });

    test('is moved before the list is read', () async {
      await readRefusedZones(session);

      expect(session.commands.first, contains('sed -i'));
    });

    test('a move the container refuses is a failure', () async {
      session.answer('sed -i', exitCode: 1, stderr: 'sed: read-only');

      expect(
        writeRefusedZones(session: session, names: ['ru']),
        throwsA(const ServerFailure(ServerFailureReason.dockerFailed)),
      );
    });
  });

  group('a resolver an older client set up', () {
    final String? shell = posixShell();
    late Directory sandbox;

    final String legacyForward =
        '${AmneziaDns.edeLine}\n'
        'include: ${AmneziaDns.legacyDataDirectory}/*.conf\n'
        'include: ${AmneziaDns.legacyDataDirectory}/forward/*.conf\n';

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('verqis-dns');
      Directory('${sandbox.path}/bin').createSync();
      for (final MapEntry(key: name, value: script) in _stubs.entries) {
        File('${sandbox.path}/bin/$name').writeAsStringSync(script);
      }
      final marked = Process.runSync(
        shell!,
        ['-c', 'chmod +x bin/*'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );
      expect(marked.exitCode, 0, reason: '${marked.stderr}');

      session.containerFiles[AmneziaDns.forwardFile] = legacyForward;
      _sandboxed(
        sandbox,
        AmneziaDns.forwardFile,
      ).writeAsStringSync(legacyForward.replaceAll('/opt/', 'opt/'));
      _sandboxed(
        sandbox,
        '${AmneziaDns.legacyDataDirectory}/zones.conf',
      ).writeAsStringSync('local-zone: "ru." refuse\n');
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    test('has its files read by the new path, where they lie', () async {
      await readRefusedZones(session);

      final result = await _inSandbox(shell!, sandbox, session.commands.first);

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(
        File('${sandbox.path}/${AmneziaDns.zonesFile.substring(1)}')
            .readAsStringSync(),
        'local-zone: "ru." refuse\n',
      );
      expect(
        File('${sandbox.path}/${AmneziaDns.forwardFile.substring(1)}')
            .readAsStringSync(),
        '${AmneziaDns.edeLine}\n'
                '${AmneziaDns.includeLine}\n'
                '${AmneziaDns.forwardIncludeLine}\n'
            .replaceAll('/opt/', 'opt/'),
      );
    }, skip: shellSkip(shell));
  });

  group('a resolver installed before the forward directory', () {
    setUp(() {
      session.containerFiles[AmneziaDns.forwardFile] =
          '${AmneziaDns.includeLine}\n$_upstream';
      session.containerFiles.remove(AmneziaDns.upstreamFile);
    });

    test('has its forward-zone moved before the mode is read', () async {
      await readAmneziaDnsForwarding(session);

      final adopt = session.commands.first;
      expect(adopt, startsWith('sudo flock'));
      expect(
        adopt,
        allOf(
          contains(r'/^[[:space:]]*forward-zone:/,$p'),
          contains(r'/^[[:space:]]*forward-zone:/,$d'),
          contains('>> ${AmneziaDns.forwardFile}'),
          contains('unbound-checkconf'),
        ),
      );
    });

    test('a move unbound would not start with is put back', () async {
      await readAmneziaDnsForwarding(session);

      expect(
        session.commands.first,
        contains(
          'mv -f ${AmneziaDns.forwardFile}.adopt ${AmneziaDns.forwardFile}',
        ),
      );
    });
  });

  group('a resolver installed before the Extended DNS Errors', () {
    setUp(() {
      session.containerFiles[AmneziaDns.forwardFile] =
          '${AmneziaDns.includeLine}\n${AmneziaDns.forwardIncludeLine}\n';
    });

    test('is told to say why it refuses, and keeps going without it where '
        'unbound does not know the option', () async {
      await readAmneziaDnsForwarding(session);

      final adopt = session.commands.first;
      expect(adopt, startsWith('sudo flock'));
      expect(
        adopt,
        allOf(
          contains('1i ${AmneziaDns.edeLine}'),
          contains('/^${AmneziaDns.edeLine}\$/d'),
          contains('unbound-checkconf'),
        ),
      );
    });

    test('one that says so already is left alone', () async {
      session.containerFiles[AmneziaDns.forwardFile] = _forwardRecords;

      await readAmneziaDnsForwarding(session);

      expect(session.commands, everyElement(isNot(contains('sed -i'))));
    });
  });

  group('forwarding or recursion', () {
    test('a forward-zone in the directory is forwarding', () async {
      expect((await readAmneziaDnsForwarding(session)).recursive, isFalse);
    });

    test('a directory without one is recursion', () async {
      session.containerFiles.remove(AmneziaDns.upstreamFile);

      expect((await readAmneziaDnsForwarding(session)).recursive, isTrue);
    });

    test('recursion is written as a file with no forward-zone', () async {
      await writeAmneziaDnsRecursion(
        session: session,
        recursive: true,
        replacing: (await readAmneziaDnsForwarding(session)).file,
      );

      final written = session.containerFiles[AmneziaDns.upstreamFile]!;
      expect(written, isNot(contains('forward-zone')));
      expect((await readAmneziaDnsForwarding(session)).recursive, isTrue);
      expect(
        session.commands.where((command) => command.startsWith('sudo flock')),
        hasLength(1),
      );
    });

    test('recursion is asked from its own file, before anything is swapped, '
        'past the cache', () async {
      await writeAmneziaDnsRecursion(
        session: session,
        recursive: true,
        replacing: (await readAmneziaDnsForwarding(session)).file,
      );

      final candidate = session.containerUploads.first;
      expect(candidate.text, isNot(contains('forward-zone')));
      expect(candidate.path, isNot(endsWith('.conf')));
      final asked = session.commands.indexWhere(
        (command) => command.contains('unbound-host'),
      );
      expect(
        session.commands[asked],
        allOf(contains(candidate.path), contains('rm -f ${candidate.path}')),
      );
      expect(
        asked,
        lessThan(
          session.commands.indexWhere(
            (command) => command.startsWith('sudo flock'),
          ),
        ),
      );
    });

    test(
      'recursion the server gets no answer through keeps forwarding',
      () async {
        session.answer('unbound-host', stdout: '');

        await expectLater(
          writeAmneziaDnsRecursion(
            session: session,
            recursive: true,
            replacing: (await readAmneziaDnsForwarding(session)).file,
          ),
          throwsA(
            const ServerFailure(ServerFailureReason.resolverRootsUnreachable),
          ),
        );
        expect(session.containerFiles[AmneziaDns.upstreamFile], _upstream);
        expect(session.commands, isNot(contains(startsWith('sudo flock'))));
      },
    );

    test('forwarding goes back to what the image starts with', () async {
      session.containerFiles[AmneziaDns.upstreamFile] = '# nothing\n';

      await writeAmneziaDnsRecursion(
        session: session,
        recursive: false,
        replacing: (await readAmneziaDnsForwarding(session)).file,
      );

      expect(
        session.containerFiles[AmneziaDns.upstreamFile],
        forwardingToCloudflare,
      );
    });

    test(
      'forwarding the server gets no answer through keeps recursion',
      () async {
        const recursion = '# recursion\n';
        session.containerFiles[AmneziaDns.upstreamFile] = recursion;
        session.answer('unbound-host', stdout: '');

        await expectLater(
          writeAmneziaDnsRecursion(
            session: session,
            recursive: false,
            replacing: (await readAmneziaDnsForwarding(session)).file,
          ),
          throwsA(
            const ServerFailure(
              ServerFailureReason.resolverForwardingUnreachable,
            ),
          ),
        );
        expect(session.containerUploads.single.text, forwardingToCloudflare);
        expect(session.containerFiles[AmneziaDns.upstreamFile], recursion);
        expect(session.commands, isNot(contains(startsWith('sudo flock'))));
      },
    );

    test('the forwarding recursion replaces is kept under the host lock, and '
        'outside what unbound includes', () async {
      await writeAmneziaDnsRecursion(
        session: session,
        recursive: true,
        replacing: (await readAmneziaDnsForwarding(session)).file,
      );

      final transaction = session.commands.singleWhere(
        (command) => command.startsWith('sudo flock'),
      );
      expect(
        transaction,
        contains(
          'cp -p ${AmneziaDns.upstreamFile} '
          '${AmneziaDns.keptForwardingFile}',
        ),
      );
      expect(AmneziaDns.keptForwardingFile, isNot(endsWith('.conf')));
    });

    test(
      'forwarding comes back as it was kept, not as the image default',
      () async {
        const owned =
            'forward-zone:\n'
            '   name: .\n'
            '   forward-tls-upstream: yes\n'
            '   forward-addr: 9.9.9.9@853#dns.quad9.net\n';
        session.containerFiles[AmneziaDns.upstreamFile] = '# recursion\n';
        session.containerFiles[AmneziaDns.keptForwardingFile] = owned;

        await writeAmneziaDnsRecursion(
          session: session,
          recursive: false,
          replacing: (await readAmneziaDnsForwarding(session)).file,
        );

        expect(session.containerFiles[AmneziaDns.upstreamFile], owned);
      },
    );

    test(
      'a resolver list changed since it was read keeps recursion off',
      () async {
        final read = await readAmneziaDnsForwarding(session);
        session.containerFiles[AmneziaDns.upstreamFile] =
            forwardingToCloudflare;

        await expectLater(
          writeAmneziaDnsRecursion(
            session: session,
            recursive: true,
            replacing: read.file,
          ),
          throwsA(const ServerFailure(ServerFailureReason.changedElsewhere)),
        );
        expect(
          session.containerFiles[AmneziaDns.upstreamFile],
          forwardingToCloudflare,
        );
      },
    );

    test('the default is the one the Dockerfile writes', () {
      final dockerfile = File('assets/server_scripts/dns/Dockerfile')
          .readAsStringSync();

      for (final line in forwardingToCloudflare.trimRight().split('\n')) {
        expect(dockerfile, contains("  '$line' \\\n"));
      }
      expect(dockerfile, contains(AmneziaDns.forwardIncludeLine));
      expect(dockerfile, contains("  '${AmneziaDns.edeLine}' \\\n"));
    });
  });

  group('the upstream resolvers', () {
    const quad9 = [
      UpstreamResolver(address: '9.9.9.9', port: 853, tlsName: 'dns.quad9.net'),
    ];

    setUp(() => session.answer('unbound-host', stdout: '$amneziaDnsReady\n'));

    test('a set that answers nothing from the server is not written', () async {
      final fresh = FakeSshSession()
        ..containerFiles[AmneziaDns.forwardFile] = _forwardRecords
        ..containerFiles[AmneziaDns.upstreamFile] = _upstream
        ..answer('unbound-host', stdout: '');

      await expectLater(
        writeAmneziaDnsUpstream(
          session: fresh,
          resolvers: quad9,
          replacing: (await readAmneziaDnsForwarding(fresh)).file,
        ),
        throwsA(
          const ServerFailure(ServerFailureReason.resolverUpstreamUnreachable),
        ),
      );
      expect(fresh.containerFiles[AmneziaDns.upstreamFile], _upstream);
      expect(fresh.commands, isNot(contains(startsWith('sudo flock'))));
    });

    test('the set is asked from its own file, before anything is swapped, '
        'past the cache', () async {
      await writeAmneziaDnsUpstream(
        session: session,
        resolvers: quad9,
        replacing: (await readAmneziaDnsForwarding(session)).file,
      );

      final candidate = session.containerUploads.first;
      expect(candidate.text, contains('9.9.9.9@853#dns.quad9.net'));
      expect(candidate.path, isNot(endsWith('.conf')));
      final asked = session.commands.indexWhere(
        (command) => command.contains('unbound-host'),
      );
      expect(
        session.commands[asked],
        allOf(contains(candidate.path), contains('rm -f ${candidate.path}')),
      );
      expect(
        asked,
        lessThan(
          session.commands.indexWhere(
            (command) => command.startsWith('sudo flock'),
          ),
        ),
      );
    });

    test('a set saved anyway is not asked', () async {
      session.answer('unbound-host', stdout: '');

      await writeAmneziaDnsUpstream(
        session: session,
        resolvers: quad9,
        replacing: (await readAmneziaDnsForwarding(session)).file,
        unchecked: true,
      );

      expect(
        session.commands.where((command) => command.contains('unbound-host')),
        isEmpty,
      );
      expect(
        session.containerFiles[AmneziaDns.upstreamFile],
        contains('9.9.9.9@853#dns.quad9.net'),
      );
    });

    test('are read off the container', () async {
      expect(
        (await readAmneziaDnsForwarding(session)).upstream?.resolvers,
        const [
          UpstreamResolver(
            address: '1.1.1.1',
            port: 853,
            tlsName: 'cloudflare-dns.com',
          ),
        ],
      );
    });

    test(
      'are written through the checked transaction under the host lock',
      () async {
        expect(
          await writeAmneziaDnsUpstream(
            session: session,
            resolvers: quad9,
            replacing: (await readAmneziaDnsForwarding(session)).file,
          ),
          isTrue,
        );

        expect(
          session.containerFiles[AmneziaDns.upstreamFile],
          allOf(
            contains('   forward-tls-upstream: yes\n'),
            contains('   forward-addr: 9.9.9.9@853#dns.quad9.net\n'),
            isNot(contains('cloudflare')),
          ),
        );
        expect(
          session.commands.singleWhere(
            (command) => command.startsWith('sudo flock'),
          ),
          allOf(contains('unbound-checkconf'), contains('docker restart')),
        );
      },
    );

    test('a resolver that does not ask over IPv6 says so', () async {
      session.answer('-o do-ip6', stdout: 'no\n');

      expect((await readAmneziaDnsForwarding(session)).ipv6, isFalse);
    });

    test('one that does is taken at its word', () async {
      session.answer('-o do-ip6', stdout: 'yes\n');

      expect((await readAmneziaDnsForwarding(session)).ipv6, isTrue);
    });

    test('one that cannot be asked is a failure, not IPv6 allowed', () async {
      session.answer('-o do-ip6', stdout: '', exitCode: 1);

      await expectLater(
        readAmneziaDnsForwarding(session),
        throwsA(const ServerFailure(ServerFailureReason.dockerFailed)),
      );
    });

    test('a list changed since it was read is not written over', () async {
      final read = await readAmneziaDnsForwarding(session);
      session.containerFiles[AmneziaDns.upstreamFile] = forwardingToCloudflare;

      await expectLater(
        writeAmneziaDnsUpstream(
          session: session,
          resolvers: quad9,
          replacing: read.file,
        ),
        throwsA(const ServerFailure(ServerFailureReason.changedElsewhere)),
      );
      expect(
        session.containerFiles[AmneziaDns.upstreamFile],
        forwardingToCloudflare,
      );
    });

    test('the file read is compared again under the lock', () async {
      final read = await readAmneziaDnsForwarding(session);

      await writeAmneziaDnsUpstream(
        session: session,
        resolvers: quad9,
        replacing: read.file,
      );

      final copy = session.containerUploads.last;
      expect(copy.path, endsWith('.read'));
      expect(copy.text, read.file);
    });

    test('recursion turned on elsewhere is not written over', () async {
      final read = await readAmneziaDnsForwarding(session);
      session.containerFiles[AmneziaDns.upstreamFile] = '# recursion\n';

      await expectLater(
        writeAmneziaDnsUpstream(
          session: session,
          resolvers: quad9,
          replacing: read.file,
        ),
        throwsA(const ServerFailure(ServerFailureReason.changedElsewhere)),
      );
      expect(session.containerFiles[AmneziaDns.upstreamFile], '# recursion\n');
    });

    test('recursion has none to read or write', () async {
      session.containerFiles[AmneziaDns.upstreamFile] = '# recursion\n';

      expect((await readAmneziaDnsForwarding(session)).upstream, isNull);
      expect(
        await writeAmneziaDnsUpstream(
          session: session,
          resolvers: quad9,
          replacing: (await readAmneziaDnsForwarding(session)).file,
        ),
        isFalse,
      );
      expect(
        session.commands.where((command) => command.startsWith('sudo flock')),
        isEmpty,
      );
    });
  });

  group('each upstream resolver', () {
    const quad9 = UpstreamResolver(
      address: '9.9.9.9',
      port: 853,
      tlsName: 'dns.quad9.net',
    );
    const cloudflare = UpstreamResolver(
      address: '1.1.1.1',
      port: 853,
      tlsName: 'cloudflare-dns.com',
    );
    const pair = UpstreamZone(tls: true, resolvers: [quad9, cloudflare]);

    test('a single resolver is not asked apart from the whole set', () async {
      expect(
        await silentUpstream(
          session,
          const UpstreamZone(tls: true, resolvers: [quad9]),
        ),
        isNull,
      );
      expect(session.commands, isEmpty);
    });

    test('a resolver that did not answer alone is named', () async {
      session.answer(
        'unbound-host',
        stdout: 'verqis_dns_answered=1\nverqis_dns=asked_each\n',
      );

      expect(await silentUpstream(session, pair), {quad9});
      final asked = session.commands.single;
      expect(asked, contains(quad9.forwardAddr));
      expect(asked, contains(cloudflare.forwardAddr));
      expect(asked, isNot(contains('forward-first')));
    });

    test('a probe that did not run names nobody silent', () async {
      session.answer('unbound-host', stdout: '');

      await expectLater(
        silentUpstream(session, pair),
        throwsA(isA<AppFailure>()),
      );
    });

    final String? shell = posixShell();

    test('each resolver is asked alone and all at once', () async {
      final sandbox = Directory.systemTemp.createTempSync('amnezia-dns-each');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      Directory('${sandbox.path}/bin').createSync();
      final stubs = {
        'sudo': r'exec "$@"',
        'docker': r'shift 2; exec "$@"',
        // Each answer waits for the other to start, so a lone one reports it.
        'unbound-host':
            r'zone=$(sed -n "s/^  include: //p" "$2"); touch "$SANDBOX/started.$$"'
            r'; i=0; while [ "$(ls "$SANDBOX"/started.* | wc -l)" -lt 2 ]'
            r' && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done'
            r'; [ $i -lt 50 ] || touch "$SANDBOX/alone"'
            r'; grep -q 9.9.9.9 "$zone" && echo "x has address 192.0.2.1"'
            '; exit 0',
      };
      for (final MapEntry(key: name, value: script) in stubs.entries) {
        File('${sandbox.path}/bin/$name')
            .writeAsStringSync('#!/bin/sh\n$script');
      }
      session.answer('unbound-host', stdout: 'verqis_dns=asked_each\n');
      await silentUpstream(session, pair);

      final ran = Process.runSync(
        shell!,
        [
          '-c',
          r'chmod +x bin/*; PATH="$PWD/bin:$PATH"; SANDBOX="$PWD"; '
              r'export PATH SANDBOX; '
              '${session.commands.single}',
        ],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );

      expect(ran.stdout, contains('verqis_dns_answered=0'));
      expect(ran.stdout, isNot(contains('verqis_dns_answered=1')));
      expect(ran.stdout, contains('verqis_dns=asked_each'));
      expect(
        sandbox.listSync().where((entry) => entry.path.contains('started.')),
        hasLength(2),
      );
      expect(File('${sandbox.path}/alone').existsSync(), isFalse);
    }, skip: shellSkip(shell));

    test('a resolver is asked by the families the running one has', () async {
      final sandbox = Directory.systemTemp.createTempSync('amnezia-dns-ip6');
      addTearDown(() => sandbox.deleteSync(recursive: true));
      Directory('${sandbox.path}/bin').createSync();
      final stubs = {
        'sudo': r'exec "$@"',
        'docker': r'shift 2; exec "$@"',
        'unbound-checkconf':
            r'case "$2" in do-ip4) echo yes;; do-ip6) echo no;; esac',
        'unbound-host': r'cp "$2" seen; exit 0',
      };
      for (final MapEntry(key: name, value: script) in stubs.entries) {
        File('${sandbox.path}/bin/$name')
            .writeAsStringSync('#!/bin/sh\n$script');
      }
      session.answer('unbound-host', stdout: 'verqis_dns=asked_each\n');
      await silentUpstream(session, pair);

      final ran = Process.runSync(
        shell!,
        [
          '-c',
          r'chmod +x bin/*; PATH="$PWD/bin:$PATH"; export PATH; '
              '${session.commands.single}',
        ],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );

      expect(ran.exitCode, 0, reason: '${ran.stderr}');
      final seen = File('${sandbox.path}/seen').readAsStringSync();
      expect(seen, contains('  do-ip4: yes\n  do-ip6: no\n  include: '));
    }, skip: shellSkip(shell));
  });

  group('asking upstream', () {
    test('asks a name the refusal list does not cover', () async {
      session.containerFiles[AmneziaDns.zonesFile] = unboundZones([
        'com',
        'example.net',
      ]);

      await probeAmneziaDns(session);

      final probe = session.commands.single;
      expect(probe, contains('answers -u example.org'));
      expect(probe, isNot(contains('example.com')));
    });

    // busybox `timeout` leaves its watcher to a PID 1 that never reaps it.
    test('the probe bounds its own commands, without timeout', () async {
      await probeAmneziaDns(session);

      final probe = session.commands.single;
      expect(probe, contains('bounded 3 drill'));
      expect(probe, isNot(contains('timeout ')));
    });

    test('a resolver asking the roots itself tries them on port 53', () async {
      session.containerFiles.remove(AmneziaDns.upstreamFile);

      await probeAmneziaDns(session);

      final probe = session.commands.single;
      expect(probe, contains('${AmneziaDns.forwardDirectory}/*.conf'));
      expect(probe, contains("'198.41.0.4 53'"));
    });

    test('an answer unbound gave is checked past its cache', () async {
      session.containerFiles[AmneziaDns.zonesFile] = unboundZones(['com']);

      await probeAmneziaDns(session);

      final probe = session.commands.single;
      expect(probe, contains('fresh example.net'));
      expect(probe, isNot(contains('drill . NS @')));
      expect(probe, isNot(contains('drill "\$1" @"\$address"')));
    });

    test('past the cache, upstream is asked over TLS by the name it is '
        'configured with, not merely seen to take a connection', () async {
      await probeAmneziaDns(session);

      final probe = session.commands.single;
      final fresh = probe.substring(
        probe.indexOf('fresh() {'),
        probe.indexOf('}; ', probe.indexOf('fresh() {')),
      );
      expect(fresh, contains('unbound-host'));
      expect(fresh, contains('/opt/unbound/sbin/unbound-host'));
      expect(fresh, contains('tls-cert-bundle'));
      expect(fresh, contains('include: %s'));
      expect(probe, contains('fresh example.com ${AmneziaDns.forwardFile}'));
      expect(fresh, isNot(contains('nc -z')));
      expect(fresh, isNot(contains('/dev/tcp')));
    });

    test('with every name refused nothing outward is asked', () async {
      session.containerFiles[AmneziaDns.zonesFile] = unboundZones([
        'com',
        'net',
        'org',
      ]);
      session.answer('answers -u', stdout: '$amneziaDnsReady\n');

      expect(await probeAmneziaDns(session), DnsHealth.upstreamUnchecked);
      expect(session.commands.single, isNot(contains('example.')));
    });

    test(
      'a probe that did not run is a failure, not a resolver down',
      () async {
        session.answer('answers -u', stdout: '', exitCode: 126);

        await expectLater(
          probeAmneziaDns(session),
          throwsA(const ServerFailure(ServerFailureReason.dockerFailed)),
        );
      },
    );

    test('a probe of a container that is gone says it is gone', () async {
      session.answer(
        'answers -u',
        stderr:
            'Error response from daemon: No such container: '
            '${AmneziaDns.containerName}\n',
        exitCode: 1,
      );

      await expectLater(
        probeAmneziaDns(session),
        throwsA(const ServerFailure(ServerFailureReason.containerMissing)),
      );
    });

    for (final (said, health) in [
      ('verqis_dns=down', DnsHealth.down),
      ('verqis_dns=roots_closed', DnsHealth.rootsClosed),
      ('verqis_dns=roots_silent', DnsHealth.rootsSilent),
      ('verqis_dns=closed', DnsHealth.upstreamClosed),
      ('verqis_dns=unanswered', DnsHealth.upstreamUnanswered),
      ('verqis_dns=unconfirmed', DnsHealth.upstreamUnconfirmed),
      ('verqis_dns_ede=6\nverqis_dns=unanswered', DnsHealth.dnssecBogus),
      ('verqis_dns_ede=7\nverqis_dns=unanswered', DnsHealth.dnssecClock),
      ('verqis_dns_ede=8\nverqis_dns=closed', DnsHealth.dnssecClock),
      (
        'verqis_dns_ede=22\nverqis_dns=unanswered',
        DnsHealth.upstreamUnanswered,
      ),
    ]) {
      test('$said is read as ${health.name}', () async {
        session.answer('answers -u', stdout: '$said\n');

        expect(await probeAmneziaDns(session), health);
      });
    }

    test('a name that never answered is asked once more for the reason, '
        'with EDNS', () async {
      await probeAmneziaDns(session);

      final probe = session.commands.single;
      expect(probe, contains('drill -D "\$1" @127.0.0.1'));
      expect(probe, contains('{ ede example.com; reach; exit 0; }'));
    });

    test('a name under a refused zone is passed over, a lookalike is not', () {
      expect(upstreamProbeName(['ample.com']), 'example.com');
      expect(upstreamProbeName(['example.com']), 'example.net');
    });

    test('a refused zone is matched whatever its case', () {
      expect(upstreamProbeName(['Example.COM', 'NET']), 'example.org');
    });

    test('no name is left when the list covers them all', () {
      expect(
        upstreamProbeName([
          'example.com',
          'example.net',
          'example.org',
          'iana.org',
        ]),
        isNull,
      );
    });
  });

  group('an image from before tini', () {
    test('is told by the first process of the container', () async {
      session.answer('cat /proc/1/comm', stdout: 'unbound\n');
      expect(await isAmneziaDnsImageOutdated(session), isTrue);
    });

    test('is not one under tini, nor one that does not say', () async {
      session.answer('cat /proc/1/comm', stdout: 'tini\n');
      expect(await isAmneziaDnsImageOutdated(session), isFalse);

      final silent = FakeSshSession();
      expect(await isAmneziaDnsImageOutdated(silent), isFalse);
    });

    test('rebuilt, uploads the Dockerfile and says a failed build', () async {
      session.answer('docker build', stdout: 'verqis_dns=unbuilt\n');

      await expectLater(
        rebuildAmneziaDnsImageOn(
          session: session,
          dockerfile: 'FROM alpine',
          runContainer: 'docker run',
        ),
        throwsA(isA<AppFailure>()),
      );
      expect(
        utf8.decode(
          session.uploadedFiles['/opt/amnezia/amnezia-dns/Dockerfile'] ?? [],
        ),
        'FROM alpine',
      );
    });
  });

  group('rebuilding the image under a shell', () {
    final String? shell = posixShell();
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('amnezia-dns-image');
      Directory('${sandbox.path}/bin').createSync();
      for (final MapEntry(key: name, value: script) in _imageStubs.entries) {
        File('${sandbox.path}/bin/$name').writeAsStringSync(script);
      }
      final marked = Process.runSync(
        shell!,
        ['-c', 'chmod +x bin/*'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );
      expect(marked.exitCode, 0, reason: '${marked.stderr}');
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    /// What the rebuild sends, run in [sandbox], and the calls docker heard.
    Future<(String, List<String>)> rebuild() async {
      session.answer('docker build', stdout: 'verqis_dns=rebuilt\n');
      await rebuildAmneziaDnsImageOn(
        session: session,
        dockerfile: 'FROM alpine',
        runContainer: 'sudo docker run -d \\\n--name amnezia-dns amnezia-dns',
      );
      final process = await Process.start(
        shell!,
        ['-c', r'PATH="$PWD/bin:$PATH"; export PATH; exec sh'],
        workingDirectory: sandbox.path,
        environment: shellEnvironment(shell),
      );
      process.stdin.write(
        shellInput(
          session.commands.singleWhere(
            (command) => command.contains('docker build'),
          ),
        ),
      );
      await process.stdin.close();
      final output = await process.stdout.transform(utf8.decoder).join();
      await process.exitCode;
      final calls = File('${sandbox.path}/calls');
      return (
        output,
        calls.existsSync() ? calls.readAsLinesSync() : <String>[],
      );
    }

    test('swaps the container and drops the old image', () async {
      final (output, calls) = await rebuild();

      expect(output, contains('verqis_dns=rebuilt'));
      expect(calls, [
        'build',
        'rm amnezia-dns',
        'tag verqis-dns-next amnezia-dns',
        'rmi verqis-dns-next',
        'run',
        'rmi sha256:old',
      ]);
    }, skip: shellSkip(shell));

    test('leaves the old container alone when the build fails', () async {
      File('${sandbox.path}/fail_build').createSync();

      final (output, calls) = await rebuild();

      expect(output, contains('verqis_dns=unbuilt'));
      expect(calls, ['build']);
    }, skip: shellSkip(shell));

    test('puts the old image back when the new one does not answer', () async {
      File('${sandbox.path}/new_silent').createSync();

      final (output, calls) = await rebuild();

      expect(output, contains('verqis_dns=restored'));
      expect(calls.sublist(calls.length - 3), [
        'rm amnezia-dns',
        'tag sha256:old amnezia-dns',
        'run',
      ]);
    }, skip: shellSkip(shell));
  });

  group('whether the resolver is there', () {
    test('a container in the list is installed', () async {
      session.answer('docker ps -a', stdout: 'amnezia-dns\n');

      expect(await isAmneziaDnsInstalled(session), isTrue);
    });

    test('an empty answer means it is not', () async {
      expect(await isAmneziaDnsInstalled(session), isFalse);
    });
  });

  group('reading the refusal list back', () {
    test('what the file says is what the screen shows', () async {
      session.containerFiles[AmneziaDns.zonesFile] = unboundZones([
        'xn--p1ai',
        'example.ru',
      ]);

      expect((await readRefusedZones(session)).names, [
        'xn--p1ai',
        'example.ru',
      ]);
    });

    group('one written with refusals', () {
      const written =
          'local-zone: "ru." refuse\n'
          'local-zone: "by." always_nxdomain\n'
          'local-zone: "lan." static\n';

      setUp(() => session.containerFiles[AmneziaDns.zonesFile] = written);

      test('is put on a missing name, and nothing else is touched', () async {
        final read = await readRefusedZones(session);

        expect(read.names, ['ru', 'by']);
        expect(read.file, written.replaceFirst('refuse', 'always_nxdomain'));
        expect(session.containerFiles[AmneziaDns.zonesFile], read.file);
      });

      test('is still read where the resolver does not take it', () async {
        session.answer('sudo flock', stdout: 'verqis_dns=rolled_back\n');

        final read = await readRefusedZones(session);

        expect(read.names, ['ru', 'by']);
        expect(read.file, written);
      });
    });

    test('a resolver with no file of ours refuses nothing', () async {
      expect((await readRefusedZones(session)).names, isEmpty);
    });
  });

  group('a resolver that stopped answering', () {
    const keyed = Server(
      id: 'a',
      name: 'Berlin',
      hostName: '203.0.113.10',
      containers: [],
      dns1: '9.9.9.9',
      dns2: '149.112.112.112',
    );

    test('the key names its own resolvers again', () {
      final left = withoutAmneziaDns(withAmneziaDnsService(keyed));

      expect(hasAmneziaDns(left), isFalse);
      expect(left.dns1, '9.9.9.9');
      expect(left.dns2, '149.112.112.112');
    });

    test('a key that named it leaves the choice to the settings', () {
      final left = withoutAmneziaDns(
        withAmneziaDnsService(keyed.copyWith(dns1: AmneziaDns.address)),
      );

      expect(hasAmneziaDns(left), isFalse);
      expect(left.dns1, isNull);
      expect(left.dns2, '149.112.112.112');
    });
  });
}

/// Runs [command] as the host would, with the stubs in `bin` first.
Future<ProcessResult> _inSandbox(
  String shell,
  Directory sandbox,
  String command,
) async {
  final process = await Process.start(
    shell,
    ['-c', r'PATH="$PWD/bin:$PATH"; export PATH; exec sh'],
    workingDirectory: sandbox.path,
    environment: shellEnvironment(shell),
  );
  process.stdin.write(shellInput(command.replaceAll('/opt/', 'opt/')));
  await process.stdin.close();
  final streams = await Future.wait([
    process.stdout.transform(utf8.decoder).join(),
    process.stderr.transform(utf8.decoder).join(),
  ]);
  return ProcessResult(
    process.pid,
    await process.exitCode,
    streams[0],
    streams[1],
  );
}

/// Where [path] in the container lies in [sandbox], its directory made.
File _sandboxed(Directory sandbox, String path) =>
    File('${sandbox.path}/${path.replaceFirst('/', '')}')
      ..parent.createSync(recursive: true);

/// The host and the container in one shell, with docker recording into `calls`.
/// `stuck`, `refuse`, `fail_build` and `new_silent` switch failures on.
const Map<String, String> _imageStubs = <String, String>{
  'sudo': '#!/bin/sh\nexec "\$@"\n',
  'flock': '#!/bin/sh\nshift\nexec "\$@"\n',
  'date':
      '#!/bin/sh\nn=\$(cat clock 2>/dev/null || echo 0)'
      '; echo \$((n + 40)) > clock; echo \$n\n',
  'docker':
      '#!/bin/sh\ncase "\$1" in'
      ' build) echo build >> calls; [ ! -f fail_build ];;'
      ' inspect) echo sha256:old;;'
      ' rm) echo "rm \$3" >> calls;;'
      ' tag) echo "tag \$2 \$3" >> calls; echo "\$2" > tagged;;'
      ' rmi) echo "rmi \$2" >> calls;;'
      ' run) echo run >> calls; cp tagged running;;'
      ' exec) shift 2; exec "\$@";;'
      ' esac\n',
  'drill':
      '#!/bin/sh\n[ -f new_silent ] && [ "\$(cat running)" = verqis-dns-next ]'
      " && exit 0; echo 'rcode: NOERROR'\n",
};

const Map<String, String> _stubs = <String, String>{
  'sudo': '#!/bin/sh\nexec "\$@"\n',
  'flock': '#!/bin/sh\nshift\nexec "\$@"\n',
  'timeout': '#!/bin/sh\nshift\nexec "\$@"\n',
  'docker':
      '#!/bin/sh\ncase "\$1" in exec) shift 2; exec "\$@";;'
      ' run) shift 7; exec sh "\$@";; restart) touch restarted;; esac\n',
  'drill': "#!/bin/sh\necho 'rcode: NOERROR'\n",
  'unbound-checkconf': '#!/bin/sh\n[ ! -f refuse ]\n',
  'mv':
      '#!/bin/sh\n[ -f stuck ] && case "\$2" in *.bak) exit 1;; esac\n'
      'PATH="\${PATH#*:}" exec mv "\$@"\n',
};
