import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/managed_rules_codec.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/patches/managed_rules_patch.dart';
import 'package:verqis_client/data/install/patches/tunnel_responder_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/traffic/managed_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const String _conf = '[Interface]\nAddress = 10.8.1.0/24\nListenPort = 55424\n';

const TrafficRule _rule = TrafficRule(
  kind: RuleKind.zone,
  value: 'example.ru',
  direction: RuleDirection.bypass,
);

FakeSshSession _server({String conf = _conf}) =>
    FakeSshSession()
      ..containerFiles[containerPathsOf(DockerContainer.awg2).config] = conf;

ServerPatchContext _context(
  FakeSshSession session, {
  Map<String, Object?> settings = const {},
}) => ServerPatchContext(
  session: session,
  container: ContainerConfig(
    containerName: DockerContainer.awg2.wireName,
    protocolConfig: OpaqueProtocolConfig(
      server: const {},
      client: const {},
      protocolName: DockerContainer.awg2.protocol.wireName,
    ),
  ),
  docker: DockerContainer.awg2,
  settings: settings,
);

String _carried(String hook, String path) {
  final line = hook
      .split('\n')
      .firstWhere((line) => line.endsWith('| base64 -d > $path'));
  return utf8.decode(base64.decode(line.split("'")[1]));
}

void main() {
  const patch = ManagedRulesPatch();

  group('publishing a set', () {
    test('keeps where the server answers and what', () async {
      final applied = await patch.apply(
        _context(_server(), settings: managedRulesRequest([_rule])),
      );

      expect(
        decodeManagedRulesSource(applied.settings),
        const ManagedRulesSource(
          address: '10.8.1.0',
          port: ManagedRulesPatch.port,
        ),
      );
      expect(decodeManagedRules(applied.settings), [_rule]);
    });

    test('is refused where the tunnel address cannot be read', () async {
      await expectLater(
        patch.apply(_context(FakeSshSession())),
        throwsA(
          isA<PatchFailure>().having(
            (failure) => failure.reason,
            'reason',
            PatchFailureReason.containerUnreachable,
          ),
        ),
      );
    });
  });

  group('the hook it lays down', () {
    test('leaves the listening to the container responder', () async {
      final applied = await patch.apply(
        _context(_server(), settings: managedRulesRequest([_rule])),
      );

      expect(applied.containerHook, isNot(contains('nc -lk')));
      expect(
        applied.containerHook,
        contains("pkill -f '[m]anaged-rules/serve'"),
        reason: 'the responder an older client started gives the port up',
      );
    });

    test('carries the set the devices parse back', () async {
      final applied = await patch.apply(
        _context(_server(), settings: managedRulesRequest([_rule])),
      );

      final document = _carried(
        applied.containerHook,
        TunnelResponderPatch.rulesDocument,
      );
      expect(decodeManagedRules({ManagedRulesKeys.document: document}), [
        _rule,
      ]);
    });

    test('taking the set off leaves the responder answering 404', () async {
      final session = _server();

      await patch.remove(_context(session));

      expect(
        session.scripts.single,
        contains('rm -f ${TunnelResponderPatch.rulesDocument}'),
      );
      expect(session.scripts.single, isNot(contains('[v]erqis/responder')));
    });
  });

  group('asking the machine', () {
    test('a listening responder is applied', () async {
      final session = FakeSshSession()
        ..answer('anaged-rules/serve', stdout: 'answering\n');

      expect(await patch.probe(_context(session)), ServerPatchState.applied);
    });

    test('a silent one is absent', () async {
      final session = FakeSshSession()
        ..answer('anaged-rules/serve', stdout: 'silent\n');

      expect(await patch.probe(_context(session)), ServerPatchState.absent);
    });

    test('no answer at all is unknown', () async {
      expect(
        await patch.probe(_context(FakeSshSession())),
        ServerPatchState.unknown,
      );
    });
  });
}
