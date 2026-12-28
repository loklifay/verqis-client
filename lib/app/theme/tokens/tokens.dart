import 'package:material_ui/material_ui.dart';

import '../../../domain/settings/field_style.dart';
import '../../../domain/settings/glass_look.dart';
import '../../../domain/settings/modal_look.dart';
import '../../../domain/settings/switch_style.dart';
import 'colors.dart';
import 'controls.dart';
import 'modals.dart';
import 'motion.dart';
import 'radii.dart';
import 'spacing.dart';
import 'surfaces.dart';
import 'typography.dart';

export 'colors.dart';
export 'controls.dart';
export 'modals.dart';
export 'motion.dart';
export 'radii.dart';
export 'spacing.dart';
export 'surfaces.dart';
export 'typography.dart';

extension AppTokens on BuildContext {
  AppColors get colors =>
      Theme.of(this).extension<AppColors>() ?? AppColors.dark;

  AppSpacing get spacing =>
      Theme.of(this).extension<AppSpacing>() ?? const AppSpacing();

  AppRadii get radii =>
      Theme.of(this).extension<AppRadii>() ?? const AppRadii();

  AppTypography get typography =>
      Theme.of(this).extension<AppTypography>() ?? AppTypography.standard;

  SwitchLook get switchLook =>
      Theme.of(this).extension<AppControls>()?.switchLook ??
      SwitchLook.rockerPreset;

  FieldStyle get fieldStyle =>
      Theme.of(this).extension<AppControls>()?.fieldStyle ?? FieldStyle.plate;

  ModalLook get modals =>
      Theme.of(this).extension<AppModals>()?.look ?? const ModalLook();

  /// Off on a television and under reduced motion.
  bool get blurs =>
      (Theme.of(this).extension<AppSurfaces>()?.blurs ?? true) &&
      !motion.isInstant;

  /// Null while the theme's surfaces are solid.
  GlassFinish? get glass => Theme.of(this).extension<AppSurfaces>()?.glass;

  /// Whether a glass [part] draws the rim, meaningless while solid.
  bool glassRims(GlassPart part) =>
      Theme.of(this).extension<AppSurfaces>()?.rims.contains(part) ?? true;

  /// [AppMotion.instant] under reduced motion, so no call site checks it.
  AppMotion get motion {
    if (MediaQuery.maybeDisableAnimationsOf(this) ?? false) {
      return AppMotion.instant;
    }
    return Theme.of(this).extension<AppMotion>() ?? const AppMotion();
  }
}
