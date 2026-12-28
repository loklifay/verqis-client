import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/wallpaper_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/wallpaper/wallpaper_picture.dart';
import 'package:verqis_client/domain/settings/haze_look.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/storage/memory_file_store.dart';

void main() {
  late ProviderContainer container;
  late MemoryFileStore store;

  Future<ProviderContainer> build() async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    return ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        wallpaperStoreProvider.overrideWithValue(store),
      ],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    store = MemoryFileStore();
    container = await build();
  });

  tearDown(() => container.dispose());

  group('the wallpaper', () {
    testWidgets('a chosen picture outlives a restart until deleted', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final chosen = await container
            .read(wallpaperControllerProvider.notifier)
            .use(File('assets/flags/ad.png').readAsBytesSync());
        expect(chosen, isA<Success<void>>());
        container.dispose();

        container = await build();
        expect(
          await container.read(wallpaperControllerProvider.future),
          store.bytes,
        );
        expect(store.bytes, isNotNull);

        await container.read(wallpaperControllerProvider.notifier).clear();
        container.dispose();

        container = await build();
        expect(
          await container.read(wallpaperControllerProvider.future),
          isNull,
        );
        expect(store.bytes, isNull);
      });
    });

    testWidgets('a file that is no picture keeps nothing', (tester) async {
      await tester.runAsync(() async {
        final chosen = await container
            .read(wallpaperControllerProvider.notifier)
            .use(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]));

        expect(
          chosen,
          isA<Failure<void>>().having(
            (failure) => failure.failure,
            'failure',
            isA<FileFailure>().having(
              (failure) => failure.reason,
              'reason',
              FileFailureReason.notAPicture,
            ),
          ),
        );
        expect(store.bytes, isNull);
        expect(
          await container.read(wallpaperControllerProvider.future),
          isNull,
        );
      });
    });

    testWidgets('a new focus without a turn keeps the picture as it was', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final wallpaper = container.read(wallpaperControllerProvider.notifier);
        await wallpaper.use(File('assets/flags/ad.png').readAsBytesSync());
        final stored = store.bytes;

        await wallpaper.reframe(
          (await decodeWallpaper(stored!))!,
          quarterTurns: 0,
          focus: const WallpaperFocus(0.25, 0.75),
        );
        container.dispose();

        container = await build();
        expect(store.bytes, same(stored));
        expect(
          container.read(wallpaperFocusControllerProvider),
          const WallpaperFocus(0.25, 0.75),
        );
      });
    });

    testWidgets('a turn is written into the stored picture', (tester) async {
      await tester.runAsync(() async {
        final wallpaper = container.read(wallpaperControllerProvider.notifier);
        await wallpaper.use(File('assets/flags/ad.png').readAsBytesSync());
        final before = await _sizeOf(store.bytes!);

        await wallpaper.reframe(
          (await decodeWallpaper(store.bytes!))!,
          quarterTurns: 1,
          focus: WallpaperFocus.centre,
        );

        expect(await _sizeOf(store.bytes!), (before.$2, before.$1));
      });
    });
  });

  group('the wallpaper fade', () {
    test('cannot go below the floor that keeps text readable', () async {
      await container.read(wallpaperFadeControllerProvider.notifier).select(0);
      container.dispose();

      container = await build();
      expect(
        container.read(wallpaperFadeControllerProvider),
        WallpaperFadeController.minimum,
      );
    });
  });

  group('the kind of wallpaper', () {
    test('an installation from before kinds keeps its picture', () async {
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({
            'appearance.wallpaper': true,
          });
      container.dispose();

      container = await build();
      expect(
        container.read(wallpaperKindControllerProvider),
        WallpaperKind.picture,
      );
    });

    testWidgets('blobs hide a stored picture without losing it', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await container
            .read(wallpaperControllerProvider.notifier)
            .use(File('assets/flags/ad.png').readAsBytesSync());
        expect(container.read(shownWallpaperProvider), isNotNull);

        await container
            .read(wallpaperKindControllerProvider.notifier)
            .select(WallpaperKind.blobs);
        await container
            .read(blobToneControllerProvider.notifier)
            .select(BlobTone.shades);
        container.dispose();

        container = await build();
        await container.read(wallpaperControllerProvider.future);
        expect(
          container.read(wallpaperKindControllerProvider),
          WallpaperKind.blobs,
        );
        expect(container.read(blobToneControllerProvider), BlobTone.shades);
        expect(container.read(shownWallpaperProvider), isNull);
        expect(store.bytes, isNotNull);
      });
    });

    test(
      'a blob pattern outlives a restart and stays within its steps',
      () async {
        final pattern = container.read(blobPatternControllerProvider.notifier);
        expect(container.read(blobPatternControllerProvider), 1);

        await pattern.select(7);
        container.dispose();
        container = await build();
        expect(container.read(blobPatternControllerProvider), 7);

        await container.read(blobPatternControllerProvider.notifier).select(40);
        expect(
          container.read(blobPatternControllerProvider),
          BlobPatternController.last,
        );
      },
    );

    testWidgets('a deleted picture leaves no wallpaper', (tester) async {
      await tester.runAsync(() async {
        final wallpaper = container.read(wallpaperControllerProvider.notifier);
        await wallpaper.use(File('assets/flags/ad.png').readAsBytesSync());
        await wallpaper.clear();
      });

      expect(
        container.read(wallpaperKindControllerProvider),
        WallpaperKind.none,
      );
    });
  });

  group('the haze', () {
    test(
      'a preset, the motion of blobs and the kind outlive a restart',
      () async {
        await container
            .read(wallpaperKindControllerProvider.notifier)
            .select(WallpaperKind.haze);
        await container
            .read(hazeLookControllerProvider.notifier)
            .usePreset(HazePreset.pulse);
        await container
            .read(blobsMovingControllerProvider.notifier)
            .select(true);
        container.dispose();

        container = await build();
        expect(
          container.read(wallpaperKindControllerProvider),
          WallpaperKind.haze,
        );
        expect(
          container.read(hazeLookControllerProvider).preset,
          HazePreset.pulse,
        );
        expect(container.read(blobsMovingControllerProvider), isTrue);
      },
    );

    test('a held slider is worn at once and kept only when let go', () async {
      final haze = container.read(hazeLookControllerProvider.notifier);
      haze.preview(liveHaze.copyWith(swirl: 0.9));
      expect(container.read(hazeLookControllerProvider).swirl, 0.9);
      container.dispose();

      container = await build();
      expect(container.read(hazeLookControllerProvider), liveHaze);

      final again = container.read(hazeLookControllerProvider.notifier);
      again.preview(liveHaze.copyWith(swirl: 0.9));
      await again.keep();
      container.dispose();

      container = await build();
      expect(container.read(hazeLookControllerProvider).swirl, 0.9);
    });
  });

  test('every wallpaper setting is cleared with the appearance', () {
    expect(resettablePreferenceKeys, containsAll(wallpaperPreferenceKeys));
  });
}

Future<(int, int)> _sizeOf(Uint8List png) async {
  final image = (await (await ui.instantiateImageCodec(
    png,
  )).getNextFrame()).image;
  return (image.width, image.height);
}
