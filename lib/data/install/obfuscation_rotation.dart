import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../config/awg_conf.dart';
import '../config/awg_generator.dart';
import '../config/config_keys.dart';
import '../config/json_read.dart';
import '../ssh/container_runtime.dart';
import '../ssh/ssh_session.dart';
import 'container_paths.dart';
import 'freebsd_host.dart';
import 'server_config_file.dart';
import 'wireguard_configurator.dart';

const AppLogger _logger = AppLogger('obfuscation');

/// The interface a set is tried on before the live one is touched. It exists
/// only for the length of one probe.
const String engineProbeInterface = 'awgprobe';

/// On the server, so the way back is reachable from another device too.
String previousObfuscationPath(DockerContainer container) =>
    '${containerDirectoryOf(container)}/obfuscation.previous';

Future<Map<String, Object?>> readServerObfuscation({
  required SshSession session,
  required DockerContainer container,
}) async {
  final conf = await _readConf(session, container);
  return readAwgObfuscation(conf);
}

Future<Map<String, Object?>?> readPreviousObfuscation({
  required SshSession session,
  required DockerContainer container,
}) async {
  final text = await session.readTextFromContainer(
    container.wireName,
    previousObfuscationPath(container),
  );
  if (text.trim().isEmpty) return null;
  final settings = readAwgObfuscation(text);
  return settings.isEmpty ? null : settings;
}

/// Idempotent: the previous set is saved only when it differs from [settings],
/// so a repeat keeps the way back. Returns the set actually written, which is
/// what clients must be given, as the engine may take only older generations.
Future<Map<String, Object?>> applyServerObfuscation({
  required SshSession session,
  required DockerContainer container,
  required Map<String, Object?> settings,
}) async {
  if (await session.hostSystem() == HostSystem.freeBsd) {
    requireFreeBsdObfuscation(settings);
  }
  final conf = await _readConf(session, container);
  final current = readAwgObfuscation(conf);
  final wanted = await obfuscationTheEngineTakes(
    session: session,
    container: container,
    settings: settings,
  );

  if (!_sameSet(current, wanted)) {
    await session.uploadTextToContainer(
      container.wireName,
      _asLines(current),
      previousObfuscationPath(container),
    );
  }

  final runtime = await session.runtime();
  String carrying(String conf, Map<String, Object?> set) =>
      runtime.awgServerConf(
        writeAwgObfuscation(conf, set, commented: awgCommentedOnServer),
      );
  var before = conf;
  var written = conf;
  await rewriteServerConfig(session, container, (conf) {
    before = conf;
    return written = carrying(conf, wanted);
  });

  final raised = await _raiseInterface(session, container);
  if (raised) return wanted;

  // Only the set goes back where the peers changed meanwhile.
  await rewriteServerConfig(
    session,
    container,
    (conf) => conf == written ? before : carrying(conf, current),
  );
  await _raiseInterface(session, container);
  await _forgetPreviousObfuscation(session: session, container: container);
  throw const ServerFailure(ServerFailureReason.obfuscationRejected);
}

/// The part of [settings] that [applyServerObfuscation] would write, asked of
/// the engine beside the live interface, which stays untouched.
Future<Map<String, Object?>> obfuscationTheEngineTakes({
  required SshSession session,
  required DockerContainer container,
  required Map<String, Object?> settings,
}) async {
  final allowed = await _engineAccepts(
    session,
    container,
    _forContainer(container, settings, containerObfuscationKeys(container)),
  );
  return _forContainer(container, settings, allowed);
}

/// One step back and no further.
Future<Map<String, Object?>> rollbackServerObfuscation({
  required SshSession session,
  required DockerContainer container,
}) async {
  final previous = await readPreviousObfuscation(
    session: session,
    container: container,
  );
  if (previous == null) {
    throw const ConfigFailure(ConfigFailureReason.missing);
  }

  final restored = await applyServerObfuscation(
    session: session,
    container: container,
    settings: previous,
  );
  await _forgetPreviousObfuscation(session: session, container: container);
  return restored;
}

Future<void> _forgetPreviousObfuscation({
  required SshSession session,
  required DockerContainer container,
}) async {
  final runtime = await session.runtime();
  await session.run(
    '${runtime.exec(container.wireName)} '
    'rm -f ${previousObfuscationPath(container)}',
  );
}

/// Not a container restart: its start script would duplicate every firewall
/// rule.
Future<bool> _raiseInterface(
  SshSession session,
  DockerContainer container,
) async {
  final paths = containerPathsOf(container);
  final runtime = await session.runtime();
  final result = await session.run(
    "${runtime.exec(container.wireName)} bash -c '"
    '${paths.binary}-quick down ${paths.config} >/dev/null 2>&1; '
    "${paths.binary}-quick up ${paths.config}'",
  );
  if (result.exitCode != 0) return false;
  // A sweep may have edited the file while the interface was coming up on it.
  await syncPeers(session, container);

  final shown = await session.run(
    '${runtime.exec(container.wireName)} '
    '${runtime.interfaceShown(paths.interface)}',
  );
  return shown.exitCode == 0;
}

