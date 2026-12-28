import 'package:verqis_client/data/desktop/renderer_choice.dart';

/// The renderer choice without the registry. [refuses] makes every write fail.
final class InMemoryRendererChoice implements RendererChoice {
  @override
  bool legacy = false;

  bool refuses = false;

  @override
  bool setLegacy({required bool legacy}) {
    if (refuses) return false;
    this.legacy = legacy;
    return true;
  }
}
