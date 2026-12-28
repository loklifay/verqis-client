import 'dart:async';
import 'dart:convert';

import 'package:meta/meta.dart';

import '../../core/logging/app_logger.dart';
import '../../domain/settings/mcp_access.dart';

const AppLogger _logger = AppLogger('mcp');

/// Served statelessly, with the version in every request's `_meta`.
const List<String> mcpModernVersions = ['2026-07-28'];

/// Served after an `initialize`. The first is answered to a version not named.
const List<String> _legacyVersions = ['2025-11-25', '2025-06-18', '2025-03-26'];

const String _versionKey = 'io.modelcontextprotocol/protocolVersion';
const String _capabilitiesKey = 'io.modelcontextprotocol/clientCapabilities';
const String _serverInfoKey = 'io.modelcontextprotocol/serverInfo';

abstract final class McpErrorCode {
  static const int parse = -32700;
  static const int invalidRequest = -32600;
  static const int unknownMethod = -32601;
  static const int invalidParams = -32602;
  static const int internal = -32603;
  static const int unsupportedVersion = -32022;

  /// Outside the range JSON-RPC and MCP reserve, as the specification asks.
  static const int accessRefused = -31001;
}

@immutable
final class McpToolResult {
  const McpToolResult(this.text, {this.structured, this.isError = false});

  const McpToolResult.error(this.text) : structured = null, isError = true;

  final String text;
  final Object? structured;
  final bool isError;
}

@immutable
final class McpTool {
  const McpTool({
    required this.name,
    required this.title,
    required this.description,
    required this.level,
    required this.run,
    this.properties = const {},
    this.required = const [],
    this.readOnly = false,
    this.destructive = false,
    this.idempotent = false,
  });

  final String name;
  final String title;
  final String description;
  final McpLevel level;
  final Map<String, Object?> properties;
  final List<String> required;
  final bool readOnly;
  final bool destructive;
  final bool idempotent;
  final Future<McpToolResult> Function(Map<String, Object?> arguments) run;

  Map<String, Object?> get definition => <String, Object?>{
    'name': name,
    'title': title,
    'description': description,
    'inputSchema': <String, Object?>{
      'type': 'object',
      'properties': properties,
      if (required.isNotEmpty) 'required': required,
      'additionalProperties': false,
    },
    'annotations': <String, Object?>{
      'title': title,
      'readOnlyHint': readOnly,
      'destructiveHint': destructive,
      'idempotentHint': idempotent,
      'openWorldHint': false,
    },
  };
}

/// Who may call: answered again for every request, so turning access off or
/// revoking a token acts on a client that is already running.
sealed class McpGrant {
  const McpGrant();
}

final class McpGranted extends McpGrant {
  const McpGranted(this.level);

  final McpLevel level;
}

final class McpRefused extends McpGrant {
  const McpRefused(this.reason);

  final String reason;
}

final class McpServer {
  McpServer({
    required this.tools,
    required this.grant,
    required this.version,
    required this.instructions,
  });

  final List<McpTool> tools;
  final Future<McpGrant> Function() grant;
  final String version;
  final String instructions;

  /// The last change asked for. Changes read and write a document whole, so
  /// they take turns. A reading tool waits only for the changes before it.
  Future<void> _changing = Future<void>.value();

  Map<String, Object?> get _serverInfo => <String, Object?>{
    'name': 'verqis',
    'title': 'Verqis',
    'version': version,
  };

  /// One line in, at most one line out. A notification has no answer.
  Future<String?> handleLine(String line) async {
    final Object? message;
    try {
      message = jsonDecode(line);
    } on FormatException {
      return jsonEncode(_error(null, McpErrorCode.parse, 'Parse error'));
    }
    final answer = await handle(message);
    return answer == null ? null : jsonEncode(answer);
  }

  Future<Map<String, Object?>?> handle(Object? message) async {
    if (message is! Map<String, Object?> || message['jsonrpc'] != '2.0') {
      return _error(null, McpErrorCode.invalidRequest, 'Invalid request');
    }
    final id = message['id'];
    final method = message['method'];
    if (method is! String) {
      return id == null
          ? null
          : _error(id, McpErrorCode.invalidRequest, 'Invalid request');
    }
    if (id == null) return null;
    final params = switch (message['params']) {
      final Map<String, Object?> params => params,
      _ => const <String, Object?>{},
    };
    try {
      return await _answer(id, method, params);
    } on Object catch (error, stackTrace) {
      _logger.error('A request was not answered', error, stackTrace);
      return _error(id, McpErrorCode.internal, 'Internal error');
    }
  }

