import 'dart:convert';

import 'package:verqis_client/core/digest.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/detached_host_script.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/install/iptables_rules.dart';
import 'package:verqis_client/data/install/patch_host_hooks.dart';
import 'package:verqis_client/data/install/xray_server_apply.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/data/ssh/host_checks.dart';
import 'package:verqis_client/data/ssh/ssh_session.dart';

/// One text written into a container.
final class ContainerUpload {
  const ContainerUpload({
    required this.container,
    required this.path,
    required this.text,
    required this.append,
  });

  final String container;
  final String path;
  final String text;
  final bool append;
}

/// In-memory server: commands match by substring or pattern, first match wins.
/// Anything unmatched answers empty with exit code zero.
final class FakeSshSession implements SshSession {
  final List<String> commands = <String>[];
  final List<String> scripts = <String>[];

  /// What each detached host script launched held, in order.
  final List<String> detachedScripts = <String>[];
  final Map<String, List<int>> uploadedFiles = <String, List<int>>{};
  final List<ContainerUpload> containerUploads = <ContainerUpload>[];

  /// Files that already exist inside containers, read back by path.
  final Map<String, String> containerFiles = <String, String>{};

  /// The paths of each read from a container, one entry per round trip.
  final List<List<String>> containerReads = <List<String>>[];

  /// Files on the machine itself, as `writeHostFile` lays them and
  /// `readHostFile` reads them.
  final Map<String, String> hostFiles = <String, String>{};

  /// How many reads of a detached script's output still find what was there
  /// before it finished. It never finishes while [detachedFinishes] is false.
  int detachedLag = 0;
  bool detachedFinishes = true;
  final Map<String, String> _detachedPending = <String, String>{};

  /// Edits of a server config made elsewhere, one before each swap of it.
  final List<String Function(String config)> configEditsElsewhere =
      <String Function(String config)>[];

  final List<(Pattern, int)> _drops = <(Pattern, int)>[];
  bool _dropped = false;
  int _refusedReconnects = 0;
  int reconnects = 0;

  final List<(Pattern, SshCommandResult)> _answers =
      <(Pattern, SshCommandResult)>[];
  final List<(Pattern, List<String>)> _sequences = <(Pattern, List<String>)>[];
  final List<(Pattern, AppFailure)> _failures = <(Pattern, AppFailure)>[];

  bool isClosed = false;

  final List<(Pattern, Future<void>)> _holds = <(Pattern, Future<void>)>[];

  /// A matching `run` speaks its output and answers only once [until] does.
  void hold(Pattern command, Future<void> until) =>
      _holds.add((command, until));

  /// Whether `docker run` of the patch agent brings it up.
  bool agentStarts = true;
  bool _agentRunning = false;

  /// Who publishes ports: Docker through its `nat` chain, or podman via netavark.
  PortPublisher publisher = PortPublisher.docker;

  /// What `uname -s` would have named.
  HostSystem system = HostSystem.linux;

  /// Whether `xray run -test` takes a staged `server.json`.
  bool xrayAcceptsConfig = true;

  /// Whether xray is up after each restart, in turn. The last answer repeats.
  List<bool> xrayServes = <bool>[true];

  /// What `openssl x509 -fingerprint` prints for the XRay certificate.
  String xrayTlsPin =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

  void answer(
    Pattern command, {
    String stdout = '',
    String stderr = '',
    int exitCode = 0,
  }) => _answers.add((
    command,
    SshCommandResult(stdout: stdout, stderr: stderr, exitCode: exitCode),
  ));

  /// Answers a repeated command in turn, then keeps repeating the last answer.
  void answerEach(Pattern command, List<String> outputs) =>
      _sequences.add((command, List<String>.of(outputs)));

  /// A container path fails the upload to it.
  void failWith(Pattern command, AppFailure failure) =>
      _failures.add((command, failure));

  /// A `run` matching [command], or a detached script that does, works and then
  /// loses the connection. Everything fails until a `reconnect`, and the first
  /// [refusedReconnects] of those are refused.
  void dropAfter(Pattern command, {int refusedReconnects = 0}) =>
      _drops.add((command, refusedReconnects));

