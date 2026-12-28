import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/wallpaper_providers.dart';
import 'package:verqis_client/domain/settings/haze_look.dart';
import 'package:verqis_client/shared/widgets/wallpaper_backdrop.dart';

void main() {
  /// [painter] given 60 × 120 of a canvas [width] wide.
  Future<Uint8List> pixelsOf(BlobsPainter painter, {int width = 60}) async {
    const size = Size(60, 120);
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder), size);
    final image = await recorder.endRecording().toImage(width, 120);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return data!.buffer.asUint8List();
  }

  BlobsPainter blobs(int pattern) => BlobsPainter(
    colors: AppColors.oled,
    tone: BlobTone.shades,
    pattern: pattern,
  );

  test(
    'each pattern is a layout of its own, and the same every time',
    () async {
      final first = await pixelsOf(blobs(1));

      expect(await pixelsOf(blobs(1)), first);
      expect(await pixelsOf(blobs(2)), isNot(first));
      expect(await pixelsOf(blobs(2)), isNot(await pixelsOf(blobs(3))));
    },
  );

  test('a new pattern repaints, the same one does not', () {
    expect(blobs(2).shouldRepaint(blobs(1)), isTrue);
    expect(blobs(2).shouldRepaint(blobs(2)), isFalse);
  });

  test('no blob spills past the area it is given', () async {
    final pixels = await pixelsOf(blobs(4), width: 90);

    for (var row = 0; row < 120; row++) {
      for (var column = 60; column < 90; column++) {
        expect(pixels[(row * 90 + column) * 4 + 3], 0, reason: '$column,$row');
      }
    }
  });

  group('a live backdrop', () {
    late BackdropClock clock;

    setUp(() => clock = BackdropClock());
    tearDown(() => clock.dispose());

    LiveBackdrop live({
      required bool moves,
      HazeLook? haze,
      ui.FragmentProgram? program,
      Key? key,
    }) => LiveBackdrop(
      colors: AppColors.oled,
      tone: BlobTone.accent,
      pattern: 1,
      haze: haze,
      program: program,
      flash: null,
      clock: clock,
      moves: moves,
      key: key,
    );

    Future<void> pumpLive(
      WidgetTester tester, {
      required bool moves,
      HazeLook? haze,
      ui.FragmentProgram? program,
    }) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: live(moves: moves, haze: haze, program: program),
        ),
      );
    }

    CustomPainter? painter(WidgetTester tester, [Finder? of]) => tester
        .widget<CustomPaint>(
          find.descendant(
            of: of ?? find.byType(LiveBackdrop),
            matching: find.byType(CustomPaint),
          ),
        )
        .painter;

    double phaseOf(WidgetTester tester, [Finder? of]) =>
        switch (painter(tester, of)) {
          BlobsPainter(:final motion?) => motion.value.phase,
          HazePainter(:final motion) => motion.value.phase,
          _ => -1,
        };

    testWidgets('moves on its own while it may', (tester) async {
      await pumpLive(tester, moves: true);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 100));

      expect(phaseOf(tester), greaterThan(0));
      expect(tester.binding.hasScheduledFrame, isTrue);
    });

    testWidgets('one built later goes on from where the first stands', (
      tester,
    ) async {
      const first = Key('first');
      const second = Key('second');
      await pumpLive(tester, moves: true);
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            children: [
              live(moves: true, key: first),
              live(moves: true, key: second),
            ],
          ),
        ),
      );

      final standing = phaseOf(tester, find.byKey(first));
      expect(standing, greaterThan(0));
      expect(phaseOf(tester, find.byKey(second)), standing);
    });

    testWidgets('asks for no frames where it may not move', (tester) async {
      await pumpLive(tester, moves: false);
      await tester.pump(const Duration(seconds: 1));

      expect(phaseOf(tester), 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('a haze without its shader drifts as blobs', (tester) async {
      await pumpLive(tester, moves: false, haze: liveHaze);

      expect(painter(tester), isA<BlobsPainter>());
    });

    testWidgets('a haze with its shader is the haze', (tester) async {
      final program = await tester.runAsync(
        () => ui.FragmentProgram.fromAsset('shaders/haze.frag'),
      );
      await pumpLive(tester, moves: false, haze: liveHaze, program: program);

      expect(painter(tester), isA<HazePainter>());
    });
  });

  testWidgets('drifting blobs stand still while the system saves power', (
    tester,
  ) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData({
          'appearance.wallpaperKind': 'blobs',
          'appearance.blobsMoving': true,
        });
    final preferences = await tester.runAsync(
      () => SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: appPreferenceKeys,
        ),
      ),
    );
    final saving = StreamController<bool>();
    addTearDown(saving.close);
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences!),
        systemChannelProvider.overrideWithValue(_SavingChannel(saving.stream)),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.oled),
          home: const WallpaperBackdrop(),
        ),
      ),
    );
    bool moves() =>
        tester.widget<LiveBackdrop>(find.byType(LiveBackdrop)).moves;
    expect(moves(), isTrue);

    saving.add(true);
    await tester.pump();
    await tester.pump();
    expect(moves(), isFalse);

    saving.add(false);
    await tester.pump();
    await tester.pump();
    expect(moves(), isTrue);
  });
}

/// Says only whether power is saved, as the stream it is given says.
final class _SavingChannel extends SystemChannelDefaults {
  const _SavingChannel(this.saving);

  final Stream<bool> saving;

  @override
  Stream<bool> powerSaving() => saving;

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;
}
