import 'package:material_ui/material_ui.dart';

import '../../domain/settings/field_style.dart';
import '../../domain/settings/glass_look.dart';
import '../../domain/settings/modal_look.dart';
import '../../domain/settings/switch_style.dart';
import 'tokens/tokens.dart';

/// A [glass] lays the surfaces over what lies behind them instead of hiding it.
ThemeData buildAppTheme({
  required AppColors palette,
  String fontFamily = appFontFamily,
  ModalLook modals = const ModalLook(),
  GlassLook? glass,
  bool blurs = true,
  SwitchLook switchLook = SwitchLook.rockerPreset,
  FieldStyle fieldStyle = FieldStyle.plate,
}) {
  final finish = glass?.finishOf(dark: palette.isDark);
  if (finish != null) palette = _glazed(palette, finish);
  final brightness = palette.isDark ? Brightness.dark : Brightness.light;
  final typography = fontFamily == appFontFamily
      ? AppTypography.standard
      : AppTypography.standard.withFamily(fontFamily);
  const radii = AppRadii();
  const spacing = AppSpacing();

  return ThemeData(
    brightness: brightness,
    fontFamily: fontFamily,
    fontFamilyFallback: const [appFontFamily],
    scaffoldBackgroundColor: palette.background,
    canvasColor: palette.background,
    splashFactory: NoSplash.splashFactory,
    highlightColor: palette.accentText.withValues(alpha: 0.06),
    // Strong enough to read from across a room with a remote.
    focusColor: palette.accentText.withValues(alpha: 0.18),
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: palette.accent,
      onPrimary: palette.onAccent,
      secondary: palette.accent,
      onSecondary: palette.onAccent,
      surface: palette.surface,
      onSurface: palette.textPrimary,
      surfaceContainerHighest: palette.surfaceRaised,
      error: palette.danger,
      onError: palette.onAccent,
      outline: palette.textMuted,
    ),
    extensions: [
      palette,
      spacing,
      radii,
      typography,
      const AppMotion(),
      AppModals(modals),
      AppSurfaces(
        glass: finish,
        rims: glass?.edges ?? GlassLook.allParts,
        blurs: blurs,
      ),
      AppControls(switchLook, fieldStyle),
    ],
    textTheme: _textTheme(typography, palette),
    iconTheme: IconThemeData(color: palette.textPrimary, size: 20),
    dividerTheme: DividerThemeData(
      color: palette.surfaceRaised,
      thickness: 1,
      space: 1,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: palette.surfaceRaised,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: radii.xlAll),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: palette.surface,
      modalBackgroundColor: palette.surface,
      elevation: 0,
      modalElevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(radii.xl)),
      ),
      showDragHandle: false,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: palette.accentText,
      selectionColor: palette.accentText.withValues(alpha: 0.28),
      selectionHandleColor: palette.accentText,
    ),
    tooltipTheme: TooltipThemeData(
      showOnFocus: true,
      decoration: BoxDecoration(
        color: palette.surfaceRaised,
        borderRadius: radii.smAll,
      ),
      textStyle: typography.label.copyWith(color: palette.textPrimary),
      padding: EdgeInsets.symmetric(
        horizontal: spacing.md,
        vertical: spacing.sm,
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(
        palette.textMuted.withValues(alpha: 0.5),
      ),
      thickness: const WidgetStatePropertyAll(6),
      radius: Radius.circular(radii.sm),
    ),
    visualDensity: VisualDensity.standard,
  );
}

/// A raised or sunken step keeps its distance from the plain surface by being
/// denser, as its solid colour does by being lighter or darker.
AppColors _glazed(AppColors palette, GlassFinish finish) {
  const step = 0.12;
  final stepped = (finish.tint + step).clamp(0.0, 1.0);
  return palette.copyWith(
    surface: palette.surface.withValues(alpha: finish.tint),
    surfaceRaised: palette.surfaceRaised.withValues(alpha: stepped),
    surfaceSunken: palette.surfaceSunken.withValues(alpha: stepped),
  );
}

TextTheme _textTheme(AppTypography typography, AppColors palette) {
  final primary = typography.body.copyWith(color: palette.textPrimary);
  return TextTheme(
    displayLarge: typography.display.copyWith(color: palette.textPrimary),
    displayMedium: typography.display.copyWith(color: palette.textPrimary),
    displaySmall: typography.title.copyWith(color: palette.textPrimary),
    headlineLarge: typography.title.copyWith(color: palette.textPrimary),
    headlineMedium: typography.title.copyWith(color: palette.textPrimary),
    headlineSmall: typography.subtitle.copyWith(color: palette.textPrimary),
    titleLarge: typography.title.copyWith(color: palette.textPrimary),
    titleMedium: typography.subtitle.copyWith(color: palette.textPrimary),
    titleSmall: typography.label.copyWith(color: palette.textPrimary),
    bodyLarge: primary,
    bodyMedium: primary,
    bodySmall: typography.label.copyWith(color: palette.textSecondary),
    labelLarge: typography.label.copyWith(color: palette.textPrimary),
    labelMedium: typography.label.copyWith(color: palette.textSecondary),
    labelSmall: typography.label.copyWith(color: palette.textMuted),
  );
}
