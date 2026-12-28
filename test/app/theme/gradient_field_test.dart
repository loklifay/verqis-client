import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/app/theme/gradient_field.dart';
import 'package:verqis_client/app/theme/icon_gradient.dart';

void main() {
  final fields = GradientFields.instance;

  testWidgets('a field is built once and kept for the next paint', (
    tester,
  ) async {
    final gradient = IconGradient(const [0x102030, 0x405060]);
    expect(fields.peek(gradient), isNull);

    final built = await tester.runAsync(
      () => Future.wait([fields.resolve(gradient), fields.resolve(gradient)]),
    );

    expect(built!.first, same(built.last));
    expect(fields.peek(gradient), same(built.first));
    expect(built.first.width, gradientFieldEdge);
  });

  testWidgets('the fields of a dragged palette leave the kept ones alone', (
    tester,
  ) async {
    final kept = IconGradient(const [0x112233, 0x445566]);
    await tester.runAsync(() async {
      final image = await fields.resolve(kept);

      final passing = [
        for (var step = 0; step < 6; step++)
          await fields.resolvePassing(IconGradient([0x200000 + step, 0x3040])),
      ];

      expect(
        [for (final field in passing) field.debugDisposed],
        [true, true, false, false, false, false],
        reason: 'only those no frame can still be drawing go',
      );
      expect(image.debugDisposed, isFalse);
      expect(await fields.resolvePassing(kept), same(image));
      expect(
        fields.peek(IconGradient(const [0x200005, 0x3040])),
        isNull,
        reason: 'a passing palette takes no place in the cache',
      );
    });
  });
}