  void _whileConnected() {
    if (_dropped) throw const SshFailure(SshFailureReason.connectionLost);
  }

  @override
  Future<void> reconnect() async {
    if (_refusedReconnects > 0) {
      _refusedReconnects--;
      throw const SshFailure(SshFailureReason.unreachable);
    }
    _dropped = false;
    reconnects++;
  }

  @override
  Future<SshCommandResult> run(
    String command, {
    void Function(String chunk)? onOutput,
  }) async {
    _whileConnected();
    commands.add(command);
    final staged = _stagedFor(command);
    _layHostFile(command);
    _removeFiles(command);
    if (command == PatchHostHooks.agentRunCommand) {
      _agentRunning = agentStarts;
    } else if (command.contains('docker rm -f ${PatchHostHooks.agentName}')) {
      _agentRunning = false;
    }
    final result = _resultFor(command);
    if (result.stdout.contains(amneziaDnsWritten)) {
      containerFiles.addAll(staged);
    }
    if (result.output.isNotEmpty) onOutput?.call(result.output);
    for (final (pattern, until) in _holds) {
      if (_matches(pattern, command)) await until;
    }
    final launched = _detachedLaunch.firstMatch(command)?.group(1);
    final done = launched == null
        ? command
        : '$command\n${hostFiles[launched] ?? ''}';
    for (final (pattern, refusals) in _drops) {
      if (!_matches(pattern, done)) continue;
      _dropped = true;
      _refusedReconnects = refusals;
      throw const SshFailure(SshFailureReason.connectionLost);
    }
    return result;
  }

  /// Plays the digest and the swap of `rewriteServerConfig`. A swap taken is
  /// listed as an upload of the config itself.
  SshCommandResult? _serverConfig(String command) {
    final path = _configDigest.firstMatch(command)?.group(1);
    if (path == null) return null;
    final swap = _configSwap.firstMatch(command);
    if (swap != null && configEditsElsewhere.isNotEmpty) {
      containerFiles[path] = configEditsElsewhere.removeAt(0)(
        containerFiles[path] ?? '',
      );
    }
    final held = containerFiles[path];
    final digest = held == null ? '' : sha256Hex(utf8.encode(held));
    if (swap == null) {
      return SshCommandResult(stdout: '$digest\n', stderr: '', exitCode: 0);
    }
    final index = containerUploads.lastIndexWhere(
      (upload) => upload.path == swap.group(2),
    );
    final staged = containerUploads.removeAt(index);
    containerFiles.remove(staged.path);
    final taken = swap.group(1) == digest;
    if (taken) {
      containerFiles[path] = staged.text;
      containerUploads.insert(
        index,
        ContainerUpload(
          container: staged.container,
          path: path,
          text: staged.text,
          append: false,
        ),
      );
    }
    return SshCommandResult(
      stdout: 'verqis_config=${taken ? 'written' : 'changed'}\n',
      stderr: '',
      exitCode: 0,
    );
  }

  void _layHostFile(String command) {
    final match = _hostInstall.firstMatch(command);
    if (match == null) return;
    final data = uploadedFiles[match.group(1)];
    if (data != null) hostFiles[match.group(2)!] = utf8.decode(data);
  }

  /// Plays a detached host script: its output is what an answer configured
  /// for its text says, or for the XRay restart what [xrayServes] makes of it.
  SshCommandResult? _detached(String command) {
    final match = _detachedLaunch.firstMatch(command);
    if (match == null) return null;
    final path = match.group(1)!;
    final token = match.group(2)!;
    final script = hostFiles[path] ?? '';
    detachedScripts.add(script);
    final output = _configured(script)
        ? _resultFor(script).output
        : script.contains('xray_restart=')
        ? 'xray_restart=${_playXrayRestart()}\n'
        : '';
    final job = path.split('/').last.replaceFirst(RegExp(r'\.sh$'), '');
    _detachedPending[detachedOutputPath(job)] =
        '${output}verqis_detached=$token\n';
    return SshCommandResult(
      stdout: 'verqis_detached_started=$token\n',
      stderr: '',
      exitCode: 0,
    );
  }

