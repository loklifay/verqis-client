import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/awg_conf.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/obfuscation_rotation.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

const String _conf = '''
[Interface]
PrivateKey = wJDrJDXtsCLBu4gDCoJRCz3ZQ4RTe1ijaFRELhSt7VE=
Address = 10.8.1.0/24
ListenPort = 55424
Jc = 5
Jmin = 10
Jmax = 50
S1 = 30
H1 = 1

[Peer]
PublicKey = jVfDbAVYxLHnFHFPkgIVIlDcVYMxOTIFHZSNaLpBHXo=
AllowedIPs = 10.8.1.2/32
''';

const Map<String, Object?> _newSet = <String, Object?>{
  ConfigKeys.junkPacketCount: '9',
  ConfigKeys.junkPacketMinSize: '16',
  ConfigKeys.junkPacketMaxSize: '64',
  ConfigKeys.initPacketJunkSize: '41',
  ConfigKeys.initPacketMagicHeader: '1073741900-1073741915',
  ConfigKeys.specialJunk1: '<b 0xbeef>',
  ConfigKeys.headerProtectionKey:
      'MPp5aDTY9YkMw3qsx/V7pgV034uLTiFEMDZcuVoTeUM=',
  ConfigKeys.rekeyAfterTime: '1800-3400',
};

FakeSshSession _server({String conf = _conf}) =>
    FakeSshSession()
      ..containerFiles[containerPathsOf(DockerContainer.awg2).config] = conf;

String _confOf(FakeSshSession session) =>
    session.containerFiles[containerPathsOf(DockerContainer.awg2).config]!;

String? _previousOf(FakeSshSession session) =>
    session.containerFiles[previousObfuscationPath(DockerContainer.awg2)];

