import 'package:verqis_client/app/theme/accent.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const double _bodyTextContrast = 4.5;

List<Color> _surfacesOf(AppColors palette) => [
  palette.background,
  palette.surface,
  palette.surfaceRaised,
  palette.surfaceSunken,
];

void main() {
  group('palette', () {
    for (final (name, palette) in const [
      ('dark', AppColors.dark),
      ('light', AppColors.light),
      ('oled', AppColors.oled),
    ]) {
      test(
        '$name: every text and status role clears 4.5:1 on every surface',
        () {
          final roles = <String, Color>{
            'textPrimary': palette.textPrimary,
            'textSecondary': palette.textSecondary,
            'textMuted': palette.textMuted,
            'danger': palette.danger,
            'warning': palette.warning,
            'success': palette.success,
            'emphasis': palette.emphasis,
            'info': palette.info,
          };
          for (final role in roles.entries) {
            for (final surface in _surfacesOf(palette)) {
              expect(
                contrastRatio(role.value, surface),
                greaterThanOrEqualTo(_bodyTextContrast),
                reason: '$name ${role.key} on $surface',
              );
            }
          }
        },
      );

      test('$name: text on the accent clears 4.5:1', () {
        expect(
          contrastRatio(palette.accent, palette.onAccent),
          greaterThanOrEqualTo(_bodyTextContrast),
        );
      });

      test('$name: the accent reads as text on every surface', () {
        for (final surface in _surfacesOf(palette)) {
          expect(
            contrastRatio(palette.accentText, surface),
            greaterThanOrEqualTo(_bodyTextContrast),
            reason: '$name accentText on $surface',
          );
        }
      });

      test('$name: text clears 4.5:1 on the wash of every tone', () {
        final tones = <String, Color>{
          'danger': palette.danger,
          'warning': palette.warning,
          'success': palette.success,
          'info': palette.info,
          'emphasis': palette.emphasis,
          'accentText': palette.accentText,
        };
        for (final tone in tones.entries) {
          for (final text in [palette.textPrimary, palette.textSecondary]) {
            expect(
              contrastRatio(text, palette.wash(tone.value)),
              greaterThanOrEqualTo(_bodyTextContrast),
              reason: '$name $text on the wash of ${tone.key}',
            );
          }
        }
      });

      test('$name: text clears 4.5:1 on a danger flood', () {
        expect(
          contrastRatio(palette.textPrimary, palette.flood(palette.danger)),
          greaterThanOrEqualTo(_bodyTextContrast),
        );
      });
    }
  });
}
