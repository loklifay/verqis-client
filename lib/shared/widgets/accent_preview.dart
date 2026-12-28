import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/accent.dart';
import '../../app/theme/theme_providers.dart';

/// For a widget whose drag previews the accent: worn at every move and stored
/// once, as the gesture ends or the widget goes in the middle of it.
mixin AccentPreview<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  /// Held for [dispose], which may not read a provider.
  SlotAccentController? _previewed;

  void previewAccent(SlotAccentController slot, AccentSettings accent) {
    _previewed = slot;
    slot.preview(accent);
  }

  void keepAccent() {
    final previewed = _previewed;
    _previewed = null;
    if (previewed != null) unawaited(previewed.keep());
  }

  @override
  void dispose() {
    keepAccent();
    super.dispose();
  }
}
