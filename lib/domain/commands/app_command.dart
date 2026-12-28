/// Where a command comes from. A link is untrusted and always asks first, the
/// plugin, the console and MCP carry their own trust.
enum CommandEntrance { link, plugin, console, mcp }

/// The commands taken from outside the app's own screens, one word for each in
/// every entrance that takes it. The Android plugin reads the same list.
enum CommandKind {
  connect(
    'connect',
    entrances: {
      CommandEntrance.link,
      CommandEntrance.plugin,
      CommandEntrance.console,
      CommandEntrance.mcp,
    },
  ),
  disconnect(
    'disconnect',
    entrances: {
      CommandEntrance.link,
      CommandEntrance.plugin,
      CommandEntrance.console,
      CommandEntrance.mcp,
    },
    lowersProtection: true,
  ),
  toggle(
    'toggle',
    entrances: {
      CommandEntrance.link,
      CommandEntrance.plugin,
      CommandEntrance.console,
    },
    lowersProtection: true,
  ),
  server('server', entrances: {CommandEntrance.link}, changesSettings: true),
  servers('servers', entrances: {CommandEntrance.link}),
  reset('reset', entrances: {CommandEntrance.link}, changesSettings: true);

  const CommandKind(
    this.word, {
    required this.entrances,
    this.lowersProtection = false,
    this.changesSettings = false,
  });

  final String word;
  final Set<CommandEntrance> entrances;

  /// Traffic may leave past the tunnel once it is carried out.
  final bool lowersProtection;
  final bool changesSettings;

  static CommandKind? of(String word) {
    for (final kind in values) {
      if (kind.word == word) return kind;
    }
    return null;
  }
}

/// The parts of the reset by section a link may name. The application's
/// settings are not one: their reset closes the app.
enum CommandResetSection {
  rules('rules'),
  apps('apps'),
  dns('dns'),
  killSwitch('kill-switch'),
  profiles('profiles'),
  trustedNetworks('networks');

  const CommandResetSection(this.word);

  final String word;

  static CommandResetSection? of(String word) {
    for (final section in values) {
      if (section.word == word) return section;
    }
    return null;
  }
}

sealed class AppCommand {
  const AppCommand();

  CommandKind get kind;
}

final class ConnectCommand extends AppCommand {
  const ConnectCommand();

  @override
  CommandKind get kind => CommandKind.connect;
}

final class DisconnectCommand extends AppCommand {
  const DisconnectCommand();

  @override
  CommandKind get kind => CommandKind.disconnect;
}

final class ToggleCommand extends AppCommand {
  const ToggleCommand();

  @override
  CommandKind get kind => CommandKind.toggle;
}

/// Only opens the list: nothing changes until a server there is chosen.
final class OpenServersCommand extends AppCommand {
  const OpenServersCommand();

  @override
  CommandKind get kind => CommandKind.servers;
}

final class SwitchServerCommand extends AppCommand {
  const SwitchServerCommand(this.serverId);

  final String serverId;

  @override
  CommandKind get kind => CommandKind.server;

  @override
  bool operator ==(Object other) =>
      other is SwitchServerCommand && other.serverId == serverId;

  @override
  int get hashCode => serverId.hashCode;
}

final class ResetCommand extends AppCommand {
  const ResetCommand(this.sections);

  final Set<CommandResetSection> sections;

  @override
  CommandKind get kind => CommandKind.reset;

  @override
  bool operator ==(Object other) =>
      other is ResetCommand &&
      other.sections.length == sections.length &&
      other.sections.containsAll(sections);

  @override
  int get hashCode => Object.hashAllUnordered(sections);
}
