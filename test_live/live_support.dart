/// What the live tests share: the way into a server and what they read off it.
library;

import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';

import '../tool/secrets.dart';

/// A setting of the run, from the environment or `../.env`.
String liveSetting(String name, [String fallback = '']) =>
    secret(name) ?? fallback;

/// Whether the scenario behind [name] was asked for with `1`.
bool liveAsked(String name) => liveSetting(name) == '1';

/// The way into the server of `VPS_HOST`. [defaultUser] stands in for a
/// `VPS_USER` that is not set.
ServerCredentials vpsCredentials({
  String defaultUser = '',
  SshJumpHost? jumpHost,
  String? Function(String name) setting = secret,
}) => ServerCredentials(
  userName: setting('VPS_USER') ?? defaultUser,
  secretData: setting('VPS_SECRET') ?? '',
  port: int.parse(setting('VPS_PORT') ?? '22'),
  jumpHost: jumpHost,
);

/// The stdout of a command that succeeded. Anything else is a failure of the
/// reading, which a check for absence would take for a pass.
Future<String> readRemote(SshSession session, String command) async {
  final result = await session.run(command);
  if (result.exitCode != 0) {
    throw StateError(
      '"$command" exited ${result.exitCode}: ${result.output.trim()}',
    );
  }
  return result.stdout;
}

/// Asks until an answer will do, all the questions of a scenario within one
/// deadline.
final class Patience {
  Patience({
    this.within = const Duration(minutes: 2),
    this.every = const Duration(seconds: 1),
  });

  final Duration within;
  final Duration every;

  final Stopwatch _spent = Stopwatch()..start();

  Future<T> until<T>(
    String what,
    Future<T> Function() ask,
    bool Function(T answer) ready,
  ) async {
    while (true) {
      final answer = await ask();
      if (ready(answer)) return answer;
      if (_spent.elapsed >= within) {
        throw StateError('$what did not come in ${_spent.elapsed}: $answer');
      }
      await Future<void>.delayed(every);
    }
  }
}

/// Waits until [container] has its tunnel interface up.
Future<void> waitForInterface(
  SshSession session,
  String container,
  Patience patience,
) async {
  final up = RegExp(r'^\d+: awg0(@\S+)?: <([^>]*,)?UP[,>]', multiLine: true);
  await patience.until<SshCommandResult>(
    'the tunnel interface',
    () => session.run('sudo docker exec -i $container ip -o link show awg0'),
    (answer) => answer.exitCode == 0 && up.hasMatch(answer.stdout),
  );
}

/// The rules of `iptables -S` in their order.
List<String> rulesIn(String output) => [
  for (final line in output.split('\n'))
    if (line.trim().isNotEmpty) line.trim(),
];

/// [rules] as they have to stand once the [count] carrying [tag] are gone.
List<String> withoutOwnRule(List<String> rules, String tag, {int count = 1}) {
  final own = rules.where((rule) => rule.contains(tag)).length;
  if (own != count) throw StateError('$own rules carry $tag, not $count');
  return [
    for (final rule in rules)
      if (!rule.contains(tag)) rule,
  ];
}

/// The entrypoint of [container], the stock one kept beside it and every hook,
/// each path with the digest of what it holds.
Future<Map<String, String>> entrypointFiles(
  SshSession session,
  String container,
) async => digestsIn(
  await readRemote(
    session,
    'sudo docker exec -i $container sh -c '
    '"for file in ${PatchEntrypoint.script} ${PatchEntrypoint.original} '
    '${PatchEntrypoint.hooks}/*; do '
    r'[ ! -f \"\$file\" ] || md5sum \"\$file\" || exit 1; done"',
  ),
);

/// `md5sum` read as path to digest.
Map<String, String> digestsIn(String output) => {
  for (final line in output.split('\n'))
    if (RegExp(r'^([0-9a-f]{32})  (\S+)$').firstMatch(line.trim())
        case final match?)
      match.group(2)!: match.group(1)!,
};

/// [files] as they have to stand once the patch [id] is off. The wrapper stays
/// for the hook of any other patch, and the last one gives the stock entrypoint
/// its place back.
Map<String, String> entrypointWithout(
  Map<String, String> files,
  ServerPatchId id,
) {
  final hook = PatchEntrypoint.hookPath(id);
  final stock = files[PatchEntrypoint.original];
  if (stock == null || !files.containsKey(hook)) {
    throw StateError('$hook is not laid over a saved entrypoint');
  }
  final left = {...files}
    ..remove(hook)
    ..remove(PatchEntrypoint.stopHookPath(id));
  final others = left.keys.any(
    (path) =>
        path.startsWith('${PatchEntrypoint.hooks}/') && path.endsWith('.sh'),
  );
  return others ? left : {PatchEntrypoint.script: stock};
}
