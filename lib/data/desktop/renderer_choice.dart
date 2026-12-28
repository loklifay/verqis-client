import 'package:win32_registry/win32_registry.dart';

import '../../core/logging/app_logger.dart';
import 'registry.dart';

const AppLogger _logger = AppLogger('desktop');

/// Skia instead of Impeller for one launch, the native runner reads the same
/// spelling.
const String legacyRendererArgument = '--legacy-renderer';

/// Kept in the registry because the runner reads it before any Dart runs.
abstract interface class RendererChoice {
  bool get legacy;

  /// Whether the choice was stored.
  bool setLegacy({required bool legacy});
}

final class RegistryRendererChoice implements RendererChoice {
  const RegistryRendererChoice();

  static const String _keyPath = r'Software\Verqis\Client';
  static const String _valueName = 'LegacyRenderer';

  @override
  bool get legacy {
    final stored = readRegistry(
      CURRENT_USER,
      _keyPath,
      (key) => key.getInt(_valueName),
      onFailure: (error) =>
          _logger.debug('No renderer choice stored: ${error.message}'),
    );
    return (stored ?? 0) != 0;
  }

  @override
  bool setLegacy({required bool legacy}) {
    if (legacy == this.legacy) return true;
    return writeRegistry(
      CURRENT_USER,
      _keyPath,
      (key) {
        if (legacy) {
          key.setValue(_valueName, const RegistryValue.dword(1));
        } else {
          key.removeValue(_valueName);
        }
      },
      onFailure: (error, stackTrace) => _logger.warning(
        'Could not change the renderer choice',
        error,
        stackTrace,
      ),
    );
  }
}