Future<String> _readConf(SshSession session, DockerContainer container) async {
  final conf = await session.readTextFromContainer(
    container.wireName,
    containerPathsOf(container).config,
  );
  if (conf.trim().isEmpty) {
    throw const ServerFailure(ServerFailureReason.containerMissing);
  }
  return conf;
}

Map<String, Object?> _forContainer(
  DockerContainer container,
  Map<String, Object?> settings,
  Set<String> allowed,
) => <String, Object?>{
  for (final key in ConfigKeys.awgProtocolKeys)
    if (allowed.contains(key))
      if (readString(settings, key) case final String value) key: value,
};

/// The generations a probe climbs, each adding keys to the one below.
const List<AwgVersion> _probedGenerations = [
  AwgVersion.v1,
  AwgVersion.v2,
  AwgVersion.v3,
];

/// The keys of [wanted] the engine in [container] takes, tried on a throwaway
/// interface beside the live one. Generations are tried whole and in order, as
/// the engine checks keys against each other (Jmin against Jmax).
Future<Set<String>> _engineAccepts(
  SshSession session,
  DockerContainer container,
  Map<String, Object?> wanted,
) async {
  final guessed = containerObfuscationKeys(container);
  if (container == DockerContainer.awg) return guessed;

  final tiers = <(AwgVersion, String)>[];
  var asked = 0;
  for (final generation in _probedGenerations) {
    final keys = awgKeysOf(generation).difference(awgCommentedOnServer);
    final lines = [
      for (final key in ConfigKeys.awgProtocolKeys)
        if (keys.contains(key))
          if (readString(wanted, key) case final String value) '$key = $value',
    ];
    // The script quotes each tier whole, so a hand-typed quote would break it.
    if (lines.any((line) => line.contains("'"))) return guessed;
    if (lines.length == asked) continue;
    asked = lines.length;
    tiers.add((generation, lines.join('\n')));
  }
  if (tiers.isEmpty) return guessed;

  final result = await session.runScriptInContainer(
    container.wireName,
    _engineProbeScript(await session.runtime(), [
      for (final (_, lines) in tiers) lines,
    ]),
  );
  final reached = RegExp(
    r'^accepted=(\d+)$',
    multiLine: true,
  ).firstMatch(result.stdout)?.group(1);
  if (result.exitCode != 0 || reached == null) {
    _logger.warning(
      'The engine probe did not run (exit ${result.exitCode}); '
      'the container scripts decide the keys',
    );
    return guessed;
  }

  final passed = int.parse(reached);
  if (passed == 0) {
    throw const ServerFailure(ServerFailureReason.obfuscationRejected);
  }
  final generation = tiers[passed - 1].$1;
  if (passed < tiers.length) {
    _logger.info(
      'The engine takes generation ${generation.wireName} and no newer; '
      'the set is cut down to it',
    );
  }
  return guessed.intersection(
    awgKeysOf(generation).union(awgCommentedOnServer),
  );
}

/// Each tier is the whole of the set up to its generation. The script prints
/// how many tiers in a row the engine took.
String _engineProbeScript(ContainerRuntime runtime, List<String> tiers) {
  const probe = engineProbeInterface;
  const file = '/tmp/$probe.conf';
  final attempts = [
    for (final (index, lines) in tiers.indexed)
      "try_tier '${runtime.awgServerConf(lines)}' && passed=${index + 1} &&",
  ].join('\n');
  return """
${runtime.interfaceRemoved(probe)} 2>/dev/null
${runtime.interfaceAdded(probe)} || exit 3
key=\$(awg genkey) || exit 3
try_tier() {
  printf '[Interface]\\nPrivateKey = %s\\n%s\\n' "\$key" "\$1" > $file
  awg setconf $probe $file >/dev/null 2>&1
}
passed=0
$attempts
true
${runtime.interfaceRemoved(probe)} 2>/dev/null
rm -f $file
echo "accepted=\$passed"
""";
}

bool _sameSet(Map<String, Object?> current, Map<String, Object?> wanted) {
  for (final key in ConfigKeys.awgProtocolKeys) {
    if (readString(current, key) != readString(wanted, key)) return false;
  }
  return true;
}

String _asLines(Map<String, Object?> settings) => [
  for (final key in ConfigKeys.awgProtocolKeys)
    if (readString(settings, key) case final String value) '$key = $value',
  '',
].join('\n');
