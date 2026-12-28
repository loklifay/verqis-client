import '../ssh/ssh_session.dart';

const String containerStartupPath = '/opt/amnezia/start.sh';

String containerStartupCommand(String container) =>
    'sudo docker exec -d $container sh -c '
    '"chmod a+x $containerStartupPath && $containerStartupPath"';

/// Writes [script], its variables already in, as the container's entrypoint
/// and runs it. The image carries one that only idles, so a container made
/// from it again serves nothing until this runs.
Future<void> runContainerStartup(
  SshSession session, {
  required String container,
  required String script,
}) async {
  await session.uploadTextToContainer(container, script, containerStartupPath);
  await session.run(containerStartupCommand(container));
}
