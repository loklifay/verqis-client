import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/mcp/mcp_tools.dart';
import 'package:verqis_client/domain/commands/app_command.dart';

import '../../cli/cli_fixture.dart';

const String _fixture = 'android/app/src/test/resources/external_commands.json';

/// One command a line, so the Kotlin test reads it without a JSON parser.
String _encoded() {
  final lines = [
    for (final kind in CommandKind.values)
      '    {"word": "${kind.word}", "entrances": '
          '[${[for (final entrance in kind.entrances) '"${entrance.name}"'].join(', ')}]}',
  ];
  return '{\n  "commands": [\n${lines.join(',\n')}\n  ]\n}\n';
}

void main() {
  group('the commands from outside', () {
    test('are the ones the Android plugin is checked against', () {
      final written = File(_fixture)
          .readAsStringSync()
          .replaceAll('\r\n', '\n');

      expect(
        written,
        _encoded(),
        reason: 'write the expected text into $_fixture',
      );
    });

    test('take one word each, a link takes every one of them', () {
      final words = {for (final kind in CommandKind.values) kind.word};

      expect(words, hasLength(CommandKind.values.length));
      for (final kind in CommandKind.values) {
        expect(kind.entrances, contains(CommandEntrance.link));
        expect(CommandKind.of(kind.word), kind);
      }
    });

    test('are MCP tools by the same word and the same danger', () {
      final fixture = CliFixture();
      addTearDown(fixture.close);
      final tools = {
        for (final tool in mcpTools(fixture.commands())) tool.name: tool,
      };

      for (final kind in CommandKind.values) {
        final tool = tools[kind.word];
        if (!kind.entrances.contains(CommandEntrance.mcp)) {
          expect(tool, isNull, reason: kind.word);
          continue;
        }
        expect(tool, isNotNull, reason: kind.word);
        expect(tool?.destructive, kind.lowersProtection, reason: kind.word);
      }
    });

    test('are console commands by the same word', () {
      final fixture = CliFixture();
      addTearDown(fixture.close);
      final help = fixture.commands().help().lines.join('\n');

      for (final kind in CommandKind.values) {
        if (!kind.entrances.contains(CommandEntrance.console)) continue;
        expect(help, contains(RegExp('\\b${kind.word}\\b')), reason: kind.word);
      }
    });
  });
}
