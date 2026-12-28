import 'package:meta/meta.dart';

import 'container_runtime.dart';

/// [output] merges both streams, as the scripts answer on either: `lsof` on
/// stdout, `sudo` on stderr.
@immutable
final class SshCommandResult {
  const SshCommandResult({
    required this.stdout,
    required this.stderr,
    required this.exitCode,
  });

  final String stdout;
  final String stderr;
  final int exitCode;

  String get output => stderr.isEmpty ? stdout : '$stdout$stderr';
}

/// Failures arrive as `AppFailure`, no `dartssh2` exception crosses it.
abstract interface class SshSession {
  /// [onOutput] hears both streams as they arrive, besides the result.
  Future<SshCommandResult> run(
    String command, {
    void Function(String chunk)? onOutput,
  });

  /// One command per line, as [splitScript] cuts it. [onOutput] hears both
  /// streams as they arrive, besides the result.
  Future<SshCommandResult> runScript(
    String script, {
    void Function(String chunk)? onOutput,
  });

  Future<void> uploadFile(String remotePath, List<int> data);

  Future<SshCommandResult> runScriptInContainer(
    String container,
    String script, {
    String shell = 'bash',
  });

  Future<void> uploadTextToContainer(
    String container,
    String text,
    String remotePath, {
    bool append = false,
  });

  Future<String> readTextFromContainer(String container, String remotePath);

  /// [readTextFromContainer] of every path in one round trip, in order.
  Future<List<String>> readTextsFromContainer(
    String container,
    List<String> remotePaths,
  );

  /// Whether the connection still answers within [within]: one left idle may
  /// have been cut without a word, and a command on it would wait for TCP.
  Future<bool> answers({required Duration within});

  /// Asked once per session and remembered.
  Future<HostSystem> hostSystem();

  /// Opens a fresh connection to the same host with the same credentials and
  /// host key check in place of this one, which a restart of the tunnel it
  /// rode may have cut. Throws the connecting failure and keeps the old one.
  Future<void> reconnect();

  Future<void> close();
}

extension SessionRuntime on SshSession {
  Future<ContainerRuntime> runtime() async => (await hostSystem()).runtime;
}

/// The command travels on stdin: sshd hands an `exec` argument to the login
/// shell, and under `fish` or `csh` the POSIX scripts fail in ways the host
/// checks read as a busy package manager.
const String remoteShell = 'sh';

/// The trailing newline makes the last line a complete command.
String shellInput(String command) =>
    command.endsWith('\n') ? command : '$command\n';

/// What a copy into a container that is not there prints.
bool containerUploadMissed(String output) =>
    output.contains('Error') && output.contains('No such container');

String quoteForShell(String script) => "'${script.replaceAll("'", "'\\''")}'";

/// As the original runs it: a trailing backslash continues the line, `#` lines
/// are dropped, and each command gets its own channel. Scripts with heredocs
/// are uploaded as files instead.
List<String> splitScript(String script) {
  final commands = <String>[];
  final pending = StringBuffer();

  for (final line in script.replaceAll('\r', '').split('\n')) {
    if (line.isEmpty) continue;
    if (pending.isNotEmpty) pending.write('\n');
    pending.write(line);
    if (line.endsWith(r'\')) continue;

    final command = pending.toString();
    pending.clear();
    if (!command.startsWith('#')) commands.add(command);
  }

  return commands;
}