  Future<Map<String, Object?>> _answer(
    Object id,
    String method,
    Map<String, Object?> params,
  ) async {
    if (method == 'initialize') return _result(id, _initialize(params));
    final meta = switch (params['_meta']) {
      final Map<String, Object?> meta => meta,
      _ => const <String, Object?>{},
    };
    final modern = meta.containsKey(_versionKey);
    if (modern) {
      final requested = meta[_versionKey];
      if (!mcpModernVersions.contains(requested)) {
        return _error(
          id,
          McpErrorCode.unsupportedVersion,
          'Unsupported protocol version',
          <String, Object?>{
            'supported': mcpModernVersions,
            'requested': requested,
          },
        );
      }
      if (meta[_capabilitiesKey] is! Map) {
        return _error(
          id,
          McpErrorCode.invalidParams,
          'The request carries no client capabilities',
        );
      }
    } else if (method == 'server/discover') {
      return _error(
        id,
        McpErrorCode.invalidParams,
        'The request names no protocol version',
      );
    }

    Map<String, Object?> done(Map<String, Object?> result) => _result(
      id,
      modern
          ? <String, Object?>{
              'resultType': 'complete',
              ...result,
              '_meta': <String, Object?>{_serverInfoKey: _serverInfo},
            }
          : result,
    );

    switch (method) {
      case 'ping':
        return done(const {});
      case 'server/discover':
        return done(<String, Object?>{
          'supportedVersions': mcpModernVersions,
          'capabilities': _capabilities,
          'instructions': instructions,
        });
      case 'tools/list':
        return switch (await grant()) {
          McpRefused(:final reason) => _error(
            id,
            McpErrorCode.accessRefused,
            reason,
          ),
          McpGranted(level: final granted) => done(<String, Object?>{
            'tools': [
              for (final tool in tools)
                if (granted.grants(tool.level)) tool.definition,
            ],
          }),
        };
      case 'tools/call':
        return _call(id, params, done);
      default:
        return _error(id, McpErrorCode.unknownMethod, 'Method not found');
    }
  }

  Map<String, Object?> get _capabilities => const <String, Object?>{
    'tools': <String, Object?>{'listChanged': false},
  };

  Map<String, Object?> _initialize(Map<String, Object?> params) {
    final asked = params['protocolVersion'];
    return <String, Object?>{
      'protocolVersion': _legacyVersions.contains(asked)
          ? asked
          : _legacyVersions.first,
      'capabilities': _capabilities,
      'serverInfo': _serverInfo,
      'instructions': instructions,
    };
  }

  Future<Map<String, Object?>> _call(
    Object id,
    Map<String, Object?> params,
    Map<String, Object?> Function(Map<String, Object?> result) done,
  ) async {
    final name = params['name'];
    McpTool? tool;
    for (final candidate in tools) {
      if (candidate.name == name) tool = candidate;
    }
    if (tool == null) {
      return _error(id, McpErrorCode.invalidParams, 'Unknown tool: $name');
    }
    final arguments = switch (params['arguments']) {
      null => const <String, Object?>{},
      final Map<String, Object?> arguments => arguments,
      _ => null,
    };
    if (arguments == null) {
      return _error(id, McpErrorCode.invalidParams, 'Arguments are an object');
    }
    // Before the first await, so the turns follow the order the lines came in.
    final before = _changing;
    final change = tool.readOnly ? null : Completer<void>();
    if (change != null) _changing = change.future;
    try {
      return await _granted(id, tool, arguments, done, before);
    } finally {
      change?.complete();
    }
  }

  Future<Map<String, Object?>> _granted(
    Object id,
    McpTool tool,
    Map<String, Object?> arguments,
    Map<String, Object?> Function(Map<String, Object?> result) done,
    Future<void> before,
  ) async {
    final level = await grant();
    switch (level) {
      case McpRefused(:final reason):
        return _error(id, McpErrorCode.accessRefused, reason);
      case McpGranted(level: final granted) when !granted.grants(tool.level):
        return done(
          _resultOf(
            McpToolResult.error(
              'This token grants ${granted.name}; ${tool.name} needs '
              '${tool.level.name}. A token of that level is issued in '
              'Verqis: Settings, Application, MCP.',
            ),
          ),
        );
      case McpGranted():
        break;
    }
    _logger.info('Tool ${tool.name} was called');
    McpToolResult result;
    try {
      await before;
      result = await tool.run(arguments);
    } on Object catch (error, stackTrace) {
      _logger.error('Tool ${tool.name} failed', error, stackTrace);
      result = const McpToolResult.error('The tool failed inside Verqis.');
    }
    return done(_resultOf(result));
  }

  static Map<String, Object?> _resultOf(McpToolResult result) =>
      <String, Object?>{
        'content': [
          <String, Object?>{'type': 'text', 'text': result.text},
        ],
        if (result.structured != null) 'structuredContent': result.structured,
        'isError': result.isError,
      };

  static Map<String, Object?> _result(Object id, Map<String, Object?> result) =>
      <String, Object?>{'jsonrpc': '2.0', 'id': id, 'result': result};

  static Map<String, Object?> _error(
    Object? id,
    int code,
    String message, [
    Object? data,
  ]) => <String, Object?>{
    'jsonrpc': '2.0',
    'id': id,
    'error': <String, Object?>{'code': code, 'message': message, 'data': ?data},
  };
}

/// Answered as each finishes, so a network check does not hold up a ping. Ends
/// with stdin once what was asked is answered.
Future<void> serveMcp(
  McpServer server,
  Stream<List<int>> input,
  StringSink output,
) async {
  final pending = <Future<void>>[];
  await for (final line
      in input.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.trim().isEmpty) continue;
    pending.add(
      server.handleLine(line).then((answer) {
        if (answer != null) output.writeln(answer);
      }),
    );
  }
  await Future.wait(pending);
}
