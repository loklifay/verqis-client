import 'dart:convert';

import 'package:verqis_client/data/config/managed_rules_codec.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/managed_rules_dns.dart';
import 'package:verqis_client/data/install/patch_host_hooks.dart';
import 'package:verqis_client/data/install/patches/tunnel_responder_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/domain/traffic/managed_rules.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

const String _document = '{"version":1,"rules":[]}';

final String _hookPath = PatchHostHooks.hookPath(
  AmneziaDns.containerName,
  ServerPatchId.managedRules,
);

FakeSshSession _machine() => FakeSshSession()
  ..answer(
    PatchHostHooks.agentStateCommand,
    stdout: 'true ${PatchHostHooks.agentRevision}\n',
  );

ContainerConfig _entrance({ManagedRulesSource? own}) => ContainerConfig(
  containerName: DockerContainer.awg2.wireName,
  protocolConfig: OpaqueProtocolConfig(
    server: const {},
    client: const {},
    protocolName: DockerContainer.awg2.protocol.wireName,
  ),
  patches: {
    if (own != null)
      ServerPatchId.managedRules: encodeManagedRulesSettings(own, const []),
  },
);

Server _server({bool dns = false, bool published = false}) {
  final server = Server(
    id: 'a',
    name: 'Berlin',
    hostName: '203.0.113.10',
    containers: [
      _entrance(own: const ManagedRulesSource(address: '10.8.1.0', port: 8453)),
    ],
  );
  if (!dns) return server;
  final installed = withAmneziaDnsService(server);
  final record = amneziaDnsRecordOf(installed);
  if (record == null) fail('AmneziaDNS has no record');
  return installed.withContainer(
    published
        ? record.withPatch(
            ServerPatchId.managedRules,
            encodeManagedRulesSettings(amneziaDnsRulesSource, const []),
          )
        : record,
  );
}

String _hostHookOf(FakeSshSession session) => utf8.decode(
  session.uploadedFiles.entries
      .firstWhere(
        (entry) =>
            utf8.decode(entry.value).contains('AmneziaDNS answers the rules'),
      )
      .value,
);

void main() {
  group('publishing on AmneziaDNS', () {
    test('lays the set and its responder on the data volume', () async {
      final session = _machine();

      await publishOnAmneziaDns(session, _document);

      final directory = '${AmneziaDns.dataDirectory}/managed-rules';
      expect(session.containerFiles['$directory/rules.json'], _document);
      expect(
        session.containerFiles['$directory/serve'],
        tunnelResponderScript(directory),
      );
    });

    test('has the agent start the responder on its address alone', () async {
      final session = _machine();

      await publishOnAmneziaDns(session, _document);

      expect(
        _hostHookOf(session),
        contains('nc -lk -s ${AmneziaDns.address} -p $managedRulesPort -e '),
      );
      expect(
        session.commands,
        contains(contains(PatchHostHooks.runHookCommand(_hookPath))),
      );
    });

    test('withdrawing stops it and takes the hook away', () async {
      final session = _machine();

      await withdrawFromAmneziaDns(session);

      expect(session.commands, contains(contains('rm -rf ')));
      expect(session.commands, contains(contains('sudo rm -f $_hookPath')));
    });
  });

  group('where a key fetches its set', () {
    test('is AmneziaDNS once it publishes one, for every entrance', () {
      final server = _server(dns: true, published: true);

      expect(
        managedRulesSourceFor(server, server.containers.first),
        amneziaDnsRulesSource,
      );
    });

    test('is the entrance itself while AmneziaDNS publishes nothing', () {
      final server = _server(dns: true);

      expect(
        managedRulesSourceFor(server, server.containers.first)?.address,
        '10.8.1.0',
      );
    });

    test('is nowhere for an entrance and a server with no set', () {
      final server = Server(
        id: 'b',
        name: 'Paris',
        hostName: '203.0.113.11',
        containers: [_entrance()],
      );

      expect(managedRulesSourceFor(server, server.containers.single), isNull);
    });
  });
}
