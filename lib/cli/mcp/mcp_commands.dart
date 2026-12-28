import 'dart:io';

import '../../core/result.dart';
import '../../data/settings/mcp_access_repository.dart';
import '../../data/settings/mcp_setup.dart';
import '../../domain/settings/mcp_access.dart';
import '../../domain/settings/privacy.dart';
import '../commands.dart';
import '../l10n/cli_strings.g.dart';
import '../result.dart';

/// `verqis mcp on|off` and `verqis mcp token add|list|revoke`. Serving is the
/// runner's, since it owns stdin and stdout.
final class McpCommands {
  McpCommands(this.commands, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final CliCommands commands;
  final DateTime Function() _now;

  CliStrings get _strings => commands.strings;

  Future<CliResult> run(List<String> arguments) async => switch (arguments) {
    ['on'] => await _switch(enabled: true),
    ['off'] => await _switch(enabled: false),
    ['token', 'list'] => await _list(),
    ['token', 'add', ...final rest] => await _add(rest),
    ['token', 'revoke', ...final rest] when rest.isNotEmpty => await _revoke(
      rest.join(' '),
    ),
    _ => CliResult.failure(_strings.mcpUsage, code: CliExit.usage),
  };

  String levelWord(McpLevel level) => switch (level) {
    McpLevel.read => _strings.mcpLevelRead,
    McpLevel.control => _strings.mcpLevelControl,
    McpLevel.settings => _strings.mcpLevelSettings,
  };

  Future<McpAccess?> _load() async =>
      switch (await commands.workspace.mcp.load()) {
        Success(:final value) => value,
        Failure() => null,
      };

  /// Null when it was not written. [change] goes onto the document as stored
  /// at the write, since the window edits it too.
  Future<McpAccess?> _edit(McpAccess Function(McpAccess access) change) async {
    switch (await commands.workspace.mcp.update(change)) {
      case Failure():
        return null;
      case Success(:final value):
        await commands.workspace.tellTheWindow();
        return value;
    }
  }

  Future<CliResult> _switch({required bool enabled}) async {
    if (await _edit((access) => access.copyWith(enabled: enabled)) == null) {
      return CliResult.failure(_strings.mcpUnreadable);
    }
    return CliResult(
      lines: [enabled ? _strings.mcpAccessOn : _strings.mcpAccessOff],
      data: <String, Object?>{'enabled': enabled},
    );
  }

  Future<CliResult> _list() async {
    final access = await _load();
    if (access == null) return CliResult.failure(_strings.mcpUnreadable);
    return CliResult(
      lines: [
        access.enabled ? _strings.mcpAccessOn : _strings.mcpAccessOff,
        if (access.tokens.isEmpty) _strings.mcpTokensEmpty,
        for (final token in access.tokens)
          [
            token.id,
            token.name,
            levelWord(token.level),
            _day(token.createdAt),
            switch (token.lastUsedAt) {
              final DateTime used => _strings.mcpTokenUsedAt(date: _day(used)),
              null => _strings.mcpTokenNeverUsed,
            },
          ].join('  '),
      ],
      data: <String, Object?>{
        'enabled': access.enabled,
        'tokens': [
          for (final token in access.tokens)
            <String, Object?>{
              'id': token.id,
              'name': token.name,
              'level': token.level.name,
              'createdAt': token.createdAt.toUtc().toIso8601String(),
              'lastUsedAt': token.lastUsedAt?.toUtc().toIso8601String(),
            },
        ],
      },
    );
  }

  /// The least of the levels unless another is named.
  Future<CliResult> _add(List<String> arguments) async {
    var level = McpLevel.read;
    final words = <String>[];
    for (var index = 0; index < arguments.length; index += 1) {
      if (arguments[index] != '--level') {
        words.add(arguments[index]);
        continue;
      }
      index += 1;
      final named = index < arguments.length
          ? McpLevel.parse(arguments[index])
          : null;
      if (named == null) {
        return CliResult.failure(
          _strings.mcpTokenBadLevel,
          code: CliExit.usage,
        );
      }
      level = named;
    }
    final name = words.join(' ').trim();
    if (name.isEmpty) {
      return CliResult.failure(_strings.mcpTokenNoName, code: CliExit.usage);
    }
    // A secret printed on a stream is a secret given away.
    if (commands.privacy.settings.hides(PrivacyCategory.secrets)) {
      return CliResult.failure(_strings.mcpTokenHidden);
    }
    final issued = issueMcpToken(
      McpAccess.off,
      name: name,
      level: level,
      now: _now(),
    );
    final token = issued.access.tokens.single;
    final access = await _edit((current) => current.withToken(token));
    if (access == null) return CliResult.failure(_strings.mcpUnreadable);
    final executable = File(Platform.resolvedExecutable).path;
    final claude = claudeCodeSetup(
      executable: executable,
      token: issued.secret,
    );
    final codex = codexSetup(executable: executable, token: issued.secret);
    return CliResult(
      lines: [
        _strings.mcpTokenIssued(name: name, level: levelWord(level)),
        issued.secret,
        '',
        'Claude Code:',
        claude,
        '',
        'Codex, ~/.codex/config.toml:',
        codex,
        if (!access.enabled) ...['', _strings.mcpAccessOffHint],
      ],
      data: <String, Object?>{
        'id': token.id,
        'name': name,
        'level': level.name,
        'token': issued.secret,
        'variable': mcpTokenVariable,
        'enabled': access.enabled,
      },
    );
  }

  /// By id first, then by name, and every token of that name goes.
  Future<CliResult> _revoke(String which) async {
    final access = await _load();
    if (access == null) return CliResult.failure(_strings.mcpUnreadable);
    final byId = access.tokens.where((token) => token.id == which).toList();
    final gone = byId.isNotEmpty
        ? byId
        : access.tokens.where((token) => token.name == which).toList();
    if (gone.isEmpty) {
      return CliResult.failure(
        _strings.mcpTokenNotFound(name: which),
        code: CliExit.notFound,
      );
    }
    final saved = await _edit((current) {
      var left = current;
      for (final token in gone) {
        left = left.withoutToken(token.id);
      }
      return left;
    });
    if (saved == null) return CliResult.failure(_strings.mcpUnreadable);
    return CliResult(
      lines: [
        for (final token in gone) _strings.mcpTokenRevoked(name: token.name),
      ],
      data: <String, Object?>{
        'revoked': [for (final token in gone) token.id],
      },
    );
  }

  static String _day(DateTime moment) =>
      moment.toLocal().toIso8601String().substring(0, 10);
}
