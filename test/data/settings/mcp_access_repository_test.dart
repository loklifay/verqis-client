import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/settings/mcp_access_repository.dart';
import 'package:verqis_client/domain/settings/mcp_access.dart';

import '../storage/in_memory_secure_store.dart';

final DateTime _now = DateTime.utc(2026, 10, 23, 12);

void main() {
  group('an MCP token', () {
    test('is found by its secret and by nothing else', () {
      final issued = issueMcpToken(
        McpAccess.off,
        name: 'Claude Code',
        level: McpLevel.control,
        now: _now,
      );

      final token = mcpTokenFor(issued.access, issued.secret);
      expect(token?.name, 'Claude Code');
      expect(token?.level, McpLevel.control);
      expect(mcpTokenFor(issued.access, '${issued.secret}x'), isNull);
      expect(mcpTokenFor(issued.access, null), isNull);
      expect(mcpTokenFor(issued.access, ''), isNull);
    });

    test('keeps a digest of the secret, never the secret', () {
      final issued = issueMcpToken(
        McpAccess.off,
        name: 'Codex',
        level: McpLevel.read,
        now: _now,
      );

      final stored = encodeMcpAccess(issued.access).toString();
      expect(stored, isNot(contains(issued.secret)));
      expect(stored, contains(mcpDigestOf(issued.secret)));
    });

    test('stops answering once revoked', () {
      final issued = issueMcpToken(
        McpAccess.off,
        name: 'Codex',
        level: McpLevel.read,
        now: _now,
      );
      final id = issued.access.tokens.single.id;

      expect(
        mcpTokenFor(issued.access.withoutToken(id), issued.secret),
        isNull,
      );
    });
  });

  test('each level grants the ones before it', () {
    expect(McpLevel.settings.grants(McpLevel.control), isTrue);
    expect(McpLevel.control.grants(McpLevel.read), isTrue);
    expect(McpLevel.control.grants(McpLevel.settings), isFalse);
    expect(McpLevel.read.grants(McpLevel.control), isFalse);
  });

  group('the MCP document', () {
    test('survives a round trip', () {
      final access = issueMcpToken(
        const McpAccess(enabled: true),
        name: 'Claude Code',
        level: McpLevel.settings,
        now: _now,
      ).access;
      final used = access.withTokenUsed(access.tokens.single.id, _now);

      final decoded = decodeMcpAccess(encodeMcpAccess(used));
      final token = decoded.tokens.single;
      expect(decoded.enabled, isTrue);
      expect(token.level, McpLevel.settings);
      expect(token.createdAt, _now);
      expect(token.lastUsedAt, _now);
    });

    test('is off when empty and drops a token of no known level', () {
      expect(decodeMcpAccess(const {}).enabled, isFalse);
      expect(
        decodeMcpAccess(const {
          'enabled': true,
          'tokens': [
            {
              'id': 'a',
              'name': 'x',
              'level': 'root',
              'digest': 'ff',
              'createdAt': '2026-10-23T12:00:00.000Z',
            },
          ],
        }).tokens,
        isEmpty,
      );
    });

    test('is kept in its own document', () async {
      final store = InMemorySecureStore();

      await McpAccessRepository(store).save(const McpAccess(enabled: true));
      final loaded = await McpAccessRepository(store).load();

      expect((loaded as Success<McpAccess>).value.enabled, isTrue);
    });
  });
}
