import '../../domain/protocol/vpn_protocol.dart';
import '../install/awg_source_image.dart';
import '../install/container_paths.dart';
import '../install/image_architecture.dart';
import 'script_assets.dart';

enum SharedScript {
  buildContainer('build_container.sh'),
  ensureBuildMemory('ensure_build_memory.sh'),
  releaseBuildMemory('release_build_memory.sh'),
  checkConnection('check_connection.sh'),
  checkServerIsBusy('check_server_is_busy.sh'),
  checkUserInSudo('check_user_in_sudo.sh'),
  installConntrack('install_conntrack.sh'),
  installDocker('install_docker.sh'),
  prepareHost('prepare_host.sh'),
  removeAllContainers('remove_all_containers.sh'),
  removeContainer('remove_container.sh'),
  setupHostFirewall('setup_host_firewall.sh'),
  updateServerPackages('update_server_packages.sh');

  const SharedScript(this.fileName);

  final String fileName;
}

/// The module without its tests, named one by one: an asset bundle has no
/// directory listing at runtime.
const String pqpskPeerRoot = 'server/pqpsk';
const List<String> pqpskPeerSources = <String>[
  'go.mod',
  'client.go',
  'conversation.go',
  'exchange.go',
  'frame.go',
  'key.go',
  'uapi.go',
  'ephemeral/registry.go',
  'ephemeral/serve.go',
  'peer/device.go',
  'peer/main.go',
];

const String portmapRoot = 'server/portmap';
const List<String> portmapSources = <String>[
  'go.mod',
  'control.go',
  'http.go',
  'lease.go',
  'natpmp.go',
  'policy.go',
  'pool.go',
  'rules.go',
  'table.go',
  'daemon/control.go',
  'daemon/listen.go',
  'daemon/main.go',
];

/// `template.conf` never runs: it becomes the client config.
enum ContainerScript {
  dockerfile('Dockerfile'),
  runContainer('run_container.sh'),
  configureContainer('configure_container.sh'),
  startup('start.sh'),
  clientTemplate('template.conf');

  const ContainerScript(this.fileName);

  final String fileName;
}

typedef AssetLoader = Future<String> Function(String key);

const String _assetRoot = 'assets/server_scripts';

/// The original's server scripts, taken as data with only CR dropped.
final class ScriptRegistry {
  const ScriptRegistry([AssetLoader? load]) : _load = load ?? loadScriptAsset;

  final AssetLoader _load;

  Future<String> shared(SharedScript script) =>
      _load('$_assetRoot/${script.fileName}');

  Future<String> forContainer(
    ContainerScript script,
    DockerContainer container,
  ) async {
    final text = await forFolder(script, scriptFolder(container));
    return container == DockerContainer.awgAlt
        ? _deriveSecondEntranceScript(text)
        : text;
  }

  Future<String> dockerfileFor(DockerContainer container) async {
    final pulled = await forContainer(ContainerScript.dockerfile, container);
    return compilesOnServer(scriptFolder(container))
        ? compiledAwgDockerfile(pulled)
        : pulled;
  }

  /// Keyed by path under the build context: AmneziaWG gets the files the
  /// client's patch changes.
  Future<Map<String, String>> buildContextOf(DockerContainer container) async {
    if (compilesOnServer(scriptFolder(container))) {
      return <String, String>{
        for (final name in awgEngineServerSources)
          'src/$name': await _load('$awgEngineServerRoot/$name'),
      };
    }
    return const <String, String>{};
  }

  Future<Map<String, String>> pqpskPeer() async => <String, String>{
    for (final name in pqpskPeerSources)
      name: await _load('$pqpskPeerRoot/$name'),
  };

  Future<Map<String, String>> portmap() async => <String, String>{
    for (final name in portmapSources) name: await _load('$portmapRoot/$name'),
  };

  /// For service containers, which have no [DockerContainer].
  Future<String> forFolder(ContainerScript script, String folder) =>
      _load('$_assetRoot/$folder/${script.fileName}');

  Future<String> freeBsd(FreeBsdScript script) =>
      _load('assets/host_scripts/freebsd/${script.fileName}');
}

/// Ours, not the original's: the sync tool never reaches this folder.
enum FreeBsdScript {
  checkHost('check_host.sh'),
  installPackages('install_packages.sh'),

  /// Run as a file: it holds the server's keys and two heredocs.
  configure('configure.sh'),
  setupFirewall('setup_firewall.sh'),
  startTunnel('start_tunnel.sh'),

  /// Leaves pf, its two anchors and forwarding on: harmless once empty, and
  /// nothing records whether they were on before.
  clear('clear.sh');

  const FreeBsdScript(this.fileName);

  final String fileName;
}

/// `amnezia-awg2` lives in `awg` and the older `amnezia-awg` in `awg_legacy`.
/// The second entrance shares `awg` and differs only by substitution.
String scriptFolder(DockerContainer container) => switch (container) {
  DockerContainer.awg2 || DockerContainer.awgAlt => 'awg',
  DockerContainer.awg => 'awg_legacy',
  DockerContainer.wireGuard => 'wireguard',
  DockerContainer.xray => 'xray',
  DockerContainer.ssXray ||
  DockerContainer.ipsec ||
  DockerContainer.openVpn ||
  DockerContainer.local => throw ArgumentError.value(
    container.wireName,
    'container',
    'has no scripts in this build',
  ),
};

/// Derived from `awg`, which is the original verbatim and is overwritten on
/// sync. Only `configure_container.sh` and `start.sh` change.
String _deriveSecondEntranceScript(String script) => script
    .replaceAll(
      containerDirectoryOf(DockerContainer.awg2),
      containerDirectoryOf(DockerContainer.awgAlt),
    )
    .replaceAll(
      containerPathsOf(DockerContainer.awg2).interface,
      containerPathsOf(DockerContainer.awgAlt).interface,
    );
