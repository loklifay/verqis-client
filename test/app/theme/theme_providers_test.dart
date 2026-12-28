import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:verqis_client/app/desktop/desktop_providers.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/accent.dart';
import 'package:verqis_client/app/theme/app_icon.dart';
import 'package:verqis_client/app/theme/app_themes.dart';
import 'package:verqis_client/app/theme/icon_gradient.dart';
import 'package:verqis_client/app/theme/look_preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/desktop/desktop_window.dart';
import 'package:verqis_client/data/desktop/window_icon.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../desktop/fake_desktop.dart';

void main() {
  late ProviderContainer container;
  late _RecordingWindowIcon icons;
  late _NightModeSystem system;

  Future<ProviderContainer> build({DesktopWindow? window}) async {
    icons = _RecordingWindowIcon();
    system = _NightModeSystem();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    return ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        windowIconProvider.overrideWithValue(icons),
        systemChannelProvider.overrideWithValue(system),
        if (window != null) desktopWindowProvider.overrideWithValue(window),
      ],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    container = await build();
  });

  tearDown(() => container.dispose());

  group('the connect button position', () {
    test('the connected one follows the other until it is chosen', () async {
      expect(
        container.read(connectedButtonOffsetControllerProvider),
        ConnectButtonOffsetController.fallback,
      );

      await container
          .read(connectButtonOffsetControllerProvider.notifier)
          .select(20);
      expect(container.read(connectedButtonOffsetControllerProvider), 20);

      await container
          .read(connectedButtonOffsetControllerProvider.notifier)
          .select(-60);
      await container
          .read(connectButtonOffsetControllerProvider.notifier)
          .select(0);
      expect(
        container.read(connectedButtonOffsetControllerProvider),
        -60,
        reason: 'a position once chosen stops following the other',
      );
    });

    test('both positions survive a restart of the container', () async {
      await container
          .read(connectedButtonOffsetControllerProvider.notifier)
          .select(ConnectButtonOffsetController.maximum);
      container.dispose();

      container = await build();
      expect(
        container.read(connectedButtonOffsetControllerProvider),
        ConnectButtonOffsetController.maximum,
      );
    });

    test('a position past the ends of the slider is clamped', () async {
      await container
          .read(connectedButtonOffsetControllerProvider.notifier)
          .select(500);
      expect(
        container.read(connectedButtonOffsetControllerProvider),
        ConnectButtonOffsetController.maximum,
      );
    });
  });

  group('theme slots', () {
    const sea = CustomTheme(
      id: 'custom:sea',
      name: 'Sea',
      colors: AppColors.dark,
    );

    test('the old black switch lands in the dark slot', () async {
      container.dispose();
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.withData({'appearance.oled': true});
      container = await build();

      expect(
        container.read(themeSlotControllerProvider(Brightness.dark)),
        BuiltInTheme.black.name,
      );
      expect(
        container.read(themePaletteProvider(Brightness.dark)).background,
        AppColors.oled.background,
      );
    });

    test('a theme chosen under the other fixed mode turns the mode', () async {
      await container
          .read(themeModeControllerProvider.notifier)
          .select(ThemeMode.dark);
      await container
          .read(themeSlotControllerProvider(Brightness.light).notifier)
          .select(BuiltInTheme.light.name);
      expect(container.read(themeModeControllerProvider), ThemeMode.light);

      await container
          .read(themeModeControllerProvider.notifier)
          .select(ThemeMode.system);
      await container
          .read(themeSlotControllerProvider(Brightness.dark).notifier)
          .select(BuiltInTheme.black.name);
      expect(container.read(themeModeControllerProvider), ThemeMode.system);
    });

    test(
      'an own theme survives a restart and its removal frees the slot',
      () async {
        await container.read(customThemesControllerProvider.notifier).save(sea);
        await container
            .read(themeSlotControllerProvider(Brightness.dark).notifier)
            .select(sea.id);
        container.dispose();

        container = await build();
        expect(container.read(customThemesControllerProvider), [sea]);
        expect(
          container.read(themeSlotControllerProvider(Brightness.dark)),
          sea.id,
        );

        await container
            .read(customThemesControllerProvider.notifier)
            .remove(sea.id);
        expect(container.read(customThemesControllerProvider), isEmpty);
        expect(
          container.read(themeSlotControllerProvider(Brightness.dark)),
          BuiltInTheme.dark.name,
        );
      },
    );

    test(
      'a removed theme put back returns to its place and its slot',
      () async {
        final themes = container.read(customThemesControllerProvider.notifier);
        const reef = CustomTheme(
          id: 'custom:reef',
          name: 'Reef',
          colors: AppColors.dark,
        );
        await themes.save(sea);
        await themes.save(reef);
        await container
            .read(themeSlotControllerProvider(Brightness.dark).notifier)
            .select(sea.id);
        await container
            .read(themeModeControllerProvider.notifier)
            .select(ThemeMode.light);

        final wornBy = await themes.remove(sea.id);
        expect(wornBy, {Brightness.dark});
        await themes.putBack(sea, index: 0, wornBy: wornBy);

        expect(container.read(customThemesControllerProvider), [sea, reef]);
        expect(
          container.read(themeSlotControllerProvider(Brightness.dark)),
          sea.id,
        );
        expect(container.read(themeModeControllerProvider), ThemeMode.light);
      },
    );

    test(
      'a pair removed at once leaves the others and frees its slots',
      () async {
        final themes = container.read(customThemesControllerProvider.notifier);
        const reef = CustomTheme(
          id: 'custom:reef',
          name: 'Reef',
          colors: AppColors.dark,
        );
        const day = CustomTheme(
          id: 'custom:day',
          name: 'Day',
          colors: AppColors.light,
        );
        await themes.save(day);
        await themes.save(reef);
        await themes.save(sea);
        await container
            .read(themeSlotControllerProvider(Brightness.dark).notifier)
            .select(reef.id);
        await container
            .read(themeSlotControllerProvider(Brightness.light).notifier)
            .select(day.id);

        final wornBy = await themes.removeAll({day.id, reef.id});

        expect(wornBy, {Brightness.dark, Brightness.light});
        expect(container.read(customThemesControllerProvider), [sea]);
        expect(
          container.read(themeSlotControllerProvider(Brightness.dark)),
          BuiltInTheme.dark.name,
        );
        expect(
          container.read(themeSlotControllerProvider(Brightness.light)),
          BuiltInTheme.light.name,
        );
      },
    );

    test('a removed theme put back leaves a slot chosen since', () async {
      final themes = container.read(customThemesControllerProvider.notifier);
      const reef = CustomTheme(
        id: 'custom:reef',
        name: 'Reef',
        colors: AppColors.dark,
      );
      await themes.save(sea);
      await themes.save(reef);
      final slot = container.read(
        themeSlotControllerProvider(Brightness.dark).notifier,
      );
      await slot.select(sea.id);

      final wornBy = await themes.remove(sea.id);
      await slot.select(reef.id);
      await themes.putBack(sea, index: 0, wornBy: wornBy);

      expect(container.read(customThemesControllerProvider), [sea, reef]);
      expect(
        container.read(themeSlotControllerProvider(Brightness.dark)),
        reef.id,
      );
    });

    test('a removed theme put back leaves the built-in chosen since', () async {
      final themes = container.read(customThemesControllerProvider.notifier);
      await themes.save(sea);
      await container
          .read(themeSlotControllerProvider(Brightness.dark).notifier)
          .select(sea.id);

      final wornBy = await themes.remove(sea.id);
      await container
          .read(themeSlotControllerProvider(Brightness.dark).notifier)
          .select(BuiltInTheme.dark.name);
      await themes.putBack(sea, index: 0, wornBy: wornBy);

      expect(
        container.read(themeSlotControllerProvider(Brightness.dark)),
        BuiltInTheme.dark.name,
      );
    });

    test('stored themes nobody can read leave the built-in ones', () async {
      final preferences = container.read(sharedPreferencesProvider);
      for (final stored in const [
        '[{"id": "cut',
        '{"id": "not a list"}',
        '["not a theme", {"name": "no id"}, {"id": "stranger"}]',
      ]) {
        await preferences.setString(customThemesPreferenceKey, stored);
        container.invalidate(customThemesControllerProvider);

        expect(
          container.read(customThemesControllerProvider),
          isEmpty,
          reason: stored,
        );
      }
    });

    test('a stored accent out of range is brought inside it', () async {
      final preferences = container.read(sharedPreferencesProvider);
      await preferences.setDouble('appearance.accentHue', 512);
      await preferences.setDouble('appearance.accentSaturation', -3);
      container.invalidate(accentControllerProvider);

      expect(
        container.read(accentControllerProvider),
        const AccentSettings(hue: 360, saturation: 0),
      );
    });

    test('the accent of an own theme is kept in the theme', () async {
      const blue = AccentSettings(hue: 210, saturation: 0.55);
      await container.read(customThemesControllerProvider.notifier).save(sea);
      await container
          .read(themeSlotControllerProvider(Brightness.dark).notifier)
          .select(sea.id);

      await container
          .read(slotAccentControllerProvider(Brightness.dark).notifier)
          .select(blue);

      expect(container.read(accentControllerProvider), AccentSettings.neutral);
      expect(
        container.read(customThemesControllerProvider).single.colors.accent,
        resolveAccent(blue, AppColors.dark).fill,
      );
      expect(
        container
            .read(slotAccentControllerProvider(Brightness.dark))
            .resembles(blue),
        isTrue,
      );
    });

    test('the accent of a built-in theme is the shared one', () async {
      const green = AccentSettings(hue: 150, saturation: 0.55);
      await container
          .read(slotAccentControllerProvider(Brightness.light).notifier)
          .select(green);

      expect(container.read(accentControllerProvider), green);
    });

    test('a previewed accent is kept though the slot changed since', () async {
      const blue = AccentSettings(hue: 210, saturation: 0.55);
      final fill = resolveAccent(blue, AppColors.dark).fill;
      final slot = container.read(
        themeSlotControllerProvider(Brightness.dark).notifier,
      );
      final accent = container.read(
        slotAccentControllerProvider(Brightness.dark).notifier,
      );
      await container.read(customThemesControllerProvider.notifier).save(sea);
      await slot.select(sea.id);
      Color worn() =>
          container.read(customThemesControllerProvider).single.colors.accent;

      accent.preview(blue);
      expect(worn(), fill);
      container.dispose();
      container = await build();
      expect(worn(), sea.colors.accent, reason: 'stored by the preview');

      final again = container.read(
        slotAccentControllerProvider(Brightness.dark).notifier,
      )..preview(blue);
      await container
          .read(themeSlotControllerProvider(Brightness.dark).notifier)
          .select(BuiltInTheme.dark.name);
      await again.keep();
      container.dispose();

      container = await build();
      expect(worn(), fill);
      expect(container.read(accentControllerProvider), AccentSettings.neutral);
    });
  });

  group('the night mode the platform keeps', () {
    test('each mode chosen reaches it, the system one as none', () async {
      final modes = container.read(themeModeControllerProvider.notifier);

      await modes.select(ThemeMode.dark);
      expect(system.kept, (mode: Brightness.dark));
      await modes.select(ThemeMode.light);
      expect(system.kept, (mode: Brightness.light));
      await modes.select(ThemeMode.system);
      expect(system.kept, (mode: null));
    });

    test('a theme that turns the mode turns it there too', () async {
      await container
          .read(themeModeControllerProvider.notifier)
          .select(ThemeMode.dark);
      await container
          .read(themeSlotControllerProvider(Brightness.light).notifier)
          .select(BuiltInTheme.light.name);

      expect(system.kept, (mode: Brightness.light));
    });

    test('a start hands over the stored mode', () async {
      await container
          .read(themeModeControllerProvider.notifier)
          .select(ThemeMode.dark);
      container.dispose();

      container = await build();
      expect(system.kept, isNull);
      await container.read(themeModeControllerProvider.notifier).apply();
      expect(system.kept, (mode: Brightness.dark));
    });

    test('a refusal keeps the choice', () async {
      system.refusal = const PlatformFailure(PlatformFailureReason.callFailed);

      await container
          .read(themeModeControllerProvider.notifier)
          .select(ThemeMode.dark);
      container.dispose();

      container = await build();
      expect(container.read(themeModeControllerProvider), ThemeMode.dark);
    });
  });

  group('the mark', () {
    Future<void> select(AppMarkSettings settings) =>
        container.read(appMarkControllerProvider.notifier).select(settings);

    test('the choice survives a restart of the container', () async {
      final own = IconGradient(const <int>[0x112233, 0x445566]);
      await select(
        AppMarkSettings(
          mark: AppIconMark.aurora,
          backdrop: AppIconBackdrop.light,
          custom: own,
          useCustom: true,
        ),
      );
      container.dispose();

      container = await build();
      final restored = container.read(appMarkControllerProvider);
      expect(restored.mark, AppIconMark.aurora);
      expect(restored.backdrop, AppIconBackdrop.light);
      expect(restored.custom, own);
      expect(restored.useCustom, isTrue);
    });

    test(
      'a drawing that finishes late does not stand for the newer mark',
      () async {
        final window = FakeDesktopWindow();
        container.dispose();
        container = await build(window: window);
        icons.pathOf = (settings) => settings.mark.name;
        final first = Completer<void>();
        icons.held = first;

        final older = select(const AppMarkSettings(mark: AppIconMark.fire));
        while (icons.drawn.isEmpty) {
          await Future<void>.delayed(Duration.zero);
        }
        final newer = select(const AppMarkSettings(mark: AppIconMark.ice));
        first.complete();
        await Future.wait([older, newer]);

        expect(icons.drawn.map((settings) => settings.mark), [
          AppIconMark.fire,
          AppIconMark.ice,
        ]);
        expect(window.icons, [AppIconMark.ice.name]);
      },
      skip: Platform.isWindows ? null : 'the window icon is drawn on Windows',
    );

    test(
      'a mark restored beneath it is applied, an unchanged one is not',
      () async {
        final before = container.read(appMarkControllerProvider);
        await container
            .read(sharedPreferencesProvider)
            .setString(
              appMarkPreferenceKey,
              const AppMarkSettings(mark: AppIconMark.ice).encode(),
            );
        container.read(lookPreferencesProvider.notifier).reread();
        final marks = container.read(appMarkControllerProvider.notifier);

        await marks.applySince(before);
        await marks.applySince(container.read(appMarkControllerProvider));

        expect(icons.drawn.map((settings) => settings.mark), [AppIconMark.ice]);
      },
      skip: Platform.isWindows ? null : 'the window icon is drawn on Windows',
    );

    test('a mark with no palette still redraws the window icon', () async {
      await select(const AppMarkSettings(mark: AppIconMark.silhouette));
      expect(icons.drawn, hasLength(1));

      await select(const AppMarkSettings(mark: AppIconMark.legacy));
      expect(icons.drawn.last.mark, AppIconMark.legacy);
      expect(icons.drawn, hasLength(2));
    }, skip: Platform.isWindows ? null : 'the window icon is drawn on Windows');
  });
}

final class _RecordingWindowIcon extends WindowIcon {
  final List<AppMarkSettings> drawn = <AppMarkSettings>[];

  /// Holds the next drawing until it is completed.
  Completer<void>? held;

  /// Null keeps the window out of it.
  String Function(AppMarkSettings settings)? pathOf;

  @override
  Future<String?> write(
    AppMarkSettings settings, {
    required Brightness brightness,
  }) async {
    drawn.add(settings);
    final hold = held;
    held = null;
    if (hold != null) await hold.future;
    return pathOf?.call(settings);
  }
}

final class _NightModeSystem extends SystemChannelDefaults {
  /// Null until a mode is handed over.
  ({Brightness? mode})? kept;

  AppFailure? refusal;

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<bool> setNightMode(Brightness? brightness) async {
    final failure = refusal;
    if (failure != null) throw failure;
    kept = (mode: brightness);
    return true;
  }
}