void main() {
  group('rolling the set over', () {
    test('the new parameters land and the peers stay', () async {
      final session = _server();

      await applyServerObfuscation(
        session: session,
        container: DockerContainer.awg2,
        settings: _newSet,
      );

      final written = _confOf(session);
      expect(readAwgObfuscation(written)[ConfigKeys.junkPacketCount], '9');
      expect(written, contains('AllowedIPs = 10.8.1.2/32'));
      expect(
        written,
        contains('PrivateKey = wJDrJDXtsCLBu4gDCoJRCz3ZQ4RTe1ijaFRELhSt7VE='),
      );
      expect(written, contains('ListenPort = 55424'));
      // The signature packet is a comment on this side of the connection.
      expect(written, contains('# I1 = <b 0xbeef>'));
    });

    test('the interface comes back up on the new file', () async {
      final session = _server();

      await applyServerObfuscation(
        session: session,
        container: DockerContainer.awg2,
        settings: _newSet,
      );

      expect(
        session.commands,
        contains(contains('awg-quick up /opt/amnezia/awg/awg0.conf')),
      );
    });

    test('the set that was there is kept for one step back', () async {
      final session = _server();

      await applyServerObfuscation(
        session: session,
        container: DockerContainer.awg2,
        settings: _newSet,
      );

      expect(readAwgObfuscation(_previousOf(session)!), const {
        ConfigKeys.junkPacketCount: '5',
        ConfigKeys.junkPacketMinSize: '10',
        ConfigKeys.junkPacketMaxSize: '50',
        ConfigKeys.initPacketJunkSize: '30',
        ConfigKeys.initPacketMagicHeader: '1',
      });
    });

    test('a repeat after a dropped connection keeps the way back', () async {
      final session = _server();

      await applyServerObfuscation(
        session: session,
        container: DockerContainer.awg2,
        settings: _newSet,
      );
      final saved = _previousOf(session);

      await applyServerObfuscation(
        session: session,
        container: DockerContainer.awg2,
        settings: _newSet,
      );

      expect(_previousOf(session), saved);
      expect(
        readAwgObfuscation(_confOf(session))[ConfigKeys.junkPacketCount],
        '9',
      );
    });

    test('the older container is told only what it can carry', () async {
      final legacy = FakeSshSession()
        ..containerFiles[containerPathsOf(DockerContainer.awg).config] = _conf;

      await applyServerObfuscation(
        session: legacy,
        container: DockerContainer.awg,
        settings: _newSet,
      );

      final written =
          legacy.containerFiles[containerPathsOf(DockerContainer.awg).config]!;
      final settings = readAwgObfuscation(written);
      expect(settings[ConfigKeys.junkPacketCount], '9');
      expect(settings[ConfigKeys.specialJunk1], '<b 0xbeef>');
      // The older container's `wg0.conf` has no line for either of these.
      expect(settings.containsKey(ConfigKeys.headerProtectionKey), isFalse);
      expect(settings.containsKey(ConfigKeys.rekeyAfterTime), isFalse);
      // Its engine is not of the kind a throwaway interface can be asked of.
      expect(legacy.scripts, isEmpty);
    });
  });

  group('asking the engine first', () {
    test('the set is tried on a throwaway interface, generation by generation', () async {
      final session = _server()
        ..answer(engineProbeInterface, stdout: 'accepted=2');

      await applyServerObfuscation(
        session: session,
        container: DockerContainer.awg2,
        settings: _newSet,
      );

      final probe = session.scripts.single;
      expect(probe, contains('ip link add $engineProbeInterface'));
      expect(probe, contains('ip link del $engineProbeInterface'));
      // The older generation alone, then with the newer keys on top.
      expect(probe, contains("try_tier 'Jc = 9"));
      expect(
        probe,
        contains(
          'HeaderProtectionKey = MPp5aDTY9YkMw3qsx/V7pgV034uLTiFEMDZcuVoTeUM=',
        ),
      );
      expect('try_tier'.allMatches(probe), hasLength(3));
      // The signature is a comment on the server and is not asked about.
      expect(probe, isNot(contains('I1 =')));
    });

    test(
      'a FreeBSD host makes the throwaway interface with ifconfig',
      () async {
        final session = _server()
          ..system = HostSystem.freeBsd
          ..answer(engineProbeInterface, stdout: 'accepted=2');

        await applyServerObfuscation(
          session: session,
          container: DockerContainer.awg2,
          settings: _newSet,
        );

        final probe = session.scripts.single;
        expect(
          probe,
          contains('ifconfig amn create name $engineProbeInterface'),
        );
        expect(probe, contains('ifconfig $engineProbeInterface destroy'));
        expect(probe, isNot(contains('ip link')));
      },
    );

    test(
      'a FreeBSD host refuses a transport junk its module cannot fit',
      () async {
        final session = _server()..system = HostSystem.freeBsd;

        await expectLater(
          applyServerObfuscation(
            session: session,
            container: DockerContainer.awg2,
            settings: {..._newSet, ConfigKeys.transportPacketJunkSize: '200'},
          ),
          throwsA(
            const ServerFailure(
              ServerFailureReason.freeBsdTransportJunkTooLarge,
            ),
          ),
        );
        expect(session.containerUploads, isEmpty);
        expect(session.scripts, isEmpty);
      },
    );

    test(
      'a FreeBSD host is given the plain WireGuard headers as comments',
      () async {
        final session = _server()
          ..system = HostSystem.freeBsd
          ..answer(engineProbeInterface, stdout: 'accepted=2');

        await applyServerObfuscation(
          session: session,
          container: DockerContainer.awg2,
          settings: {
            ..._newSet,
            ConfigKeys.initPacketMagicHeader: '1',
            ConfigKeys.responsePacketMagicHeader: '2',
            ConfigKeys.underloadPacketMagicHeader: '3',
            ConfigKeys.transportPacketMagicHeader: '4',
          },
        );

        final written =
            session.containerFiles[containerPathsOf(DockerContainer.awg2)
                .config]!;
        expect(written, contains('# H1 = 1'));
        expect(written, contains('# H4 = 4'));
        expect(written, isNot(contains(RegExp(r'^H\d', multiLine: true))));
        expect(session.scripts.single, contains('# H1 = 1'));
      },
    );

    test('an engine that takes all of it gets all of it', () async {
      final session = _server()
        ..answer(engineProbeInterface, stdout: 'accepted=2');

      final applied = await applyServerObfuscation(
        session: session,
        container: DockerContainer.awg2,
        settings: _newSet,
      );

      expect(applied[ConfigKeys.headerProtectionKey], isNotNull);
      expect(
        readAwgObfuscation(_confOf(session))[ConfigKeys.rekeyAfterTime],
        '1800-3400',
      );
    });

    test('an older engine is given the generations it takes, and the caller is told', () async {
      final session = _server()
        ..answer(engineProbeInterface, stdout: 'accepted=1');

      final applied = await applyServerObfuscation(
        session: session,
        container: DockerContainer.awg2,
        settings: _newSet,
      );

      final written = readAwgObfuscation(_confOf(session));
      for (final settings in [applied, written]) {
        expect(settings[ConfigKeys.junkPacketCount], '9');
        expect(settings[ConfigKeys.specialJunk1], '<b 0xbeef>');
        expect(settings.containsKey(ConfigKeys.headerProtectionKey), isFalse);
        expect(settings.containsKey(ConfigKeys.rekeyAfterTime), isFalse);
      }
    });

    test(
      'a set the engine refuses whole never reaches the live interface',
      () async {
        final session = _server()
          ..answer(engineProbeInterface, stdout: 'accepted=0');

        await expectLater(
          applyServerObfuscation(
            session: session,
            container: DockerContainer.awg2,
            settings: _newSet,
          ),
          throwsA(
            isA<ServerFailure>().having(
              (failure) => failure.reason,
              'reason',
              ServerFailureReason.obfuscationRejected,
            ),
          ),
        );

        expect(_confOf(session), _conf);
        expect(session.commands, isNot(contains(contains('-quick'))));
        expect(_previousOf(session), isNull);
      },
    );

    test(
      'a probe that cannot be raised leaves it to the container scripts',
      () async {
        final session = _server()..answer(engineProbeInterface, exitCode: 3);

        final applied = await applyServerObfuscation(
          session: session,
          container: DockerContainer.awg2,
          settings: _newSet,
        );

        expect(applied[ConfigKeys.headerProtectionKey], isNotNull);
      },
    );
  });

  group('a set the engine will not take', () {
    test('puts the file back and says so', () async {
      final session = _server()..answer('-quick up', exitCode: 1);

      await expectLater(
        applyServerObfuscation(
          session: session,
          container: DockerContainer.awg2,
          settings: _newSet,
        ),
        throwsA(
          isA<ServerFailure>().having(
            (failure) => failure.reason,
            'reason',
            ServerFailureReason.obfuscationRejected,
          ),
        ),
      );

      expect(_confOf(session), _conf);
      expect(
        session.commands,
        contains(contains('rm -f /opt/amnezia/awg/obfuscation.previous')),
      );
    });
  });

  group('a peer revoked while the engine is asked', () {
    String revoked(String config) =>
        config.replaceFirst(RegExp(r'\[Peer\][^\[]*'), '');

    test('stays out of the new set', () async {
      final session = _server()..configEditsElsewhere.add(revoked);

      await applyServerObfuscation(
        session: session,
        container: DockerContainer.awg2,
        settings: _newSet,
      );

      final written = _confOf(session);
      expect(written, isNot(contains('[Peer]')));
      expect(readAwgObfuscation(written)[ConfigKeys.junkPacketCount], '9');
    });

    test('stays out when the engine refuses the set', () async {
      final session = _server()
        ..configEditsElsewhere.addAll([(config) => config, revoked])
        ..answer('-quick up', exitCode: 1);

      await expectLater(
        applyServerObfuscation(
          session: session,
          container: DockerContainer.awg2,
          settings: _newSet,
        ),
        throwsA(isA<ServerFailure>()),
      );

      final written = _confOf(session);
      expect(written, isNot(contains('[Peer]')));
      expect(readAwgObfuscation(written)[ConfigKeys.junkPacketCount], '5');
    });
  });

  group('going back', () {
    test('the previous set returns and stops being offered', () async {
      final session = _server();
      await applyServerObfuscation(
        session: session,
        container: DockerContainer.awg2,
        settings: _newSet,
      );

      final restored = await rollbackServerObfuscation(
        session: session,
        container: DockerContainer.awg2,
      );

      expect(restored[ConfigKeys.junkPacketCount], '5');
      expect(
        readAwgObfuscation(_confOf(session))[ConfigKeys.junkPacketCount],
        '5',
      );
      expect(
        session.commands,
        contains(contains('rm -f /opt/amnezia/awg/obfuscation.previous')),
      );
    });

    test('with nothing kept there is nothing to go back to', () async {
      final session = _server();

      await expectLater(
        rollbackServerObfuscation(
          session: session,
          container: DockerContainer.awg2,
        ),
        throwsA(isA<ConfigFailure>()),
      );
    });
  });

  group('reading what is on the server', () {
    test('the set comes off the container, not off the model', () async {
      final session = _server();

      expect(
        await readServerObfuscation(
          session: session,
          container: DockerContainer.awg2,
        ),
        const {
          ConfigKeys.junkPacketCount: '5',
          ConfigKeys.junkPacketMinSize: '10',
          ConfigKeys.junkPacketMaxSize: '50',
          ConfigKeys.initPacketJunkSize: '30',
          ConfigKeys.initPacketMagicHeader: '1',
        },
      );
    });

    test(
      'a container with no config at all is a failed installation',
      () async {
        await expectLater(
          readServerObfuscation(
            session: FakeSshSession(),
            container: DockerContainer.awg2,
          ),
          throwsA(
            isA<ServerFailure>().having(
              (failure) => failure.reason,
              'reason',
              ServerFailureReason.containerMissing,
            ),
          ),
        );
      },
    );
  });
}
