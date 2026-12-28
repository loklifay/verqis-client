import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_icon.dart';
import 'package:verqis_client/app/theme/gradient_field.dart';
import 'package:verqis_client/app/theme/icon_gradient.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/desktop/window_icon.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/brand_mark.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        windowIconProvider.overrideWithValue(const _NoWindowIcon()),
      ],
    );
  });

  tearDown(() => container.dispose());

  Future<void> pumpMark(
    WidgetTester tester, {
    Color? color,
    AppMarkSettings? paint,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          home: Scaffold(
            body: BrandMark(color: color, paint: paint),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> select(AppIconMark mark) => container
      .read(appMarkControllerProvider.notifier)
      .select(AppMarkSettings(mark: mark));

  ResizeImage drawnImage(WidgetTester tester) {
    final provider = tester.widget<Image>(find.byType(Image)).image;
    expect(provider, isA<ResizeImage>());
    return provider as ResizeImage;
  }

  AssetImage drawnAsset(WidgetTester tester) =>
      drawnImage(tester).imageProvider as AssetImage;

  Color? drawnTint(WidgetTester tester) =>
      tester.widget<Image>(find.byType(Image)).color;

  testWidgets('the mark set by default is the one the palette needs', (
    tester,
  ) async {
    await pumpMark(tester);

    expect(drawnAsset(tester).assetName, 'assets/brand/mark.webp');
  });

  testWidgets('the artwork is drawn untinted', (tester) async {
    await select(AppIconMark.legacy);
    await pumpMark(tester);

    expect(drawnAsset(tester).assetName, 'assets/brand/glyph.webp');
    expect(drawnTint(tester), isNull);
  });

  testWidgets('the silhouette takes the theme\'s ink', (tester) async {
    await select(AppIconMark.silhouette);
    await pumpMark(tester);

    expect(drawnAsset(tester).assetName, 'assets/brand/mark.webp');
    expect(drawnTint(tester), isNotNull);
  });

  testWidgets('a palette masks the silhouette instead of tinting it', (
    tester,
  ) async {
    await select(AppIconMark.ocean);
    // Decoded off the test clock, so it is let happen before the frame.
    await tester.runAsync(
      () => GradientFields.instance.resolve(iconGradientPresets['ocean']!),
    );
    await pumpMark(tester);

    expect(drawnAsset(tester).assetName, 'assets/brand/mark.webp');
    expect(drawnTint(tester), isNull);
    expect(find.byType(ShaderMask), findsOneWidget);
  });

  testWidgets('until the field is built the mark stands in its first colour', (
    tester,
  ) async {
    await select(AppIconMark.grape);
    await pumpMark(tester);

    expect(drawnAsset(tester).assetName, 'assets/brand/mark.webp');
    expect(
      drawnTint(tester),
      Color(0xFF000000 | iconGradientPresets['grape']!.colours.first),
    );
  });

  testWidgets('the file is decoded at the size it is drawn at', (tester) async {
    await pumpMark(tester);

    final ratio = tester.view.devicePixelRatio;
    final expected = (AppIconSize.lg * ratio).round();
    expect(drawnImage(tester).width, expected);
    expect(drawnImage(tester).height, expected);
  });

  testWidgets('a caller that names an ink gets the silhouette in it', (
    tester,
  ) async {
    await select(AppIconMark.aurora);
    await pumpMark(tester, color: const Color(0xFF35C08A));

    expect(drawnAsset(tester).assetName, 'assets/brand/mark.webp');
    expect(drawnTint(tester), const Color(0xFF35C08A));
    expect(find.byType(ShaderMask), findsNothing);
  });

  testWidgets('a caller can name the mark instead of following the setting', (
    tester,
  ) async {
    await select(AppIconMark.silhouette);
    await pumpMark(
      tester,
      paint: const AppMarkSettings(mark: AppIconMark.legacy),
    );

    expect(drawnAsset(tester).assetName, 'assets/brand/glyph.webp');
  });
}

/// Without it the setting writes into the real support directory, and a second
/// `toImage` hangs the widget test.
final class _NoWindowIcon extends WindowIcon {
  const _NoWindowIcon();

  @override
  Future<String?> write(
    AppMarkSettings settings, {
    required Brightness brightness,
  }) async => null;
}
