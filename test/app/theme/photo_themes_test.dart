import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/accent.dart';
import 'package:verqis_client/app/theme/app_themes.dart';
import 'package:verqis_client/app/theme/photo_themes.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';

void main() {
  group('photoThemes', () {
    test('the themes it starts from read everywhere', () {
      expect(readsEverywhere(AppColors.light), isTrue);
      expect(readsEverywhere(AppColors.dark), isTrue);
    });

    test('every role reads for any hue, saturation and lightness', () {
      for (var hue = 0.0; hue < 360; hue += 10) {
        for (final saturation in const [0.0, 0.05, 0.1, 0.3, 0.6, 0.85, 1.0]) {
          for (final lightness in const [0.0, 0.1, 0.3, 0.5, 0.7, 0.9, 1.0]) {
            final sample = HSLColor.fromAHSL(
              1,
              hue,
              saturation,
              lightness,
            ).toColor();
            final pair = photoThemes(sample);
            for (final colors in [pair.light, pair.dark]) {
              for (final role in ThemeRole.values) {
                final rule = role.contrast;
                final weakest = role.weakestIn(colors);
                if (rule == null || weakest == null) continue;
                expect(
                  weakest.ratio,
                  greaterThanOrEqualTo(rule.minimum),
                  reason:
                      '$role on ${weakest.against}, hue $hue, '
                      'saturation $saturation, lightness $lightness',
                );
              }
            }
          }
        }
      }
    });

    test('the pair keeps its brightness whatever the spot', () {
      for (final sample in const [
        Color(0xFF000000),
        Color(0xFFFFFFFF),
        Color(0xFF1E88E5),
        Color(0xFFFFEB3B),
      ]) {
        final pair = photoThemes(sample);
        expect(pair.light.isDark, isFalse);
        expect(pair.dark.isDark, isTrue);
      }
    });

    test('a grey spot gives the neutral pair', () {
      for (final grey in const [
        Color(0xFF000000),
        Color(0xFF808080),
        Color(0xFFFFFFFF),
        Color(0xFF7F8081),
      ]) {
        final pair = photoThemes(grey);
        expect(pair.light, AppColors.light);
        expect(pair.dark, AppColors.dark);
      }
    });

    test('a near-black, a near-white and a noisy grey stay neutral', () {
      for (final grey in const [
        Color.fromARGB(255, 3, 0, 0),
        Color.fromARGB(255, 255, 252, 252),
        Color.fromARGB(255, 128, 124, 126),
        Color.fromARGB(255, 0, 2, 0),
      ]) {
        final pair = photoThemes(grey);
        expect(pair.light, AppColors.light, reason: '$grey');
        expect(pair.dark, AppColors.dark, reason: '$grey');
      }
    });

    test('a dark navy and a pastel stay coloured', () {
      for (final colour in const [
        Color.fromARGB(255, 10, 20, 60),
        Color.fromARGB(255, 250, 220, 230),
        Color.fromARGB(255, 220, 235, 255),
      ]) {
        final pair = photoThemes(colour);
        expect(pair.light, isNot(AppColors.light), reason: '$colour');
        expect(pair.dark, isNot(AppColors.dark), reason: '$colour');
      }
    });

    test('a sea blue becomes the accent and leans the surfaces to blue', () {
      const sea = Color(0xFF2A7FB8);
      final pair = photoThemes(sea);
      final spot = HSLColor.fromColor(sea);

      for (final colors in [pair.light, pair.dark]) {
        final accent = HSLColor.fromColor(colors.accent);
        expect((accent.hue - spot.hue).abs(), lessThan(4));
        final surface = colors.surface;
        expect(surface.b, greaterThan(surface.r));
      }
      expect(
        resolveAccent(
          AccentSettings(hue: spot.hue, saturation: spot.saturation),
          pair.dark,
        ).fill,
        pair.dark.accent,
      );
    });
  });
}
