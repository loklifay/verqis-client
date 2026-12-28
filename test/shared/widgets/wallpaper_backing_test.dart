import 'dart:typed_data';

import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/wallpaper_providers.dart';
import 'package:verqis_client/shared/widgets/wallpaper_backing.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _Fade extends WallpaperFadeController {
  @override
  int build() => WallpaperFadeController.minimum;
}

void main() {
  Future<void> pumpBacking(WidgetTester tester, {Uint8List? picture}) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [
            shownWallpaperProvider.overrideWithValue(picture),
            wallpaperFadeControllerProvider.overrideWith(_Fade.new),
          ],
          child: MaterialApp(
            theme: buildAppTheme(palette: AppColors.oled),
            home: const Scaffold(
              body: WallpaperBacking(
                text: Color(0xFFA0A0A8),
                child: Text('Connected'),
              ),
            ),
          ),
        ),
      );

  testWidgets('a picture puts a plate of the background under the text', (
    tester,
  ) async {
    await pumpBacking(tester, picture: Uint8List(1));

    final plate = tester.widget<DecoratedBox>(
      find.ancestor(
        of: find.text('Connected'),
        matching: find.byType(DecoratedBox),
      ),
    );
    final color = (plate.decoration as BoxDecoration).color;
    expect(color?.a, greaterThan(0.5));
    expect(color?.withValues(alpha: 1), AppColors.oled.background);
  });

  testWidgets('without a picture the text stands bare', (tester) async {
    await pumpBacking(tester);

    expect(
      find.ancestor(
        of: find.text('Connected'),
        matching: find.byType(DecoratedBox),
      ),
      findsNothing,
    );
  });
}
