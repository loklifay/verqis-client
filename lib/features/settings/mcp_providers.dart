import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/platform/host_capabilities.dart';
import '../../data/settings/mcp_access_repository.dart';
import '../../data/storage/storage_providers.dart';
import '../../domain/settings/mcp_access.dart';

part 'mcp_providers.g.dart';

const AppLogger _logger = AppLogger('mcp');

/// The server is the console binary, shipped beside the desktop service.
@Riverpod(keepAlive: true)
bool mcpSupported(Ref ref) => hasDesktopService;

@Riverpod(keepAlive: true)
class McpAccessController extends _$McpAccessController {
  @override
  Future<McpAccess> build() async {
    if (!ref.watch(mcpSupportedProvider)) return McpAccess.off;
    try {
      final repository = await ref.watch(mcpAccessRepositoryProvider.future);
      return switch (await repository.load()) {
        Success(:final value) => value,
        Failure(:final failure) => _unreadable(failure),
      };
    } on Object catch (error, stackTrace) {
      _logger.warning('The MCP store would not open', error, stackTrace);
      return McpAccess.off;
    }
  }

  /// «Off», as access is what opens.
  McpAccess _unreadable(AppFailure failure) {
    _logger.failure('The MCP document is unreadable', failure);
    return McpAccess.off;
  }

  Future<Result<void>> setEnabled({required bool enabled}) =>
      _save((access) => access.copyWith(enabled: enabled));

  Future<Result<void>> revoke(String id) =>
      _save((access) => access.withoutToken(id));

  /// The secret, shown once, or null when it could not be kept.
  Future<String?> issue({required String name, required McpLevel level}) async {
    final issued = issueMcpToken(
      McpAccess.off,
      name: name,
      level: level,
      now: DateTime.now(),
    );
    final token = issued.access.tokens.single;
    final saved = await _save((access) => access.withToken(token));
    return saved is Success ? issued.secret : null;
  }

  /// On the document as stored, not as this state last read it: the console
  /// binary marks tokens used in the same document.
  Future<Result<void>> _save(
    McpAccess Function(McpAccess access) change,
  ) async {
    final repository = await ref.read(mcpAccessRepositoryProvider.future);
    switch (await repository.update(change)) {
      case Failure(:final failure):
        _logger.failure('The MCP document was not written', failure);
        return Result.failure(failure);
      case Success(:final value):
        state = AsyncData(value);
        return const Result.success(null);
    }
  }
}