  SshCommandResult? _hostRead(String command) {
    final match = _hostCat.firstMatch(command);
    if (match == null) return null;
    final path = match.group(1)!;
    final pending = _detachedPending[path];
    if (pending != null && detachedFinishes) {
      if (detachedLag > 0) {
        detachedLag--;
      } else {
        hostFiles[path] = pending;
        _detachedPending.remove(path);
      }
    }
    final text = hostFiles[path];
    return text == null
        ? null
        : SshCommandResult(stdout: text, stderr: '', exitCode: 0);
  }

  String _playXrayRestart() {
    if (_nextXrayServes()) return 'served';
    final previous = containerFiles[xrayPreviousConfigPath];
    if (previous == null) return 'not_serving';
    containerFiles[xrayContainerPaths.config] = previous;
    return _nextXrayServes() ? 'rolled_back' : 'not_serving';
  }

  bool _nextXrayServes() {
    final up = xrayServes.length > 1
        ? xrayServes.removeAt(0)
        : xrayServes.first;
    if (up) containerFiles.remove(xrayPreviousConfigPath);
    return up;
  }

  /// What AmneziaDNS takes in place of its own files, read before the
  /// transaction's own `rm -f` of the staged name runs.
  Map<String, String> _stagedFor(String command) => {
    for (final match in _stagedMove.allMatches(command))
      if (match.group(1) case final String from)
        if (match.group(2) case final String to)
          if (from.startsWith('$to.new.'))
            if (containerFiles[from] case final String text) to: text,
  };

  /// `rm -f` changes what [containerFiles] answers too.
  void _removeFiles(String command) {
    for (final match in _removal.allMatches(command)) {
      containerFiles.remove(match.group(1));
    }
  }

  @override
  Future<SshCommandResult> runScript(
    String script, {
    void Function(String chunk)? onOutput,
  }) async {
    _whileConnected();
    scripts.add(script);
    final result = _resultFor(script);
    if (result.output.isNotEmpty) onOutput?.call(result.output);
    return result;
  }

  @override
  Future<void> uploadFile(String remotePath, List<int> data) async {
    _whileConnected();
    uploadedFiles[remotePath] = data;
  }

  @override
  Future<SshCommandResult> runScriptInContainer(
    String container,
    String script, {
    String shell = 'bash',
  }) async {
    _whileConnected();
    scripts.add(script);
    containerShells.add(shell);
    if (_configured(script)) return _resultFor(script);
    return _xrayResult(script) ?? _resultFor(script);
  }

  bool _configured(String command) =>
      _failures.any((entry) => _matches(entry.$1, command)) ||
      _sequences.any((entry) => _matches(entry.$1, command)) ||
      _answers.any((entry) => _matches(entry.$1, command));

  /// Plays the container half of `applyXrayServerConfig` and the certificate.
  SshCommandResult? _xrayResult(String script) {
    final live = xrayContainerPaths.config;
    String? output;
    if (script == xraySwapScript) {
      final staged = containerFiles.remove(xrayStagedConfigPath);
      if (staged == null) {
        output = 'xray_apply=missing';
      } else if (!xrayAcceptsConfig) {
        output = 'xray_apply=invalid';
      } else {
        if (containerFiles[live] case final String previous) {
          containerFiles[xrayPreviousConfigPath] = previous;
        }
        containerFiles[live] = staged;
        output = 'xray_apply=swapped';
      }
    } else if (script.contains('xray_tls_pin=')) {
      output = 'xray_tls_pin=$xrayTlsPin';
    }
    return output == null
        ? null
        : SshCommandResult(stdout: '$output\n', stderr: '', exitCode: 0);
  }

  /// The shell each script run inside a container was given, in order.
  final List<String> containerShells = [];

