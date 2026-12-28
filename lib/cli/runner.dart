import 'dart:convert';
import 'dart:io';

import '../app/version.dart';
import '../data/settings/mcp_access_repository.dart';
import '../data/settings/preference_reader.dart';
import '../data/settings/session_preferences.dart';
import 'commands.dart';
import 'console_diagnostics.dart';
import 'l10n/cli_strings.g.dart';
import 'mcp/mcp_commands.dart';
import 'mcp/mcp_server.dart';
import 'mcp/mcp_tools.dart';
import 'privacy.dart';
import 'result.dart';
import 'tui/app.dart';
import 'tui/home_screen.dart';
import 'tui/terminal.dart';
import 'workspace.dart';

const int _defaultLogLines = 50;

Future<int> runCli(List<String> arguments) => runCliWith(
  arguments,
  workspace: CliWorkspace.open(),
  out: stdout,
  errors: stderr,
  openConsole: Terminal.open,
  systemLanguage: _systemLanguage(),
);

Future<int> runCliWith(
  List<String> arguments, {
  required CliWorkspace workspace,
  required StringSink out,
  required StringSink errors,
  required TuiConsole? Function() openConsole,
  required String systemLanguage,
  Future<void>? interrupted,
  Stream<List<int>>? input,
  Map<String, String>? environment,
}) async {
  final options = _Options.parse(arguments);
  final strings = _stringsFor(workspace, systemLanguage);
  final commands = CliCommands(workspace, strings);

  try {
    // stdout belongs to the protocol from here on: nothing else is printed.
    if (options.command == 'mcp' && options.rest.isEmpty && !options.help) {
      final agent = CliCommands(workspace, strings, privacy: agentPrivacy);
      final server = McpServer(
        tools: mcpTools(
          agent,
          diagnostics: mcpDiagnosticTools(ConsoleDiagnostics(agent)),
        ),
        grant: McpGate(
          workspace,
          (environment ?? Platform.environment)[mcpTokenVariable],
        ).call,
        version: appVersion,
        instructions: mcpInstructions,
      );
      await serveMcp(server, input ?? stdin, out);
      return CliExit.ok;
    }
    if (options.command == 'watch' && !options.help) {
      final result = await commands.watch(
        emit: (change) => _print(
          change,
          json: options.json,
          out: out,
          errors: errors,
          stream: true,
        ),
        until: interrupted ?? ProcessSignal.sigint.watch().first,
      );
      // Ctrl+C ends a stream, not an answer, so nothing is left to say.
      if (result.code != CliExit.ok) {
        _print(
          result,
          json: options.json,
          out: out,
          errors: errors,
          stream: true,
        );
      }
      return result.code;
    }
    final result = await _dispatch(commands, strings, options, openConsole);
    _print(result, json: options.json, out: out, errors: errors);
    return result.code;
  } finally {
    await workspace.close();
  }
}

Future<CliResult> _dispatch(
  CliCommands commands,
  CliStrings strings,
  _Options options,
  TuiConsole? Function() openConsole,
) async {
  if (options.help || options.command == null || options.command == 'help') {
    return commands.help();
  }
  return switch (options.command) {
    'status' => await commands.status(),
    'list' || 'servers' => await commands.list(),
    'connect' || 'up' => await commands.connect(options.argument),
    'config' => await commands.config(options.argument),
    'disconnect' || 'down' => await commands.disconnect(),
    'toggle' => await commands.toggle(),
    'pause' => switch (parseCliDuration(options.argument)) {
      final Duration length => await commands.pause(length),
      null => CliResult.failure(
        strings.cliBadDuration(value: options.argument ?? ''),
        code: CliExit.usage,
      ),
    },
    'resume' => await commands.resume(),
    'logs' || 'log' => await commands.logs(options.lines ?? _defaultLogLines),
    'version' => await commands.version(),
    'gui' => await commands.gui(options.rest),
    'renderer' => commands.renderer(options.argument),
    'tui' => await _runTui(commands, strings, openConsole),
    'mcp' => await McpCommands(commands).run(options.rest),
    final String name => CliResult.failure(
      strings.cliUnknownCommand(name: name),
      code: CliExit.usage,
    ),
    null => commands.help(),
  };
}

