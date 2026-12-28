import 'package:verqis_client/app/theme/accent.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/wallpaper_contrast.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const pictures = [Color(0xFFFFFFFF), Color(0xFF000000)];

  double worstRatio(AppColors colors, Color text, int fade, double backing) {
    var worst = double.infinity;
    for (final picture in pictures) {
      final faded = Color.alphaBlend(
        colors.background.withValues(alpha: fade / 100),
        picture,
      );
      final shown = Color.alphaBlend(
        colors.background.withValues(alpha: backing),
        faded,
      );
      final ratio = contrastRatio(text, shown);
      if (ratio < worst) worst = ratio;
    }
    return worst;
  }

  test('the status colour on the black theme over a white picture is lost', () {
    expect(
      worstRatio(AppColors.oled, AppColors.oled.textSecondary, 40, 0),
      lessThan(1.5),
    );
  });

  test('every text of every palette reads at the 4.5 over any picture', () {
    for (final colors in [AppColors.dark, AppColors.oled, AppColors.light]) {
      final texts = [
        colors.textPrimary,
        colors.textSecondary,
        colors.textMuted,
        colors.accentText,
        colors.danger,
      ];
      for (final text in texts) {
        for (final fade in const [40, 70, 90, 100]) {
          final opacity = wallpaperBackingOpacity(
            background: colors.background,
            text: text,
            fadePercent: fade,
          );
          final reason = '$text on ${colors.background} at $fade';
          expect(opacity, inInclusiveRange(0, 1), reason: reason);
          // Text that falls short of the background itself cannot be saved.
          if (contrastRatio(text, colors.background) < 4.5) continue;
          expect(
            worstRatio(colors, text, fade, opacity),
            greaterThanOrEqualTo(4.5),
            reason: reason,
          );
        }
      }
    }
  });

  test('a stronger fade needs a lighter plate', () {
    double at(int fade) => wallpaperBackingOpacity(
      background: AppColors.oled.background,
      text: AppColors.oled.textSecondary,
      fadePercent: fade,
    );

    expect(at(40), greaterThan(at(70)));
    expect(at(70), greaterThanOrEqualTo(at(90)));
  });

  test('text that reads on the faded picture alone needs no plate', () {
    expect(
      wallpaperBackingOpacity(
        background: AppColors.oled.background,
        text: AppColors.oled.textPrimary,
        fadePercent: 100,
      ),
      0,
    );
  });
}
