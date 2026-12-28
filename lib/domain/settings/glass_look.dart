import 'package:meta/meta.dart';

/// How a glass pane is made: what it blurs, how much of the surface colour it
/// lays over that, and how it is lit.
@immutable
final class GlassFinish {
  const GlassFinish({
    required this.blur,
    required this.tint,
    required this.saturation,
    required this.grain,
    required this.edge,
    required this.sheen,
  });

  /// In logical pixels.
  final double blur;

  /// The share of the surface colour over what lies behind, 0 to 1.
  final double tint;

  /// 1 leaves the colours behind as they are.
  final double saturation;

  /// The opacity of the noise that makes the glass matte.
  final double grain;

  /// The opacity of the lit rim, 0 draws none.
  final double edge;

  /// A light fading down from the top.
  final bool sheen;

  GlassFinish copyWith({
    double? blur,
    double? tint,
    double? grain,
    double? edge,
  }) => GlassFinish(
    blur: blur ?? this.blur,
    tint: tint ?? this.tint,
    saturation: saturation,
    grain: grain ?? this.grain,
    edge: edge ?? this.edge,
    sheen: sheen,
  );

  @override
  bool operator ==(Object other) =>
      other is GlassFinish &&
      other.blur == blur &&
      other.tint == tint &&
      other.saturation == saturation &&
      other.grain == grain &&
      other.edge == edge &&
      other.sheen == sheen;

  @override
  int get hashCode => Object.hash(blur, tint, saturation, grain, edge, sheen);
}

/// A light theme puts pale glass on a pale ground, so each recipe carries its
/// own numbers there, or the five would look alike.
enum GlassRecipe {
  clear(
    dark: GlassFinish(
      blur: 20,
      tint: 0.32,
      saturation: 1,
      grain: 0,
      edge: 0.18,
      sheen: false,
    ),
    light: GlassFinish(
      blur: 20,
      tint: 0.45,
      saturation: 1.1,
      grain: 0,
      edge: 0.12,
      sheen: false,
    ),
  ),
  frosted(
    dark: GlassFinish(
      blur: 24,
      tint: 0.55,
      saturation: 1.4,
      grain: 0.05,
      edge: 0.35,
      sheen: false,
    ),
    light: GlassFinish(
      blur: 24,
      tint: 0.62,
      saturation: 1.4,
      grain: 0.04,
      edge: 0.2,
      sheen: false,
    ),
  ),
  dense(
    dark: GlassFinish(
      blur: 30,
      tint: 0.72,
      saturation: 1.2,
      grain: 0.08,
      edge: 0.25,
      sheen: false,
    ),
    light: GlassFinish(
      blur: 30,
      tint: 0.8,
      saturation: 1.2,
      grain: 0.06,
      edge: 0.16,
      sheen: false,
    ),
  ),
  acrylic(
    dark: GlassFinish(
      blur: 30,
      tint: 0.62,
      saturation: 1.1,
      grain: 0.03,
      edge: 0,
      sheen: true,
    ),
    light: GlassFinish(
      blur: 30,
      tint: 0.7,
      saturation: 1.1,
      grain: 0.03,
      edge: 0,
      sheen: true,
    ),
  ),
  liquid(
    dark: GlassFinish(
      blur: 14,
      tint: 0.22,
      saturation: 1.8,
      grain: 0,
      edge: 0.6,
      sheen: true,
    ),
    light: GlassFinish(
      blur: 14,
      tint: 0.3,
      saturation: 1.8,
      grain: 0,
      edge: 0.3,
      sheen: true,
    ),
  );

  const GlassRecipe({required this.dark, required this.light});

  final GlassFinish dark;
  final GlassFinish light;

  GlassFinish finishOf({required bool dark}) => dark ? this.dark : light;
}

/// The kinds of glass pane, each of which keeps or drops its rim.
enum GlassPart {
  cards,

  /// The navigation bar and the block beside it.
  bars,

  /// Menus, sheets and dialogs.
  overlays,
  toasts,
  homeList,
}

/// Glass as a theme wears it: a recipe, which panes show its rim, and what a
/// custom theme set apart from the recipe.
@immutable
final class GlassLook {
  const GlassLook({
    this.recipe = GlassRecipe.clear,
    this.edges = allParts,
    this.blur,
    this.tint,
    this.grain,
  });

  static const Set<GlassPart> allParts = {
    GlassPart.cards,
    GlassPart.bars,
    GlassPart.overlays,
    GlassPart.toasts,
    GlassPart.homeList,
  };

  static const double maxBlur = 40;
  static const double minTint = 0.1;
  static const double maxTint = 0.95;
  static const double maxGrain = 0.12;

  final GlassRecipe recipe;

  /// The panes that show the rim.
  final Set<GlassPart> edges;
  final double? blur;
  final double? tint;
  final double? grain;

  bool get tuned => blur != null || tint != null || grain != null;

  /// The rim's strength is the recipe's, [edges] says which panes draw it.
  GlassFinish finishOf({required bool dark}) => recipe
      .finishOf(dark: dark)
      .copyWith(blur: blur, tint: tint, grain: grain);

  bool rims(GlassPart part) => edges.contains(part);

  GlassLook withEdge(GlassPart part, {required bool on}) =>
      copyWith(edges: on ? {...edges, part} : ({...edges}..remove(part)));

  /// A new recipe drops what was tuned against the old one.
  GlassLook withRecipe(GlassRecipe recipe) =>
      GlassLook(recipe: recipe, edges: edges);

  GlassLook copyWith({
    Set<GlassPart>? edges,
    double? blur,
    double? tint,
    double? grain,
  }) => GlassLook(
    recipe: recipe,
    edges: edges ?? this.edges,
    blur: blur ?? this.blur,
    tint: tint ?? this.tint,
    grain: grain ?? this.grain,
  );

  @override
  bool operator ==(Object other) =>
      other is GlassLook &&
      other.recipe == recipe &&
      other.edges.length == edges.length &&
      other.edges.containsAll(edges) &&
      other.blur == blur &&
      other.tint == tint &&
      other.grain == grain;

  @override
  int get hashCode =>
      Object.hash(recipe, Object.hashAllUnordered(edges), blur, tint, grain);
}
