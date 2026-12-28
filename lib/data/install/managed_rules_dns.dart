import '../../domain/server/server.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/service/service_container.dart';
import '../../domain/traffic/managed_rules.dart';
import '../config/managed_rules_codec.dart';
import '../ssh/ssh_session.dart';
import 'dns_configurator.dart';
import 'patch_host_hooks.dart';
import 'patches/tunnel_responder_patch.dart';

/// On the data volume, so a reinstall and a move keep the set. The image starts
/// the responder from there, the agent starts it in an older image.
const String _directory = '${AmneziaDns.dataDirectory}/managed-rules';
const String _document = '$_directory/rules.json';
const String _responder = '$_directory/serve';

/// Where a resolver an older client set up keeps the set, its volume's own path.
const String _legacyDirectory =
    '${AmneziaDns.legacyDataDirectory}/managed-rules';

/// By name, never `-f`: the image's command line carries the responder's
/// path, and it is tini's, PID 1, so a match there stops the container. The
/// image runs no other `nc`.
const String _stop = 'pkill -x nc';

/// The responder reads the set on every request, so a listener already up
/// answers a new one too.
const String _listening = "netstat -ltn | grep -q ':$managedRulesPort '";

/// One set for the whole server: AmneziaDNS answers every protocol on it.
const ManagedRulesSource amneziaDnsRulesSource = ManagedRulesSource(
  address: AmneziaDns.address,
  port: managedRulesPort,
);

/// Lays [document] down and starts the responder where nothing listens yet.
/// Idempotent.
Future<void> publishOnAmneziaDns(SshSession session, String document) async {
  const container = AmneziaDns.containerName;
  await adoptEarlierDnsLayout(session);
  await session.run('sudo docker exec -i $container mkdir -p $_directory');
  await session.uploadTextToContainer(container, document, _document);
  await session.uploadTextToContainer(
    container,
    tunnelResponderScript(_directory),
    _responder,
  );
  await session.run('sudo docker exec -i $container chmod 755 $_responder');
  await installHostRunner(session);
  await writeHostHook(
    session: session,
    container: container,
    id: ServerPatchId.managedRules,
    hook: _hostHook,
  );
  await session.run(
    PatchHostHooks.runHookCommand(
      PatchHostHooks.hookPath(container, ServerPatchId.managedRules),
    ),
  );
}

/// The devices keep the version they accepted last. The set leaves the volume
/// through the image, so a stopped container loses it too, and a reinstall
/// over the volume starts no responder.
Future<void> withdrawFromAmneziaDns(SshSession session) async {
  const container = AmneziaDns.containerName;
  await session.run('sudo docker exec -i $container $_stop || true');
  await session.run(
    'sudo docker run --rm --volumes-from $container '
    '--entrypoint rm $container -rf $_directory $_legacyDirectory || true',
  );
  await removeHostHook(
    session: session,
    container: container,
    id: ServerPatchId.managedRules,
  );
  if (!await hasHostHooks(session)) await removeHostRunner(session);
}

final String _hostHook =
    '''
#!/bin/sh
# Written by the Verqis client: AmneziaDNS answers the rules for devices.
${waitForContainer(AmneziaDns.containerName)}
docker exec ${AmneziaDns.containerName} test -x $_responder < /dev/null || exit 0
docker exec ${AmneziaDns.containerName} sh -c "$_listening" < /dev/null && exit 0
docker exec -d ${AmneziaDns.containerName} nc -lk -s ${AmneziaDns.address} -p $managedRulesPort -e $_responder < /dev/null
''';

/// The record of AmneziaDNS on [server], which keeps the set it publishes.
ContainerConfig? amneziaDnsRecordOf(Server server) => server.serviceContainers
    .where((container) => container.service == ServiceContainer.amneziaDns)
    .firstOrNull;

/// Where a key issued from [owned] fetches its set: AmneziaDNS when it publishes
/// one, else the container's own responder.
ManagedRulesSource? managedRulesSourceFor(
  Server server,
  ContainerConfig owned,
) {
  final dns = amneziaDnsRecordOf(server);
  if (dns != null && dns.hasPatch(ServerPatchId.managedRules)) {
    return amneziaDnsRulesSource;
  }
  return decodeManagedRulesSource(
    owned.settingsOfPatch(ServerPatchId.managedRules),
  );
}
