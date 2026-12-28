import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

@immutable
final class AppRadii extends ThemeExtension<AppRadii> {
  const AppRadii({
    this.sm = 10,
    this.md = 16,
    this.lg = 20,
    this.xl = 28,
    this.pill = 999,
  });

  final double sm;
  final double md;
  final double lg;
  final double xl;
  final double pill;

  BorderRadius get smAll => BorderRadius.circular(sm);

  BorderRadius get mdAll => BorderRadius.circular(md);

  BorderRadius get lgAll => BorderRadius.circular(lg);

  BorderRadius get xlAll => BorderRadius.circular(xl);

  BorderRadius get pillAll => BorderRadius.circular(pill);

  @override
  AppRadii copyWith() => this;

  @override
  AppRadii lerp(AppRadii? other, double t) {
    if (other == null) return this;
    return AppRadii(
      sm: lerpDouble(sm, other.sm, t) ?? sm,
      md: lerpDouble(md, other.md, t) ?? md,
      lg: lerpDouble(lg, other.lg, t) ?? lg,
      xl: lerpDouble(xl, other.xl, t) ?? xl,
      pill: lerpDouble(pill, other.pill, t) ?? pill,
    );
  }
}
