import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/cli/mcp/mcp_server.dart';
import 'package:verqis_client/domain/settings/mcp_access.dart';

const Map<String, Object?> _modern = {
  'io.modelcontextprotocol/protocolVersion': '2026-07-28',
  'io.modelcontextprotocol/clientCapabilities': <String, Object?>{},
};

Map<String, Object?> _request(
  String method, {
  Map<String, Object?> params = const {},
  Object id = 1,
}) => <String, Object?>{
  'jsonrpc': '2.0',
  'id': id,
  'method': method,
  'params': params,
};

McpTool _tool(String name, McpLevel level, {Completer<void>? gate}) => McpTool(
  name: name,
  title: name,
  description: name,
  level: level,
  run: (arguments) async {
    await gate?.future;
    return McpToolResult('$name done', structured: arguments);
  },
);

void main() {
  late McpGrant granted;

  McpServer server({List<McpTool>? tools}) => McpServer(
    tools:
        tools ??
        [
          _tool('get_status', McpLevel.read),
          _tool('connect', McpLevel.control),
          _tool('set_setting', McpLevel.settings),
        ],
    grant: () async => granted,
    version: '2026.10.23',
    instructions: 'Verqis',
  );

  setUp(() => granted = const McpGranted(McpLevel.control));

  Map<String, Object?> resultOf(Map<String, Object?>? answer) =>
      answer!['result']! as Map<String, Object?>;

  Map<String, Object?> errorOf(Map<String, Object?>? answer) =>
      answer!['error']! as Map<String, Object?>;

  group('a client of the initialize era', () {
    test('is answered in the version it named', () async {
      final answer = await server().handle(
        _request('initialize', params: {'protocolVersion': '2025-06-18'}),
      );

      expect(resultOf(answer)['protocolVersion'], '2025-06-18');
      expect(resultOf(answer)['serverInfo'], containsPair('name', 'verqis'));
      expect(resultOf(answer), isNot(contains('resultType')));
    });

    test('naming a version unknown here gets the latest of its era', () async {
      final answer = await server().handle(
        _request('initialize', params: {'protocolVersion': '2024-11-05'}),
      );

      expect(resultOf(answer)['protocolVersion'], '2025-11-25');
    });

    test('lists tools without request metadata', () async {
      final answer = await server().handle(_request('tools/list'));

      expect(
        [for (final tool in resultOf(answer)['tools']! as List) tool['name']],
        ['get_status', 'connect'],
      );
    });
  });

  group('a client of the per-request era', () {
    test('discovers the server', () async {
      final answer = await server().handle(
        _request('server/discover', params: {'_meta': _modern}),
      );

      final result = resultOf(answer);
      expect(result['resultType'], 'complete');
      expect(result['supportedVersions'], mcpModernVersions);
      expect(result['_meta'], contains('io.modelcontextprotocol/serverInfo'));
    });

    test('is told which versions there are when it names another', () async {
      final answer = await server().handle(
        _request(
          'tools/list',
          params: {
            '_meta': {
              ..._modern,
              'io.modelcontextprotocol/protocolVersion': '1900-01-01',
            },
          },
        ),
      );

      final error = errorOf(answer);
      expect(error['code'], McpErrorCode.unsupportedVersion);
      expect(error['data'], containsPair('supported', mcpModernVersions));
    });

    test('is refused a request without its capabilities', () async {
      final answer = await server().handle(
        _request(
          'tools/list',
          params: {
            '_meta': {'io.modelcontextprotocol/protocolVersion': '2026-07-28'},
          },
        ),
      );

      expect(errorOf(answer)['code'], McpErrorCode.invalidParams);
    });

    test('gets results that say they are complete', () async {
      final answer = await server().handle(
        _request(
          'tools/call',
          params: {
            'name': 'get_status',
            'arguments': {'verbose': true},
            '_meta': _modern,
          },
        ),
      );

      final result = resultOf(answer);
      expect(result['resultType'], 'complete');
      expect(result['isError'], isFalse);
      expect(result['structuredContent'], {'verbose': true});
      expect(result['content'], [
        {'type': 'text', 'text': 'get_status done'},
      ]);
    });
  });

  group('access', () {
    test('turned off refuses the list and every call', () async {
      granted = const McpRefused('MCP is off in Verqis');

      final listed = await server().handle(_request('tools/list'));
      final called = await server().handle(
        _request('tools/call', params: {'name': 'get_status'}),
      );

      expect(errorOf(listed)['code'], McpErrorCode.accessRefused);
      expect(errorOf(listed)['message'], 'MCP is off in Verqis');
      expect(errorOf(called)['code'], McpErrorCode.accessRefused);
    });

    test('names the level a tool needs instead of running it', () async {
      final answer = await server().handle(
        _request('tools/call', params: {'name': 'set_setting'}),
      );

      final result = resultOf(answer);
      expect(result['isError'], isTrue);
      expect(jsonEncode(result['content']), contains('needs settings'));
    });

    test('an unknown tool is an error of the request', () async {
      final answer = await server().handle(
        _request('tools/call', params: {'name': 'format_disk'}),
      );

      expect(errorOf(answer)['code'], McpErrorCode.invalidParams);
    });
  });

  group('the wire', () {
    test('a notification is not answered', () async {
      expect(
        await server().handle(<String, Object?>{
          'jsonrpc': '2.0',
          'method': 'notifications/initialized',
        }),
        isNull,
      );
    });

    test('a line that is not JSON is a parse error', () async {
      final answer = await server().handleLine('{not json');

      expect(
        (jsonDecode(answer!) as Map<String, Object?>)['error'],
        containsPair('code', McpErrorCode.parse),
      );
    });

    test('a slow tool does not hold up the answers behind it', () async {
      final gate = Completer<void>();
      final input = StreamController<List<int>>();
      final output = StringBuffer();
      final served = serveMcp(
        server(tools: [_tool('run_network_check', McpLevel.read, gate: gate)]),
        input.stream,
        output,
      );

      input
        ..add(
          utf8.encode(
            '${jsonEncode(_request('tools/call', params: {'name': 'run_network_check'}))}\n',
          ),
        )
        ..add(utf8.encode('${jsonEncode(_request('ping', id: 2))}\n'));
      await pumpEventQueue();
      expect(output.toString(), contains('"id":2'));
      expect(output.toString(), isNot(contains('"id":1')));

      gate.complete();
      await input.close();
      await served;
      expect(output.toString(), contains('"id":1'));
    });
  });
}
