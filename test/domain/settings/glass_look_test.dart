import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/settings/glass_look.dart';

void main() {
  group('a glass look', () {
    test('a new installation wears the clear recipe with its edges', () {
      const look = GlassLook();

      expect(look.recipe, GlassRecipe.clear);
      expect(look.finishOf(dark: true), GlassRecipe.clear.dark);
      expect(look.finishOf(dark: false), GlassRecipe.clear.light);
    });

    test('what a theme tuned outranks its recipe', () {
      const look = GlassLook(
        recipe: GlassRecipe.frosted,
        blur: 8,
        tint: 0.4,
        grain: 0.1,
      );

      final finish = look.finishOf(dark: true);

      expect(finish.blur, 8);
      expect(finish.tint, 0.4);
      expect(finish.grain, 0.1);
      expect(finish.saturation, GlassRecipe.frosted.dark.saturation);
      expect(finish.edge, GlassRecipe.frosted.dark.edge);
    });

    test('each pane keeps or drops its rim on its own', () {
      final look = const GlassLook().withEdge(GlassPart.cards, on: false);

      expect(look.rims(GlassPart.cards), isFalse);
      expect(look.rims(GlassPart.homeList), isTrue);
      expect(look.withEdge(GlassPart.cards, on: true), const GlassLook());
    });

    test('a new recipe drops the tuning but keeps the edges', () {
      const look = GlassLook(edges: {GlassPart.homeList}, blur: 3, tint: 0.9);

      expect(
        look.withRecipe(GlassRecipe.dense),
        const GlassLook(recipe: GlassRecipe.dense, edges: {GlassPart.homeList}),
      );
    });
  });
}
