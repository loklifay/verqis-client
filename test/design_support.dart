// Shared by the design sheets under test/ that `flutter test` does not
// collect: the real fonts, which the test binding replaces with squares.
import 'dart:io';

import 'package:flutter/services.dart';

/// `--dart-define=DESIGN_THEME=light` draws the light palette, `glass` and
/// `glass-light` the Glass themes.
const String designTheme = String.fromEnvironment(
  'DESIGN_THEME',
  defaultValue: 'dark',
);

Future<void> loadDesignFonts() async {
  const fonts = <String, String>{
    'Inter': 'assets/fonts/InterVariable.ttf',
    'JetBrains Mono': 'assets/fonts/JetBrainsMono-Regular.ttf',
    'Lucide': 'assets/fonts/Lucide.ttf',
  };
  for (final MapEntry(key: family, value: path) in fonts.entries) {
    final bytes = File(path).readAsBytesSync();
    await (FontLoader(
      family,
    )..addFont(Future<ByteData>.value(ByteData.view(bytes.buffer)))).load();
  }
}
