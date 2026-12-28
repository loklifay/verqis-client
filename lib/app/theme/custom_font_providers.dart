import 'package:flutter/services.dart';
import 'package:meta/meta.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/fonts/font_name.dart';
import '../../data/settings/preference_writes.dart';
import '../../data/storage/chosen_file_store.dart';
import 'theme_providers.dart';
import 'look_preferences.dart';

part 'custom_font_providers.g.dart';

const String customFontKey = 'appearance.customFont';

const AppLogger _logger = AppLogger('fonts');

/// The engine cannot forget a font, so each load takes a family of its own
/// and a font chosen again in the same run is not shadowed by the last.
int _registeredFonts = 0;

@immutable
final class CustomFont {
  const CustomFont({required this.family, required this.name});

  /// What the theme asks for, the file's own [name] may be a bundled family.
  final String family;
  final String name;
}

@Riverpod(keepAlive: true)
ChosenFileStore customFontStore(Ref ref) =>
    const SupportFileStore(interfaceFontFileName);

/// Null for Inter. Awaited before the first frame, so the text does not
/// change face as the app opens.
@Riverpod(keepAlive: true)
class CustomFontController extends _$CustomFontController {
  @override
  Future<CustomFont?> build() async {
    final chosen =
        ref.watch(lookPreferencesProvider).getBool(customFontKey) ?? false;
    if (!chosen) return null;
    final bytes = await ref.watch(customFontStoreProvider).read();
    final font = bytes == null ? null : await _register(bytes);
    if (font == null) {
      _logger.warning('The chosen font is gone; Inter stands in');
    }
    return font;
  }

  Future<Result<void>> use(Uint8List bytes) async {
    final font = await _register(bytes);
    if (font == null) {
      return const Result.failure(FileFailure(FileFailureReason.notAFont));
    }
    if (await ref.read(customFontStoreProvider).write(bytes) case Failure(
      :final failure,
    )) {
      return Result.failure(failure);
    }
    await ref.read(sharedPreferencesProvider).persistBool(customFontKey, true);
    state = AsyncData(font);
    return const Result.success(null);
  }

  Future<void> clear() async {
    state = const AsyncData(null);
    await ref.read(sharedPreferencesProvider).forget(customFontKey);
    await ref.read(customFontStoreProvider).delete();
  }
}

Future<CustomFont?> _register(Uint8List bytes) async {
  final name = fontFamilyOf(bytes);
  if (name == null) return null;
  final family = 'VerqisInterfaceFont${_registeredFonts++}';
  final loader = FontLoader(family)
    ..addFont(Future.value(ByteData.sublistView(bytes)));
  await loader.load();
  return CustomFont(family: family, name: name);
}
