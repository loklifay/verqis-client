import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/l10n/cli_strings.g.dart';
import 'package:verqis_client/cli/mcp/mcp_commands.dart';
import 'package:verqis_client/cli/result.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/settings/mcp_access_repository.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/domain/settings/mcp_access.dart';

import '../cli_fixture.dart';

void main() {
  final english = CliStrings.of('en');

  late CliFixture fixture;
  late McpCommands mcp;

  setUp(() {
    fixture = CliFixture();
    mcp = McpCommands(
      fixture.commands(),
      now: () => DateTime.utc(2026, 10, 23, 12),
    );
  });

  tearDown(() => fixture.close());

  Future<McpAccess> stored() async =>
      switch (await fixture.workspace.mcp.load()) {
        Success(:final value) => value,
        Failure(:final failure) => throw failure,
      };

  group('verqis mcp token add', () {
    test('issues a token of the level named and shows it once', () async {
      final result = await mcp.run(const [
        'token',
        'add',
        'Claude',
        'Code',
        '--level',
        'control',
      ]);

      expect(result.code, CliExit.ok);
      final secret = result.data['token']! as String;
      final token = (await stored()).tokens.single;
      expect(token.name, 'Claude Code');
      expect(token.level, McpLevel.control);
      expect(mcpTokenFor(await stored(), secret)?.id, token.id);
      expect(result.lines, contains(secret));
      expect(result.lines.join('\n'), contains('$mcpTokenVariable=$secret'));
    });

    test('is the least of the levels unless another is named', () async {
      await mcp.run(const ['token', 'add', 'Codex']);

      expect((await stored()).tokens.single.level, McpLevel.read);
    });

    test('says that access is off while it is', () async {
      final result = await mcp.run(const ['token', 'add', 'Codex']);

      expect(result.lines, contains(english.mcpAccessOffHint));
    });

    test('refuses a level that is none and a token without a name', () async {
      final level = await mcp.run(const [
        'token',
        'add',
        'Codex',
        '--level',
        'root',
      ]);
      final unnamed = await mcp.run(const ['token', 'add']);

      expect(level.code, CliExit.usage);
      expect(unnamed.code, CliExit.usage);
      expect((await stored()).tokens, isEmpty);
    });

    test('prints no secret under streamer mode', () async {
      fixture.workspace.preferences.update(
        (entries) => entries[privacyEnabledKey] = true,
      );

      final result = await mcp.run(const ['token', 'add', 'Codex']);

      expect(result.code, CliExit.failed);
      expect(result.lines, [english.mcpTokenHidden]);
      expect((await stored()).tokens, isEmpty);
    });
  });

  test('verqis mcp on and off switch access', () async {
    await mcp.run(const ['on']);
    expect((await stored()).enabled, isTrue);

    await mcp.run(const ['off']);
    expect((await stored()).enabled, isFalse);
  });

  test('verqis mcp token revoke takes a name or an id', () async {
    await mcp.run(const ['token', 'add', 'Codex']);
    await mcp.run(const ['token', 'add', 'Claude']);
    final claude = (await stored()).tokens.last.id;

    await mcp.run(const ['token', 'revoke', 'Codex']);
    await mcp.run(['token', 'revoke', claude]);
    final missing = await mcp.run(const ['token', 'revoke', 'Cursor']);

    expect((await stored()).tokens, isEmpty);
    expect(missing.code, CliExit.notFound);
  });

  test('verqis mcp token list names tokens without their secrets', () async {
    final issued = await mcp.run(const ['token', 'add', 'Codex']);

    final listed = await mcp.run(const ['token', 'list']);

    expect(listed.lines.join('\n'), contains('Codex'));
    expect(listed.lines.join('\n'), contains(english.mcpTokenNeverUsed));
    expect(
      listed.lines.join('\n'),
      isNot(contains(issued.data['token']! as String)),
    );
  });

  test('anything else is told how to use it', () async {
    final result = await mcp.run(const ['token', 'burn']);

    expect(result.code, CliExit.usage);
    expect(result.lines, [english.mcpUsage]);
  });
}
