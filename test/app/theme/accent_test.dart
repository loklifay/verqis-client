import 'package:verqis_client/app/theme/accent.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const List<AppColors> _palettes = [
  AppColors.dark,
  AppColors.light,
  AppColors.oled,
];

void main() {
  group('resolveAccent', () {
    test('neutral matches the accent token of each theme', () {
      expect(
        accentFill(AccentSettings.neutral, AppColors.dark),
        AppColors.dark.accent,
      );
      expect(
        accentFill(AccentSettings.neutral, AppColors.light),
        AppColors.light.accent,
      );
    });

    test('the fill stays apart from the background for every hue', () {
      for (final palette in _palettes) {
        for (var hue = 0.0; hue <= 360; hue += 15) {
          for (final saturation in const [0.0, 0.25, 0.55, 0.8, 1.0]) {
            final resolved = resolveAccent(
              AccentSettings(hue: hue, saturation: saturation),
              palette,
            );
            expect(
              contrastRatio(resolved.fill, palette.background),
              greaterThanOrEqualTo(minimumAccentFillContrast),
              reason: 'fill, hue $hue, saturation $saturation',
            );
            expect(
              contrastRatio(resolved.fill, resolved.onFill),
              greaterThanOrEqualTo(minimumAccentContrast),
              reason: 'onFill, hue $hue, saturation $saturation',
            );
            for (final surface in textSurfacesOf(palette)) {
              expect(
                contrastRatio(resolved.text, surface),
                greaterThanOrEqualTo(minimumAccentContrast),
                reason: 'text on $surface, hue $hue, saturation $saturation',
              );
            }
          }
        }
      }
    });

    test('the light theme keeps a coloured accent light enough to read on', () {
      for (final preset in AccentPreset.values) {
        if (preset.settings.isNeutral) continue;
        final resolved = resolveAccent(preset.settings, AppColors.light);
        expect(
          HSLColor.fromColor(resolved.fill).lightness,
          greaterThan(0.35),
          reason: '${preset.name} is a fill, not an ink',
        );
      }
    });
  });

  group('HSL and HEX', () {
    test('a resolved accent survives the round trip through HEX', () {
      for (final palette in _palettes) {
        for (final settings in const [
          AccentSettings(hue: 210, saturation: 0.55),
          AccentSettings(hue: 30, saturation: 0.8),
          AccentSettings(hue: 330, saturation: 1),
        ]) {
          final hex = formatAccentHex(accentFill(settings, palette));
          final parsed = parseAccentHex(hex, palette);
          expect(parsed, isNotNull);
          expect(parsed?.accent.hue, closeTo(settings.hue, 2));
          expect(parsed?.accent.saturation, closeTo(settings.saturation, 0.03));
          expect(parsed?.lightnessAdjusted, isFalse);
        }
      }
    });

    test('a grey value gives the neutral accent', () {
      final parsed = parseAccentHex('#7A7A7A', AppColors.dark);
      expect(parsed?.accent.saturation, 0);
      expect(parsed?.accent.isNeutral, isTrue);
      expect(
        accentFill(parsed?.accent ?? AccentSettings.neutral, AppColors.dark),
        AppColors.dark.accent,
      );
    });

    test('a value too dark for the dark theme is reported as adjusted', () {
      final parsed = parseAccentHex('#123456', AppColors.dark);
      expect(parsed?.lightnessAdjusted, isTrue);
    });

    test('malformed input is rejected', () {
      for (final input in const [
        '',
        '#12345',
        'zzzzzz',
        '#1234567',
        '12#3456',
        '##123456',
      ]) {
        expect(parseAccentHex(input, AppColors.dark), isNull, reason: input);
      }
    });

    test('the leading hash and the case do not matter', () {
      expect(
        parseAccentHex('4a9eff', AppColors.dark)?.accent.hue,
        closeTo(
          parseAccentHex('#4A9EFF', AppColors.dark)?.accent.hue ?? -1,
          0.001,
        ),
      );
    });
  });
}
