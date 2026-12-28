import 'package:material_ui/material_ui.dart';

import '../../../domain/settings/glass_look.dart';

/// What the surfaces are made of, carried by the theme so a pane on any route
/// reads it: solid without a [glass], glass with one.
@immutable
final class AppSurfaces extends ThemeExtension<AppSurfaces> {
  const AppSurfaces({
    this.glass,
    this.rims = GlassLook.allParts,
    this.blurs = true,
  });

  final GlassFinish? glass;

  /// The panes that draw the glass's rim.
  final Set<GlassPart> rims;

  /// Off on a television, where a blur costs more than it gives.
  final bool blurs;

  @override
  AppSurfaces copyWith({
    GlassFinish? glass,
    Set<GlassPart>? rims,
    bool? blurs,
  }) => AppSurfaces(
    glass: glass ?? this.glass,
    rims: rims ?? this.rims,
    blurs: blurs ?? this.blurs,
  );

  /// A material is a choice, not a quantity: it switches halfway.
  @override
  AppSurfaces lerp(AppSurfaces? other, double t) =>
      other == null || t < 0.5 ? this : other;
}
