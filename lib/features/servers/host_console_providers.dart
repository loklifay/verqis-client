import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../data/install/host_status.dart';
import '../../data/install/install_output.dart';
import '../../data/ssh/server_session.dart';
import '../../data/ssh/ssh_session.dart';
import '../../domain/server/server.dart';
import 'servers_providers.dart';

part 'host_console_providers.g.dart';

const AppLogger _logger = AppLogger('hostConsole');

@immutable
final class ConsoleLine {
  const ConsoleLine({
    required this.command,
    required this.output,
    required this.exitCode,
    this.stopped = false,
  });

  final String command;
  final String output;

  /// `124` is `timeout` stopping a command past its two minutes.
  final int exitCode;

  /// By the stop button, whatever the code it then exited with.
  final bool stopped;

  bool get failed => exitCode != 0 && !stopped;
  bool get timedOut => exitCode == 124 && !stopped;
}

@immutable
final class HostConsole {
  const HostConsole({
    this.status = const HostStatus(),
    this.lines = const <ConsoleLine>[],
    this.running,
    this.stopping = false,
  });

  final HostStatus status;

  /// Newest last.
  final List<ConsoleLine> lines;

  /// The command still on the machine. What it has printed so far is in
  /// [hostConsoleLiveProvider].
  final String? running;

  /// Asked to stop [running], which has not answered yet.
  final bool stopping;

  HostConsole copyWith({
    HostStatus? status,
    List<ConsoleLine>? lines,
    bool? stopping,
  }) => HostConsole(
    status: status ?? this.status,
    lines: lines ?? this.lines,
    running: running,
    stopping: stopping ?? this.stopping,
  );
}

/// Apart from [HostConsoleController], so a chunk rebuilds only the
/// lines that show it. The controller watches it to keep it alive.
@riverpod
InstallOutput hostConsoleLive(Ref ref, String serverId) {
  final output = InstallOutput();
  ref.onDispose(output.dispose);
  return output;
}

/// One session for as long as the screen is open, closed with it: a login per
/// line would be slow and fill the auth log.
@riverpod
class HostConsoleController extends _$HostConsoleController {
  SshSession? _session;

  /// The tag of the command on the machine.
  String? _running;
  bool _stopAsked = false;

  @override
  Future<HostConsole> build(String serverId) async {
    ref.onDispose(_close);
    ref.watch(hostConsoleLiveProvider(serverId));

    final session = await _open();
    if (session == null) return const HostConsole();
    return HostConsole(status: await readHostStatus(session));
  }

  Future<void> refresh() async {
    final session = _session ?? await _open();
    if (session == null) return;
    try {
      final status = await readHostStatus(session);
      if (!ref.mounted) return;
      state = AsyncData(
        (state.value ?? const HostConsole()).copyWith(status: status),
      );
    } on AppFailure catch (failure) {
      if (!ref.mounted) return;
      state = AsyncError(failure, StackTrace.current);
    }
  }

  /// A failing command is an answer, not an error.
  Future<void> run(String command) async {
    final trimmed = command.trim();
    if (trimmed.isEmpty) return;

    final current = state.value ?? const HostConsole();
    final session = _session ?? await _open();
    if (session == null) return;

    final live = ref.read(hostConsoleLiveProvider(serverId))..startStep();
    final tag = _newTag();
    _running = tag;
    _stopAsked = false;
    state = AsyncData(
      HostConsole(
        status: current.status,
        lines: current.lines,
        running: trimmed,
      ),
    );
    try {
      final result = await session.run(
        consoleCommandOf(trimmed, tag: tag),
        onOutput: live.add,
      );
      if (!ref.mounted) return;
      final line = ConsoleLine(
        command: trimmed,
        output: result.output.trimRight(),
        exitCode: result.exitCode,
        stopped: _stopAsked,
      );
      final latest = state.value ?? current;
      state = AsyncData(
        HostConsole(status: latest.status, lines: [...latest.lines, line]),
      );
    } on AppFailure catch (failure) {
      if (!ref.mounted) return;
      _logger.failure('A console command did not reach the machine', failure);
      await _close();
      if (!ref.mounted) return;
      state = AsyncError(failure, StackTrace.current);
    } finally {
      _running = null;
    }
  }

  /// Sent over a channel of its own: the running one is busy with the command.
  /// Without `pkill` on the machine the two-minute bound still ends it.
  Future<void> stop() async {
    final tag = _running;
    final session = _session;
    final current = state.value;
    if (tag == null || session == null || current == null || _stopAsked) {
      return;
    }
    _stopAsked = true;
    state = AsyncData(current.copyWith(stopping: true));
    try {
      await session.run(consoleStopCommandOf(tag));
    } on AppFailure catch (failure) {
      _logger.failure('Could not stop a console command', failure);
    }
  }

  String _newTag() {
    final random = Random.secure();
    return List.generate(
      12,
      (_) => random.nextInt(36).toRadixString(36),
    ).join();
  }

  void clear() {
    final current = state.value;
    if (current == null || current.running != null) return;
    state = AsyncData(current.copyWith(lines: const <ConsoleLine>[]));
  }

  /// Null also for a screen left meanwhile, whose disposal closed nothing yet.
  Future<SshSession?> _open() async {
    final server = ref
        .read(serversControllerProvider)
        .value
        ?.servers
        .withId(serverId);
    final credentials = server?.credentials;
    if (server == null || credentials == null) return null;

    final session = await openFreshSession(ref, server.hostName, credentials);
    if (!ref.mounted) {
      await session.close();
      return null;
    }
    _session = session;
    return session;
  }

  Future<void> _close() async {
    final session = _session;
    _session = null;
    await session?.close();
  }
}
