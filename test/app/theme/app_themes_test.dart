import 'dart:convert';

import 'package:verqis_client/app/theme/accent.dart';
import 'package:verqis_client/app/theme/app_themes.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/domain/settings/glass_look.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const accent = AccentSettings(hue: 210, saturation: 0.55);

  CustomTheme own(AppColors colors, {String id = 'custom:a'}) =>
      CustomTheme(id: id, name: 'Sea', colors: colors);

  group('a built-in palette', () {
    test('carries the accent as a fill, an ink and what is written on it', () {
      final palette = builtInPalette(BuiltInTheme.light, accent);
      final resolved = resolveAccent(accent, AppColors.light);

      expect(palette.accent, resolved.fill);
      expect(palette.accentText, resolved.text);
      expect(palette.onAccent, resolved.onFill);
    });
  });

  group('resolveSlotPalette', () {
    test('a custom theme is worn as stored, accent and all', () {
      final colors = AppColors.dark.copyWith(accent: const Color(0xFF123456));

      expect(
        resolveSlotPalette(
          slot: Brightness.dark,
          chosen: 'custom:a',
          custom: [own(colors)],
          accent: accent,
        ).accent,
        const Color(0xFF123456),
      );
    });

    test('black is a theme of the dark slot', () {
      expect(
        resolveSlotPalette(
          slot: Brightness.dark,
          chosen: BuiltInTheme.black.name,
          custom: const [],
          accent: AccentSettings.neutral,
        ).background,
        AppColors.oled.background,
      );
    });

    test('a theme of the other brightness or a gone one falls back', () {
      for (final chosen in [
        'custom:a',
        'custom:gone',
        BuiltInTheme.dark.name,
      ]) {
        expect(
          resolveSlotPalette(
            slot: Brightness.light,
            chosen: chosen,
            custom: [own(AppColors.dark)],
            accent: AccentSettings.neutral,
          ).background,
          AppColors.light.background,
          reason: chosen,
        );
      }
    });
  });

  group('resolveSlotGlass', () {
    test('a glass built-in wears the shared glass, a solid one none', () {
      const shared = GlassLook(recipe: GlassRecipe.dense);

      expect(
        resolveSlotGlass(
          slot: Brightness.dark,
          chosen: BuiltInTheme.glassBlack.name,
          custom: const [],
          shared: shared,
        ),
        shared,
      );
      expect(
        resolveSlotGlass(
          slot: Brightness.dark,
          chosen: BuiltInTheme.black.name,
          custom: const [],
          shared: shared,
        ),
        isNull,
      );
    });

    test('a custom theme wears its own glass, not the shared one', () {
      const glass = GlassLook(recipe: GlassRecipe.liquid);

      expect(
        resolveSlotGlass(
          slot: Brightness.dark,
          chosen: 'custom:a',
          custom: [own(AppColors.dark).withGlass(glass)],
          shared: const GlassLook(),
        ),
        glass,
      );
    });

    test('the glass themes stand on the black and the light palettes', () {
      expect(BuiltInTheme.glassBlack.palette, AppColors.oled);
      expect(BuiltInTheme.glassBlack.brightness, Brightness.dark);
      expect(BuiltInTheme.glassLight.brightness, Brightness.light);
    });
  });

  group('ThemeRole', () {
    test('a new background brings the scrim of its brightness', () {
      final lightened = ThemeRole.background.apply(
        AppColors.dark,
        const Color(0xFFFFFFFF),
      );

      expect(lightened.scrim, AppColors.light.scrim);
      expect(lightened.isDark, isFalse);
    });

    test('text too close to the background is not readable', () {
      final faint = ThemeRole.textMuted.apply(
        AppColors.dark,
        const Color(0xFF1A1A1F),
      );

      expect(ThemeRole.textMuted.readableIn(faint), isFalse);
      expect(ThemeRole.textMuted.readableIn(AppColors.dark), isTrue);
      expect(ThemeRole.surface.readableIn(faint), isTrue);
    });

    test('text readable on the page but not on a card names the card', () {
      final onCards = ThemeRole.surfaceRaised.apply(
        AppColors.dark,
        AppColors.dark.textSecondary,
      );

      expect(ThemeRole.textSecondary.readableIn(onCards), isFalse);
      expect(
        ThemeRole.textSecondary.weakestIn(onCards)?.against,
        ThemeRole.surfaceRaised,
      );
    });

    test('a surface that swallows the text is named by the pair it breaks', () {
      final swallowed = ThemeRole.surface.apply(
        AppColors.dark,
        AppColors.dark.textSecondary,
      );

      expect(ThemeRole.surface.readableIn(swallowed), isTrue);
      expect(
        ThemeRole.surface.weakestAffectedIn(swallowed)?.against,
        ThemeRole.surface,
      );
      expect(ThemeRole.surface.weakestAffectedIn(AppColors.dark), isNull);
    });

    test('a text colour is asked only about the pairs it takes part in', () {
      final faint = ThemeRole.textMuted.apply(
        AppColors.dark,
        const Color(0xFF1A1A1F),
      );

      expect(ThemeRole.textMuted.weakestAffectedIn(faint), isNotNull);
      expect(ThemeRole.textPrimary.weakestAffectedIn(faint), isNull);
    });
  });

  group('the theme file', () {
    test('comes back as it was written', () {
      final theme = own(
        AppColors.light.copyWith(accent: const Color(0xFF0A7D4F)),
      );

      final back = decodeThemeFile(encodeThemeFile(theme), id: 'custom:b');

      expect(back, own(theme.colors, id: 'custom:b'));
    });

    test('keeps its glass, tuning and edges included', () {
      final theme = own(AppColors.oled).withGlass(
        const GlassLook(
          recipe: GlassRecipe.acrylic,
          edges: {GlassPart.homeList, GlassPart.toasts},
          blur: 12,
          tint: 0.5,
          grain: 0.02,
        ),
      );

      final back = decodeThemeFile(encodeThemeFile(theme), id: 'custom:a');

      expect(back?.glass, theme.glass);
    });

    test('edges as one flag, as version 2 wrote them, are all or none', () {
      GlassLook? glassOf(Object edges) => decodeThemeFile(
        jsonEncode({
          'format': 'verqis-theme',
          'colors': {'background': '#000000'},
          'glass': {'recipe': 'clear', 'edges': edges},
        }),
        id: 'custom:d',
      )?.glass;

      expect(glassOf(false)?.edges, isEmpty);
      expect(glassOf(true)?.edges, GlassLook.allParts);
    });

    test('glass numbers out of range are pulled in', () {
      final back = decodeThemeFile(
        jsonEncode({
          'format': 'verqis-theme',
          'colors': {'background': '#000000'},
          'glass': {'recipe': 'unknown', 'blur': 500, 'tint': 0, 'grain': -1},
        }),
        id: 'custom:c',
      );

      expect(
        back?.glass,
        const GlassLook(
          blur: GlassLook.maxBlur,
          tint: GlassLook.minTint,
          grain: 0,
        ),
      );
    });

    test('takes a missing role from the built-in of its background', () {
      final back = decodeThemeFile(
        jsonEncode({
          'format': 'verqis-theme',
          'version': 7,
          'name': 'Paper',
          'unknown': true,
          'colors': {
            'background': '#FFFDF5',
            'accent': '336699',
            'glow': '#FFF',
          },
        }),
        id: 'custom:c',
      );

      expect(back?.brightness, Brightness.light);
      expect(back?.colors.accent, const Color(0xFF336699));
      expect(back?.colors.textPrimary, AppColors.light.textPrimary);
    });

    test('anything else is not a theme', () {
      for (final text in [
        'vpn://AAAA',
        '{"format": "amnezia", "colors": {"background": "#000000"}}',
        '{"format": "verqis-theme", "colors": {"background": "black"}}',
        '[]',
      ]) {
        expect(decodeThemeFile(text, id: 'custom:d'), isNull, reason: text);
      }
    });

    test('a long name is cut to the limit', () {
      final back = decodeThemeFile(
        jsonEncode({
          'format': 'verqis-theme',
          'name': 'x' * 100,
          'colors': {'background': '#000000'},
        }),
        id: 'custom:e',
      );

      expect(back?.name.length, CustomTheme.nameLimit);
    });
  });

  group('freeThemeName', () {
    test('a free name is kept and a taken one is numbered from 2', () {
      expect(freeThemeName(const ['Sea'], 'Reef'), 'Reef');
      expect(freeThemeName(const ['Sea'], 'Sea'), 'Sea 2');
      expect(freeThemeName(const ['Sea', 'Sea 2'], 'Sea'), 'Sea 3');
    });

    test('a long name leaves room for the number within the limit', () {
      final long = 'x' * CustomTheme.nameLimit;
      final first = freeThemeName([long], long);
      final second = freeThemeName([long, first], long);

      expect(first.characters.length, CustomTheme.nameLimit);
      expect(second.characters.length, CustomTheme.nameLimit);
      expect({long, first, second}, hasLength(3));
    });

    test('an emoji is cut whole, never in the middle', () {
      final base = '\u{1F30A}' * 45;
      final name = freeThemeName([base.characters.take(40).toString()], base);

      expect(name, '${'\u{1F30A}' * 38} 2');
    });
  });
}