  @override
  Future<void> uploadTextToContainer(
    String container,
    String text,
    String remotePath, {
    bool append = false,
  }) async {
    _whileConnected();
    _throwConfigured(remotePath);
    containerUploads.add(
      ContainerUpload(
        container: container,
        path: remotePath,
        text: text,
        append: append,
      ),
    );
    containerFiles[remotePath] = append
        ? '${containerFiles[remotePath] ?? ''}$text'
        : text;
  }

  @override
  Future<String> readTextFromContainer(
    String container,
    String remotePath,
  ) async {
    _whileConnected();
    containerReads.add([remotePath]);
    return containerFiles[remotePath] ?? '';
  }

  @override
  Future<List<String>> readTextsFromContainer(
    String container,
    List<String> remotePaths,
  ) async {
    _whileConnected();
    if (remotePaths.isNotEmpty) containerReads.add(remotePaths);
    return [for (final path in remotePaths) containerFiles[path] ?? ''];
  }

  /// What [answers] says of the connection.
  bool answering = true;

  /// What `answers` waits on before it tells, as a machine gone silent.
  Future<void>? probing;

  @override
  Future<bool> answers({required Duration within}) async {
    await probing;
    return answering && !isClosed;
  }

  @override
  Future<HostSystem> hostSystem() async => system;

  /// What `close` waits on before it is done, as a socket slow to let go.
  Future<void>? closing;

  @override
  Future<void> close() async {
    await closing;
    isClosed = true;
  }

  void _throwConfigured(String command) {
    for (final (pattern, failure) in _failures) {
      if (_matches(pattern, command)) throw failure;
    }
  }

  SshCommandResult _resultFor(String command) {
    _throwConfigured(command);
    for (final (pattern, outputs) in _sequences) {
      if (!_matches(pattern, command)) continue;
      final output = outputs.length > 1 ? outputs.removeAt(0) : outputs.first;
      return SshCommandResult(stdout: output, stderr: '', exitCode: 0);
    }
    for (final (pattern, result) in _answers) {
      if (_matches(pattern, command)) return result;
    }
    if (_serverConfig(command) ?? _detached(command) ?? _hostRead(command)
        case final result?) {
      return result;
    }
    if (command == portPublisherProbe) {
      return SshCommandResult(
        stdout: 'publisher=${publisher.name}\n',
        stderr: '',
        exitCode: 0,
      );
    }
    for (final marker in [amneziaDnsWritten, amneziaDnsReady]) {
      if (command.contains('echo $marker')) {
        return SshCommandResult(stdout: '$marker\n', stderr: '', exitCode: 0);
      }
    }
    if (command.contains('-o do-ip6')) {
      return const SshCommandResult(stdout: 'yes\n', stderr: '', exitCode: 0);
    }
    if (command.contains(packageManagerFreeMarker)) {
      return const SshCommandResult(
        stdout: '$packageManagerFreeMarker\n',
        stderr: '',
        exitCode: 0,
      );
    }
    if (_agentRunning && command == PatchHostHooks.agentStateCommand) {
      return const SshCommandResult(
        stdout: 'true ${PatchHostHooks.agentRevision}\n',
        stderr: '',
        exitCode: 0,
      );
    }
    return const SshCommandResult(stdout: '', stderr: '', exitCode: 0);
  }
}

final RegExp _removal = RegExp(r'rm -f (\S+)');

final RegExp _hostInstall = RegExp(r'^sudo install -D -m \S+ (\S+) (\S+)$');

final RegExp _hostCat = RegExp(r'^sudo cat (\S+) 2>/dev/null \|\| true$');

final RegExp _detachedLaunch = RegExp(r'/bin/sh (\S+\.sh) ([0-9a-f]+) ');

final RegExp _configDigest = RegExp(r'\{ sha256sum (\S+)');
final RegExp _configSwap = RegExp(
  r'!= "([0-9a-f]*)" \]; then rm -f (\S+\.new\.[0-9a-f]+);',
);

final RegExp _stagedMove = RegExp(r'mv -f (\S+\.new\.[0-9a-f]+) (\S+)');

bool _matches(Pattern pattern, String command) => switch (pattern) {
  final RegExp expression => expression.hasMatch(command),
  final String text => command.contains(text),
  _ => false,
};