Future<CliResult> _runTui(
  CliCommands commands,
  CliStrings strings,
  TuiConsole? Function() openConsole,
) async {
  final terminal = openConsole();
  if (terminal == null) {
    return CliResult.failure(strings.cliUsage, code: CliExit.usage);
  }
  final app = TuiApp(
    terminal: terminal,
    workspace: commands.workspace,
    commands: commands,
    strings: strings,
  );
  try {
    await app.run(TuiHomeScreen(app));
  } finally {
    terminal.close();
  }
  return const CliResult();
}

/// A [stream] prints one JSON object per line, so it can be read as it comes.
void _print(
  CliResult result, {
  required bool json,
  required StringSink out,
  required StringSink errors,
  bool stream = false,
}) {
  if (json) {
    out.writeln(
      stream
          ? jsonEncode(result.data)
          : const JsonEncoder.withIndent('  ').convert(result.data),
    );
    return;
  }
  final sink = result.code == CliExit.ok ? out : errors;
  for (final line in result.lines) {
    sink.writeln(line);
  }
}

CliStrings _stringsFor(CliWorkspace workspace, String systemLanguage) {
  final chosen = storedLanguage(MapPreferences(workspace.preferences.read()));
  return CliStrings.of(chosen.languageCode ?? systemLanguage);
}

/// `Platform.localeName` is `ru-RU` on Windows and `ru_RU.UTF-8` elsewhere, so
/// only the part before the separator names a language.
String _systemLanguage() =>
    Platform.localeName.split(RegExp('[-_.]')).first.toLowerCase();

/// `90s`, `30m`, `2h`, `1h30m`, or a plain number of minutes.
Duration? parseCliDuration(String? value) {
  if (value == null || value.isEmpty) return null;
  final plain = int.tryParse(value);
  if (plain != null) {
    return plain > 0 ? Duration(minutes: plain) : null;
  }
  final parts = RegExp(r'(\d+)([smhd])').allMatches(value.toLowerCase());
  if (parts.isEmpty) return null;
  final consumed = parts.fold(0, (sum, match) => sum + match.group(0)!.length);
  if (consumed != value.length) return null;
  var total = Duration.zero;
  for (final part in parts) {
    final amount = int.parse(part.group(1)!);
    total += switch (part.group(2)) {
      's' => Duration(seconds: amount),
      'm' => Duration(minutes: amount),
      'h' => Duration(hours: amount),
      _ => Duration(days: amount),
    };
  }
  return total > Duration.zero ? total : null;
}

final class _Options {
  const _Options({
    this.command,
    this.argument,
    this.rest = const [],
    this.json = false,
    this.help = false,
    this.lines,
  });

  factory _Options.parse(List<String> arguments) {
    String? command;
    String? argument;
    final rest = <String>[];
    var json = false;
    var help = false;
    int? lines;

    for (var index = 0; index < arguments.length; index += 1) {
      final argument0 = arguments[index];
      // Everything after the verb `gui` belongs to the window, flags included.
      if (command == 'gui') {
        rest.add(argument0);
        continue;
      }
      switch (argument0) {
        case '--json':
          json = true;
        case '--help' || '-h':
          help = true;
        case '--lines' || '-n':
          index += 1;
          if (index < arguments.length) lines = int.tryParse(arguments[index]);
        default:
          if (command == null) {
            command = argument0;
          } else if (command == 'mcp') {
            rest.add(argument0);
          } else {
            argument ??= argument0;
          }
      }
    }

    return _Options(
      command: command,
      argument: argument,
      rest: rest,
      json: json,
      help: help,
      lines: lines,
    );
  }

  final String? command;
  final String? argument;
  final List<String> rest;
  final bool json;
  final bool help;
  final int? lines;
}
