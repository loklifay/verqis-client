import 'app_command.dart';

/// A key shares the scheme as `verqis://<base64>`, and no key body is a bare
/// command word followed by the end, `/`, `?` or `#`.
final RegExp _commandWord = RegExp(r'^verqis://([a-z]+)(?=$|[/?#])');

const String _sectionsParameter = 'sections';

sealed class CommandLinkParse {
  const CommandLinkParse();
}

/// A key or anything else the import reads.
final class NotCommandLink extends CommandLinkParse {
  const NotCommandLink();
}

final class CommandLink extends CommandLinkParse {
  const CommandLink(this.command);

  final AppCommand command;
}

/// A command word whose arguments do not make a command.
final class BrokenCommandLink extends CommandLinkParse {
  const BrokenCommandLink(this.kind);

  final CommandKind kind;
}

CommandLinkParse parseCommandLink(String text) {
  final trimmed = text.trim();
  final kind = switch (_commandWord.firstMatch(trimmed)?.group(1)) {
    final String word => CommandKind.of(word),
    null => null,
  };
  if (kind == null || !kind.entrances.contains(CommandEntrance.link)) {
    return const NotCommandLink();
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return BrokenCommandLink(kind);
  final path = [
    for (final segment in uri.pathSegments)
      if (segment.isNotEmpty) segment,
  ];

  final command = switch (kind) {
    CommandKind.connect when path.isEmpty => const ConnectCommand(),
    CommandKind.disconnect when path.isEmpty => const DisconnectCommand(),
    CommandKind.toggle when path.isEmpty => const ToggleCommand(),
    CommandKind.server when path.length == 1 => SwitchServerCommand(path.first),
    CommandKind.servers when path.isEmpty => const OpenServersCommand(),
    CommandKind.reset when path.isEmpty => _resetOf(
      uri.queryParameters[_sectionsParameter],
    ),
    _ => null,
  };
  return command == null ? BrokenCommandLink(kind) : CommandLink(command);
}

/// Null when a section is missing or unknown, so the whole link is refused.
ResetCommand? _resetOf(String? sections) {
  if (sections == null) return null;
  final named = <CommandResetSection>{};
  for (final word in sections.split(',')) {
    final section = CommandResetSection.of(word.trim());
    if (section == null) return null;
    named.add(section);
  }
  return named.isEmpty ? null : ResetCommand(named);
}

String commandLinkOf(AppCommand command) {
  final base = 'verqis://${command.kind.word}';
  switch (command) {
    case SwitchServerCommand(:final serverId):
      return '$base/${Uri.encodeComponent(serverId)}';
    case ResetCommand(:final sections):
      final words = [
        for (final section in CommandResetSection.values)
          if (sections.contains(section)) section.word,
      ];
      return '$base?$_sectionsParameter=${words.join(',')}';
    case ConnectCommand() ||
        DisconnectCommand() ||
        ToggleCommand() ||
        OpenServersCommand():
      return base;
  }
}
