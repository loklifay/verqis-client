import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/wallpaper_providers.dart';
import 'package:verqis_client/domain/settings/glass_look.dart';
import 'package:verqis_client/shared/widgets/app_card.dart';
import 'package:verqis_client/shared/widgets/glass_backdrop.dart';
import 'package:verqis_client/shared/widgets/wallpaper_backdrop.dart';

import '../../data/storage/memory_file_store.dart';

const Duration _decodingDeadline = Duration(seconds: 10);

void main() {
  Future<ProviderContainer> pumpOverWallpaper(
    WidgetTester tester, {
    required GlassLook? glass,
    String kind = 'picture',
    bool moving = false,
    Widget Function(Widget child)? span,
    Uint8List? picture,
  }) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({
          'appearance.wallpaper': true,
          'appearance.wallpaperKind': kind,
          'appearance.blobsMoving': moving,
        });
    final preferences = await tester.runAsync(
      () => SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: appPreferenceKeys,
        ),
      ),
    );
    final store = MemoryFileStore()
      ..bytes = picture ?? File('assets/flags/ad.png').readAsBytesSync();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences!),
        wallpaperStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    await tester.runAsync(
      () => container.read(wallpaperControllerProvider.future),
    );

    const scope = GlassBackdropScope(
      backdrop: WallpaperBackdrop(),
      child: Center(child: AppCard(child: SizedBox(height: 40))),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.oled, glass: glass),
          home: switch (span) {
            final span? => span(scope),
            null => scope,
          },
        ),
      ),
    );
    return container;
  }

  /// The decoding runs on real time, which the test's clock does not move.
  Future<void> pumpUntilFound(WidgetTester tester, Finder wanted) async {
    final waited = Stopwatch()..start();
    while (wanted.evaluate().isEmpty) {
      if (waited.elapsed > _decodingDeadline) fail('never appeared: $wanted');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump();
    }
  }

  testWidgets('a card on glass shows its piece of the blurred wallpaper', (
    tester,
  ) async {
    await pumpOverWallpaper(tester, glass: const GlassLook());
    await pumpUntilFound(tester, find.byType(GlassSample));

    expect(find.byType(GlassSample), findsOneWidget);
  });

  testWidgets('a solid card takes nothing from the wallpaper', (tester) async {
    await pumpOverWallpaper(tester, glass: null);
    await pumpUntilFound(
      tester,
      find.descendant(
        of: find.byType(WallpaperBackdrop),
        matching: find.byWidgetPredicate(
          (widget) => widget is RawImage && widget.image != null,
        ),
      ),
    );

    expect(find.byType(GlassSample), findsNothing);
  });

  testWidgets('blobs are blurred for the glass as a picture is', (
    tester,
  ) async {
    await pumpOverWallpaper(tester, glass: const GlassLook(), kind: 'blobs');

    expect(find.byType(GlassSample), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is CustomPaint && widget.painter is BlobsPainter,
      ),
      findsOneWidget,
    );
  });

  testWidgets('blobs that drift leave the panes their tint alone', (
    tester,
  ) async {
    await pumpOverWallpaper(
      tester,
      glass: const GlassLook(),
      kind: 'blobs',
      moving: true,
    );

    expect(find.byType(LiveBackdrop), findsOneWidget);
    expect(find.byType(GlassSample), findsNothing);
  });

  testWidgets('a pane shows its piece of the backdrop it shares', (
    tester,
  ) async {
    const offset = Offset(361, 0);
    await pumpOverWallpaper(
      tester,
      glass: const GlassLook(),
      span: (child) => BackdropSpan(
        size: const Size(1200, 600),
        offset: offset,
        child: child,
      ),
    );
    await pumpUntilFound(tester, find.byType(GlassSample));

    expect(
      tester.getRect(find.byType(WallpaperBackdrop)),
      const Rect.fromLTWH(-361, 0, 1200, 600),
    );
    expect(
      tester.widget<GlassSample>(find.byType(GlassSample)).sample.shift,
      offset,
    );
  });

  ui.Image copyIn(Element sample) =>
      (sample.widget as GlassSample).sample.image;

  testWidgets('panes of one backdrop share its blurred copy until both go', (
    tester,
  ) async {
    await pumpOverWallpaper(
      tester,
      glass: const GlassLook(),
      span: (child) => Row(
        children: [
          for (final left in const [0.0, 400.0])
            Expanded(
              child: BackdropSpan(
                size: const Size(800, 600),
                offset: Offset(left, 0),
                child: child,
              ),
            ),
        ],
      ),
    );
    final samples = find.byType(GlassSample);
    await pumpUntilFound(tester, samples);
    expect(samples, findsNWidgets(2));

    final copies = samples.evaluate().map(copyIn).toSet();
    expect(copies, hasLength(1));
    expect(copies.single.debugDisposed, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(copies.single.debugDisposed, isTrue);
  });

  testWidgets('a picture chosen anew replaces the copy of the last one', (
    tester,
  ) async {
    Future<Uint8List> filled(Color color) async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(color, BlendMode.src);
      final image = await recorder.endRecording().toImage(40, 30);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      return png!.buffer.asUint8List();
    }

    final red = await tester.runAsync(() => filled(const Color(0xFFFF0000)));
    final blue = await tester.runAsync(() => filled(const Color(0xFF0000FF)));
    final container = await pumpOverWallpaper(
      tester,
      glass: const GlassLook(),
      picture: red,
    );
    final sample = find.byType(GlassSample);
    await pumpUntilFound(tester, sample);
    final first = copyIn(sample.evaluate().single);

    await tester.runAsync(
      () => container.read(wallpaperControllerProvider.notifier).use(blue!),
    );
    await tester.pump();
    final waited = Stopwatch()..start();
    while (identical(copyIn(sample.evaluate().single), first)) {
      if (waited.elapsed > _decodingDeadline) fail('the copy stayed');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1)),
      );
      await tester.pump();
    }

    final pixels = await tester.runAsync(
      () => copyIn(sample.evaluate().single).toByteData(),
    );
    final middle = pixels!.lengthInBytes ~/ 8 * 4;
    expect(pixels.getUint8(middle + 2), greaterThan(pixels.getUint8(middle)));
    expect(first.debugDisposed, isTrue);
  });
}
