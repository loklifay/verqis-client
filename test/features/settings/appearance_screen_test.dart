import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/desktop/desktop_providers.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/app_icon.dart';
import 'package:verqis_client/app/theme/accent.dart';
import 'package:verqis_client/shared/widgets/accent_sliders.dart';
import 'package:verqis_client/app/theme/app_themes.dart';
import 'package:verqis_client/domain/settings/glass_look.dart';
import 'package:verqis_client/domain/settings/haze_look.dart';
import 'package:verqis_client/app/theme/custom_font_providers.dart';
import 'package:verqis_client/app/theme/icon_gradient.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/wallpaper_providers.dart';
import 'package:verqis_client/data/desktop/window_icon.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:verqis_client/data/wallpaper/wallpaper_picture.dart';
import 'package:verqis_client/features/settings/app_mark_section.dart';
import 'package:verqis_client/features/settings/appearance_screen.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/features/home/connect_button.dart';
import 'package:verqis_client/features/home/connect_button_face.dart';
import 'package:verqis_client/domain/settings/connect_button_skin.dart';
import 'package:verqis_client/features/icons/icon_images_providers.dart';
import 'package:verqis_client/features/settings/connect_button_look_providers.dart';
import 'package:verqis_client/features/home/home_stage.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/shared/format/session_duration.dart';

import '../../data/config/config_fixtures.dart';

import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/shared/widgets/wallpaper_backdrop.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/settings/field_style.dart';
import 'package:verqis_client/domain/settings/switch_style.dart';
import 'package:verqis_client/features/settings/field_style_providers.dart';
import 'package:verqis_client/features/settings/switch_style_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/share/fake_file_exchange.dart';
import '../../data/storage/memory_file_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late ProviderContainer container;
  late AppLocalizations l10n;
  late FakeFileExchange files;
  late MemoryFileStore fonts;
  late MemoryFileStore wallpapers;
  late FakeTunnelChannel channel;
  late _WidgetChannel system;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    files = FakeFileExchange();
    fonts = MemoryFileStore();
    wallpapers = MemoryFileStore();
    channel = FakeTunnelChannel();
    system = _WidgetChannel();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        windowIconProvider.overrideWithValue(const _NoWindowIcon()),
        fileExchangeProvider.overrideWithValue(files),
        systemChannelProvider.overrideWithValue(system),
        ...TestStores(font: fonts, wallpaper: wallpapers).overrides,
        // The real ones dial out on the real clock and their retries outlive it.
        ...TestService(channel: channel).overrides,
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  AppMarkSettings mark() => container.read(appMarkControllerProvider);

  Future<void> pumpAppearance(WidgetTester tester, [Size? size]) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size ?? const Size(360, 2800);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.appearance);
    await tester.pumpAndSettle();
  }

  Future<void> openMarks(WidgetTester tester) async {
    final section = find.text(markLabel(l10n, mark()));
    await tester.ensureVisible(section);
    await tester.pumpAndSettle();
    await tester.tap(section);
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String tooltip) async {
    final button = find.byTooltip(tooltip);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  /// The generator can end below the view: its height is the platform's.
  Future<void> usePalette(WidgetTester tester) async {
    final button = find.text(l10n.appearanceAppIconUsePalette);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> openGenerator(WidgetTester tester) async {
    await openMarks(tester);
    final custom = find.byTooltip(l10n.appearanceAppIconCustom);
    await tester.ensureVisible(custom);
    await tester.pumpAndSettle();
    await tester.tap(custom);
    await tester.pumpAndSettle();
  }

  testWidgets('the switches row names the skin worn and opens its screen', (
    tester,
  ) async {
    await container
        .read(switchStyleControllerProvider.notifier)
        .setSkin(SwitchSkin.thread);
    await pumpAppearance(tester);

    final row = find.text(l10n.appearanceSwitches);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(find.text(l10n.switchStyleThread), findsOneWidget);

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(container.read(routerProvider).state.uri.path, AppRoutes.switchLook);
  });

  testWidgets('the fields row opens the looks, and a pick takes at once', (
    tester,
  ) async {
    await pumpAppearance(tester);

    final row = find.text(l10n.appearanceFields);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(find.text(l10n.fieldStylePlate), findsOneWidget);

    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.fieldStyleRow));
    await tester.pumpAndSettle();

    expect(container.read(fieldStyleControllerProvider), FieldStyle.row);
  });

  testWidgets('the section says what is set without being opened', (
    tester,
  ) async {
    await pumpAppearance(tester);

    expect(find.text(l10n.appearanceAppIcon), findsOneWidget);
    expect(
      find.text(markName(l10n, defaultAppIconMark)),
      findsOneWidget,
      reason: 'the section does not say which mark is set',
    );
    expect(find.byTooltip(markName(l10n, AppIconMark.aurora)), findsNothing);
  });

  testWidgets('every mark is offered once it is opened', (tester) async {
    await pumpAppearance(tester);
    await openMarks(tester);

    for (final variant in AppIconMark.values) {
      expect(
        find.byTooltip(markName(l10n, variant)),
        findsOneWidget,
        reason: '${variant.name} is not offered',
      );
    }
  });

  testWidgets('the tiles carry no captions', (tester) async {
    await pumpAppearance(tester);
    await openMarks(tester);

    for (final variant in AppIconMark.values) {
      if (variant == mark().mark) continue;
      expect(
        find.text(markName(l10n, variant)),
        findsNothing,
        reason: '${variant.name} is captioned',
      );
    }
  });

  testWidgets('choosing a mark is what the setting keeps', (tester) async {
    await pumpAppearance(tester);
    await openMarks(tester);

    await tester.tap(find.byTooltip(markName(l10n, AppIconMark.aurora)));
    await tester.pumpAndSettle();

    expect(mark().mark, AppIconMark.aurora);
    expect(mark().useCustom, isFalse);
    expect(mark().palette, iconGradientPresets['aurora']);
  });

  testWidgets('a chosen interface scale is what the setting keeps', (
    tester,
  ) async {
    await pumpAppearance(tester);
    final step = find.text(l10n.appearanceInterfaceScaleValue(150));
    await tester.ensureVisible(step);
    await tester.pumpAndSettle();

    await tester.tap(step);
    await tester.pumpAndSettle();

    expect(container.read(interfaceScaleControllerProvider), 150);
  });

  testWidgets('the window buttons are placed and drawn as the tiles say', (
    tester,
  ) async {
    await pumpAppearance(tester);
    expect(
      container.read(windowButtonsPlacementControllerProvider),
      WindowButtonsPlacement.left,
    );

    for (final label in [
      l10n.appearanceWindowButtonsRight,
      l10n.appearanceWindowButtonsIcons,
    ]) {
      final tile = find.text(label);
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }

    expect(
      container.read(windowButtonsPlacementControllerProvider),
      WindowButtonsPlacement.right,
    );
    expect(
      container.read(windowButtonsStyleControllerProvider),
      WindowButtonsStyle.icons,
    );
  });

  group('the theme', () {
    Brightness worn(WidgetTester tester) =>
        Theme.of(tester.element(find.byType(AppearanceScreen))).brightness;

    String basedOnLight() =>
        l10n.appearanceThemeBasedOn(l10n.appearanceThemeLight);

    String lightCopy() =>
        l10n.appearanceThemeCopyName(l10n.appearanceThemeLight);

    Future<void> create(WidgetTester tester, String item) async {
      final add = find.text(l10n.appearanceThemeNew);
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    testWidgets('the mode is one row of icons and a press wears it', (
      tester,
    ) async {
      await pumpAppearance(tester);
      expect(worn(tester), Brightness.light);

      await tester.tap(find.byTooltip(l10n.appearanceThemeDark));
      await tester.pump();
      expect(
        find.byType(CustomPaint),
        findsWidgets,
        reason: 'the old theme stands over the new one while the circle grows',
      );
      await tester.pumpAndSettle();

      expect(container.read(themeModeControllerProvider), ThemeMode.dark);
      expect(worn(tester), Brightness.dark);
    });

    testWidgets('a dark theme chosen under the light mode is worn at once', (
      tester,
    ) async {
      await pumpAppearance(tester);
      await tester.tap(find.byTooltip(l10n.appearanceThemeLight));
      await tester.pumpAndSettle();

      await tester.tap(find.text(l10n.appearanceThemeBlack));
      await tester.pumpAndSettle();

      expect(
        container.read(themeSlotControllerProvider(Brightness.dark)),
        BuiltInTheme.black.name,
      );
      expect(container.read(themeModeControllerProvider), ThemeMode.dark);
      expect(
        tester.element(find.byType(AppearanceScreen)).colors.background,
        AppColors.oled.background,
      );
    });

    testWidgets('a new theme starts from the one chosen and opens to edit', (
      tester,
    ) async {
      await pumpAppearance(tester);

      await create(
        tester,
        l10n.appearanceThemeBasedOn(l10n.appearanceThemeBlack),
      );

      final theme = container.read(customThemesControllerProvider).single;
      expect(find.text(l10n.appearanceThemeEditor), findsWidgets);
      expect(
        theme.name,
        l10n.appearanceThemeCopyName(l10n.appearanceThemeBlack),
      );
      expect(theme.colors.background, AppColors.oled.background);
      expect(
        container.read(themeSlotControllerProvider(Brightness.dark)),
        theme.id,
      );
    });

    testWidgets('own themes stand apart, each marked and worn in its slot', (
      tester,
    ) async {
      await pumpAppearance(tester);
      expect(find.text(l10n.appearanceThemesOwn), findsOneWidget);
      await create(tester, basedOnLight());
      container.read(routerProvider).go(AppRoutes.appearance);
      await tester.pumpAndSettle();

      final own = find.text(lightCopy());
      expect(
        tester.getTopLeft(own).dy,
        greaterThan(tester.getTopLeft(find.text(l10n.appearanceThemesOwn)).dy),
      );
      expect(
        find.descendant(
          of: find.ancestor(of: own, matching: find.byType(Column)).first,
          matching: find.byIcon(AppIcons.themeLight),
        ),
        findsOneWidget,
      );
      expect(find.text(l10n.appearanceThemeNew), findsOneWidget);

      final theme = container.read(customThemesControllerProvider).single;
      expect(
        container.read(themeSlotControllerProvider(Brightness.light)),
        theme.id,
      );
    });

    testWidgets('a colour entered in the editor is what the theme keeps', (
      tester,
    ) async {
      await pumpAppearance(tester);
      await create(tester, basedOnLight());

      await tester.tap(find.text(l10n.appearanceRoleTextMuted));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(AppTextField, l10n.appearanceHex),
        '#F0F0F0',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(
        container.read(customThemesControllerProvider).single.colors.textMuted,
        const Color(0xFFF0F0F0),
      );
      expect(find.textContaining('Low contrast'), findsNWidgets(2));
    });

    group('the name in the editor', () {
      List<String> stored() => [
        for (final entry in jsonDecode(
          container
              .read(sharedPreferencesProvider)
              .getString(customThemesPreferenceKey)!,
        ) as List<Object?>)
          (entry! as Map<String, Object?>)['name']! as String,
      ];

      Future<void> type(WidgetTester tester, String name) async {
        await tester.enterText(
          find.widgetWithText(AppTextField, l10n.appearanceThemeName),
          name,
        );
        await tester.pumpAndSettle();
      }

      testWidgets('is shown as typed and stored on Enter', (tester) async {
        await pumpAppearance(tester);
        await create(tester, basedOnLight());

        await type(tester, 'Dawn');

        expect(
          container.read(customThemesControllerProvider).single.name,
          'Dawn',
        );
        expect(stored(), [lightCopy()]);

        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(stored(), ['Dawn']);
      });

      testWidgets('is stored as the focus moves on', (tester) async {
        await pumpAppearance(tester);
        await create(tester, basedOnLight());

        await type(tester, 'Dawn');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();

        expect(stored(), ['Dawn']);
      });

      testWidgets('is stored as the screen is left', (tester) async {
        await pumpAppearance(tester);
        await create(tester, basedOnLight());

        await type(tester, 'Dawn');
        container.read(routerProvider).go(AppRoutes.appearance);
        await tester.pumpAndSettle();

        expect(stored(), ['Dawn']);
      });

      testWidgets('goes along with a colour picked before it is stored', (
        tester,
      ) async {
        await pumpAppearance(tester);
        await create(tester, basedOnLight());

        await type(tester, 'Dawn');
        await tester.tap(find.text(l10n.appearanceRoleTextMuted));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(AppTextField, l10n.appearanceHex),
          '#F0F0F0',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        final theme = container.read(customThemesControllerProvider).single;
        expect(theme.name, 'Dawn');
        expect(theme.colors.textMuted, const Color(0xFFF0F0F0));
        expect(stored(), ['Dawn']);
      });
    });

    testWidgets('a copy of Glass keeps its glass, and the editor tunes it', (
      tester,
    ) async {
      await pumpAppearance(tester);
      final add = find.text(l10n.appearanceThemeNew);
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(l10n.appearanceThemeBasedOn(l10n.appearanceThemeGlassBlack)),
      );
      await tester.pumpAndSettle();

      CustomTheme theme() =>
          container.read(customThemesControllerProvider).single;
      expect(theme().colors.background, AppColors.oled.background);
      expect(theme().glass, const GlassLook());

      final acrylic = find.text(l10n.glassRecipeAcrylic);
      await tester.ensureVisible(acrylic);
      await tester.pumpAndSettle();
      await tester.tap(acrylic);
      await tester.pumpAndSettle();
      final toasts = find.text(l10n.glassPartToasts);
      await tester.ensureVisible(toasts);
      await tester.pumpAndSettle();
      await tester.tap(toasts);
      await tester.pumpAndSettle();
      expect(
        theme().glass,
        const GlassLook(recipe: GlassRecipe.acrylic)
            .withEdge(GlassPart.toasts, on: false),
      );

      await tester.tap(
        find.widgetWithText(AppSwitchTile, l10n.appearanceThemeGlass),
      );
      await tester.pumpAndSettle();
      expect(theme().glass, isNull);
      expect(find.text(l10n.glassRecipeAcrylic), findsNothing);
    });

    testWidgets('a background taken across offers the theme to its new slot', (
      tester,
    ) async {
      await pumpAppearance(tester);
      await create(tester, basedOnLight());
      expect(find.text(l10n.appearanceThemeMovedDark), findsNothing);

      await tester.tap(find.text(l10n.appearanceRoleBackground));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(AppTextField, l10n.appearanceHex),
        '#101010',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();

      final theme = container.read(customThemesControllerProvider).single;
      expect(
        container.read(themeSlotControllerProvider(Brightness.dark)),
        isNot(theme.id),
        reason: 'the dark slot keeps its choice until asked',
      );
      final apply = find.widgetWithText(AppButton, l10n.commonApply);
      expect(find.text(l10n.appearanceThemeMovedDark), findsOneWidget);

      await tester.ensureVisible(apply);
      await tester.tap(apply);
      await tester.pumpAndSettle();

      expect(
        container.read(themeSlotControllerProvider(Brightness.dark)),
        theme.id,
      );
      expect(find.text(l10n.appearanceThemeMovedDark), findsNothing);
    });

    testWidgets('a theme saved to a file comes back in from it', (
      tester,
    ) async {
      await pumpAppearance(tester);
      await create(tester, basedOnLight());
      container.read(routerProvider).go(AppRoutes.appearance);
      await tester.pumpAndSettle();

      await tester.longPress(find.text(lightCopy()));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.commonSaveToFile));
      await tester.pumpAndSettle();
      files.pickedText = files.saved.single.text;
      await create(tester, l10n.appearanceThemeFromFile);

      final themes = container.read(customThemesControllerProvider);
      expect(files.saved.single.fileName, '${lightCopy()}.verqis-theme');
      expect(themes, hasLength(2));
      expect(themes.last.name, '${lightCopy()} 2');
      expect(
        ThemeRole.values.map((role) => role.of(themes.last.colors)),
        ThemeRole.values.map((role) => role.of(themes.first.colors)),
      );
    });

    testWidgets('a theme whose text cannot be made out is kept but put on only '
        'when asked', (tester) async {
      final white = AppColors.light.background;
      files.pickedText = encodeThemeFile(
        CustomTheme(
          id: 'x',
          name: 'Blank',
          colors: AppColors.light.copyWith(textPrimary: white),
        ),
      );
      await pumpAppearance(tester);
      final before = container.read(
        themeSlotControllerProvider(Brightness.light),
      );
      final add = find.text(l10n.appearanceThemeNew);
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.appearanceThemeFromFile));
      await tester.pump();
      await tester.pump();

      final theme = container.read(customThemesControllerProvider).single;
      expect(
        container.read(themeSlotControllerProvider(Brightness.light)),
        before,
      );
      final toast = container.read(toastQueueProvider).visible.single;
      expect(toast.title, l10n.appearanceThemeIllegible);
      expect(toast.actionLabel, l10n.commonApply);

      toast.onAction?.call();
      await tester.pump();
      expect(
        container.read(themeSlotControllerProvider(Brightness.light)),
        theme.id,
      );
    });

    testWidgets('a file that is no theme is refused and says why', (
      tester,
    ) async {
      files.pickedText = 'vpn://AAAA';
      await pumpAppearance(tester);

      final add = find.text(l10n.appearanceThemeNew);
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.appearanceThemeFromFile));
      await tester.pump();
      await tester.pump();

      expect(container.read(customThemesControllerProvider), isEmpty);
      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        [l10n.appearanceThemeInvalid],
      );
    });
  });

  group('the generator', () {
    testWidgets('starts with the palette in use and applies what it built', (
      tester,
    ) async {
      await pumpAppearance(tester);
      await openGenerator(tester);

      await usePalette(tester);

      expect(mark().useCustom, isTrue);
      expect(mark().custom, isNotNull);
      expect(mark().palette, mark().custom);
      expect(mark().mark, defaultAppIconMark);
    });

    testWidgets('a stop can be added and taken away between two and five', (
      tester,
    ) async {
      await pumpAppearance(tester);
      await openGenerator(tester);

      Finder stop(int number) =>
          find.bySemanticsLabel(l10n.appearanceAppIconPoint(number));

      // The draft starts from the palette in use, which is the default mark's.
      final stops = defaultAppIconMark.gradient?.colours.length ?? 2;
      expect(stop(stops), findsOneWidget);
      expect(stop(stops + 1), findsNothing);

      for (var count = stops + 1; count <= maxPaletteColours; count++) {
        await tester.tap(find.byTooltip(l10n.appearanceAppIconAddPoint));
        await tester.pumpAndSettle();
        expect(stop(count), findsOneWidget);
      }
      expect(
        find.byTooltip(l10n.appearanceAppIconAddPoint),
        findsNothing,
        reason: 'a sixth stop was offered',
      );

      await usePalette(tester);
      expect(mark().custom!.colours, hasLength(maxPaletteColours));

      for (var count = maxPaletteColours; count > minPaletteColours; count--) {
        await tester.tap(find.byTooltip(l10n.appearanceAppIconRemovePoint));
        await tester.pumpAndSettle();
      }
      expect(
        find.byTooltip(l10n.appearanceAppIconRemovePoint),
        findsNothing,
        reason: 'a palette of one was offered',
      );
    });

    testWidgets('a colour can be typed in instead of dragged to', (
      tester,
    ) async {
      await pumpAppearance(tester);
      await openGenerator(tester);

      final field = find.descendant(
        of: find.byType(AppMarkSection),
        matching: find.byType(TextField),
      );
      expect(field, findsOneWidget, reason: 'the section has one field');

      await tester.enterText(field, '#0AF');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await usePalette(tester);

      // The short form of every stylesheet, written back out in full.
      expect(mark().custom!.colours.first, 0x00AAFF);
      expect(find.text('#00AAFF'), findsOneWidget);
    });

    testWidgets('text that is not a colour is refused and changes nothing', (
      tester,
    ) async {
      await pumpAppearance(tester);
      await openGenerator(tester);

      final field = find.descendant(
        of: find.byType(AppMarkSection),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '#12345');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(find.text(l10n.appearanceHexInvalid), findsOneWidget);
      await tester.ensureVisible(find.text(l10n.appearanceAppIconUsePalette));
      await tester.pumpAndSettle();
      await usePalette(tester);
      expect(mark().custom, defaultAppIconMark.gradient);
    });

    testWidgets('a palette can be asked for instead of built', (tester) async {
      await pumpAppearance(tester);
      await openGenerator(tester);

      await usePalette(tester);
      final built = mark().custom!;

      await tester.tap(find.byTooltip(l10n.appearanceAppIconRandom));
      await tester.pumpAndSettle();
      await usePalette(tester);

      expect(mark().custom, isNot(built));
      expect(mark().custom!.colours, hasLength(built.colours.length));
    });

    testWidgets('a colour taken to grey and back keeps its hue', (
      tester,
    ) async {
      await pumpAppearance(tester);
      await openGenerator(tester);

      final field = find.descendant(
        of: find.byType(AppMarkSection),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '#00AAFF');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      // The accent above the section has a track with the same name on it.
      final track = tester.getRect(
        find.descendant(
          of: find.byType(AppMarkSection),
          matching: find.bySemanticsLabel(l10n.appearanceSaturation),
        ),
      );
      await tester.tapAt(Offset(track.left + 2, track.center.dy));
      await tester.pumpAndSettle();
      await tester.tapAt(Offset(track.right - 2, track.center.dy));
      await tester.pumpAndSettle();

      await usePalette(tester);

      expect(mark().custom!.colours.first, 0x00AAFF);
    });

    testWidgets('it stands behind the pipette and nowhere else', (
      tester,
    ) async {
      await pumpAppearance(tester);
      await openMarks(tester);

      expect(find.text(l10n.appearanceAppIconCustom), findsNothing);
      expect(find.text(l10n.appearanceAppIconUsePalette), findsNothing);

      await tester.tap(find.byTooltip(l10n.appearanceAppIconCustom));
      await tester.pumpAndSettle();

      expect(find.text(l10n.appearanceAppIconUsePalette), findsOneWidget);
    });

    testWidgets('opening it wears nothing', (tester) async {
      await pumpAppearance(tester);
      await openGenerator(tester);

      await press(tester, l10n.appearanceAppIconRandom);

      expect(mark().useCustom, isFalse);
      expect(mark().custom, isNull);
      expect(mark().mark, defaultAppIconMark);
    });

    testWidgets('a mark chosen again before applying changes nothing', (
      tester,
    ) async {
      await pumpAppearance(tester);
      await openGenerator(tester);
      await press(tester, l10n.appearanceAppIconRandom);

      await press(tester, markName(l10n, defaultAppIconMark));

      expect(mark(), const AppMarkSettings());
      expect(find.text(l10n.appearanceAppIconUsePalette), findsNothing);
    });

    testWidgets('one colour and a count is the other way to a palette', (
      tester,
    ) async {
      await pumpAppearance(tester);
      await openGenerator(tester);

      await tester.tap(find.text(l10n.appearanceAppIconFromColour));
      await tester.pumpAndSettle();

      expect(find.text(l10n.appearanceAppIconTones), findsOneWidget);
      expect(
        find.bySemanticsLabel(l10n.appearanceAppIconPoint(1)),
        findsNothing,
      );

      await tester.tap(find.text('4'));
      await tester.pumpAndSettle();
      await usePalette(tester);

      expect(mark().custom!.colours, hasLength(4));
      expect(mark().custom!.colours.toSet(), hasLength(4));
    });
  });

  group('the interface font', () {
    /// Not settled: a toast's countdown keeps frames coming until it is gone.
    Future<void> choose(WidgetTester tester) async {
      await tester.ensureVisible(find.text(l10n.appearanceFontChoose));
      await tester.tap(find.text(l10n.appearanceFontChoose));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }

    String? family(WidgetTester tester) => tester
        .element(find.text(l10n.appearanceFontChoose))
        .typography
        .body
        .fontFamily;

    testWidgets('a chosen file sets the text and outlives a restart', (
      tester,
    ) async {
      files.pickedBytes = File('assets/fonts/JetBrainsMono-Regular.ttf')
          .readAsBytesSync();
      await pumpAppearance(tester);
      expect(family(tester), 'Inter');

      await choose(tester);
      await tester.pumpAndSettle();

      expect(find.text('JetBrains Mono'), findsOneWidget);
      expect(family(tester), startsWith('VerqisInterfaceFont'));
      expect(fonts.bytes, files.pickedBytes);

      container.invalidate(customFontControllerProvider);
      final restarted = await tester.runAsync(
        () => container.read(customFontControllerProvider.future),
      );
      expect(restarted?.name, 'JetBrains Mono');
      await tester.pumpAndSettle();

      await tester.tap(find.text(l10n.appearanceFontReset));
      await tester.pumpAndSettle();

      expect(family(tester), 'Inter');
      expect(fonts.bytes, isNull);
      expect(find.text(l10n.appearanceFontReset), findsNothing);
    });

    testWidgets('a file that is no font is refused and says why', (
      tester,
    ) async {
      files.pickedBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
      await pumpAppearance(tester);

      await choose(tester);

      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        [l10n.failureFileNotAFont],
      );
      expect(family(tester), 'Inter');
      expect(fonts.bytes, isNull);
    });
  });
  group('the wallpaper', () {
    Future<void> choose(WidgetTester tester, Uint8List picture) async {
      await tester.runAsync(
        () => container.read(wallpaperControllerProvider.notifier).use(picture),
      );
    }

    Finder preview() => find.descendant(
      of: find.byType(WallpaperBackdrop),
      matching: find.byType(Image),
    );

    /// The picture is worn by the home screen, not by the settings for it.
    Future<void> onHome(WidgetTester tester, void Function() check) async {
      container.read(routerProvider).go(AppRoutes.home);
      await tester.pumpAndSettle();
      check();
      container.read(routerProvider).go(AppRoutes.appearance);
      await tester.pumpAndSettle();
    }

    /// Decoding and encoding run on the engine's real clock.
    Future<void> waitFor(WidgetTester tester, bool Function() done) async {
      for (var turn = 0; turn < 50 && !done(); turn++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
    }

    Future<void> unfold(WidgetTester tester) async {
      final advanced = find.text(l10n.commonAdvanced);
      await tester.ensureVisible(advanced);
      await tester.pumpAndSettle();
      await tester.tap(advanced);
      await tester.pumpAndSettle();
    }

    Finder framing() => find.byWidgetPredicate(
      (widget) =>
          widget is Semantics &&
          widget.properties.label == l10n.wallpaperFrameHint,
    );

    Future<(int, int)> sizeOf(WidgetTester tester, Uint8List png) async =>
        (await tester.runAsync(() async {
          final image = (await (await ui.instantiateImageCodec(
            png,
          )).getNextFrame()).image;
          return (image.width, image.height);
        }))!;

    testWidgets('a chosen file is framed before it is kept', (tester) async {
      files.pickedPictures = [File('assets/flags/ad.png').readAsBytesSync()];
      await pumpAppearance(tester);

      await tester.ensureVisible(find.text(l10n.appearanceWallpaperPicture));
      await tester.tap(find.text(l10n.appearanceWallpaperPicture));
      await waitFor(tester, () => framing().evaluate().isNotEmpty);
      // The dialog rises into place, and frames never settle while it is open.
      await tester.pump(const AppMotion().sheet);
      expect(wallpapers.bytes, isNull, reason: 'kept before it was framed');

      await tester.tapAt(tester.getTopLeft(framing()) + const Offset(4, 4));
      await tester.pump();
      await tester.tap(find.text(l10n.commonApply));
      await waitFor(tester, () => wallpapers.bytes != null);
      await tester.pumpAndSettle();

      final focus = container.read(wallpaperFocusControllerProvider);
      expect(focus.x, lessThan(0.2));
      expect(focus.y, lessThan(0.2));
      await onHome(tester, () => expect(preview(), findsOneWidget));
    });

    testWidgets('a dismissed framing keeps nothing', (tester) async {
      files.pickedPictures = [File('assets/flags/ad.png').readAsBytesSync()];
      await pumpAppearance(tester);

      await tester.ensureVisible(find.text(l10n.appearanceWallpaperPicture));
      await tester.tap(find.text(l10n.appearanceWallpaperPicture));
      await waitFor(tester, () => framing().evaluate().isNotEmpty);
      // The dialog rises into place, and frames never settle while it is open.
      await tester.pump(const AppMotion().sheet);
      await tester.tap(find.text(l10n.commonCancel));
      await tester.pumpAndSettle();

      expect(wallpapers.bytes, isNull);
      await onHome(tester, () => expect(preview(), findsNothing));
    });

    testWidgets('a hidden picture is read and worn once it is chosen again', (
      tester,
    ) async {
      final kept = File('assets/flags/ad.png').readAsBytesSync();
      wallpapers.bytes = kept;
      files.pickFailure = const FileFailure(FileFailureReason.tooLarge);
      await container
          .read(sharedPreferencesProvider)
          .setBool('appearance.wallpaper', true);
      await container
          .read(wallpaperKindControllerProvider.notifier)
          .select(WallpaperKind.blobs);
      await pumpAppearance(tester);
      expect(wallpapers.reads, 0);

      await tester.ensureVisible(find.text(l10n.appearanceWallpaperPicture));
      await tester.tap(find.text(l10n.appearanceWallpaperPicture));
      await tester.pumpAndSettle();

      expect(container.read(shownWallpaperProvider), same(kept));
      expect(
        container.read(toastQueueProvider).visible,
        isEmpty,
        reason: 'a file was asked for',
      );
      expect(find.text(l10n.appearanceWallpaperFrame), findsOneWidget);
    });

    testWidgets('framing again turns the kept picture', (tester) async {
      await choose(tester, File('assets/flags/ad.png').readAsBytesSync());
      final before = await sizeOf(tester, wallpapers.bytes!);
      await pumpAppearance(tester);

      await tester.ensureVisible(find.text(l10n.appearanceWallpaperFrame));
      await tester.tap(find.text(l10n.appearanceWallpaperFrame));
      await waitFor(tester, () => framing().evaluate().isNotEmpty);
      // The dialog rises into place, and frames never settle while it is open.
      await tester.pump(const AppMotion().sheet);
      await tester.tap(find.byTooltip(l10n.wallpaperFrameRotate));
      await tester.pump();
      final turned = wallpapers.bytes;
      await tester.tap(find.text(l10n.commonApply));
      await waitFor(tester, () => wallpapers.bytes != turned);
      await tester.pumpAndSettle();

      expect(await sizeOf(tester, wallpapers.bytes!), (before.$2, before.$1));
    });

    testWidgets('shows only the choice until a picture is chosen', (
      tester,
    ) async {
      await pumpAppearance(tester);

      expect(find.text(l10n.appearanceWallpaperPicture), findsOneWidget);
      expect(find.text(l10n.appearanceWallpaperChoose), findsNothing);
      expect(find.text(l10n.appearanceWallpaperFade), findsNothing);
      expect(find.text(l10n.appearanceWallpaperBlur), findsNothing);
    });

    testWidgets(
      'a screen keeps its place while the wallpaper or glass changes',
      (tester) async {
        await container
            .read(themeModeControllerProvider.notifier)
            .select(ThemeMode.dark);
        await container
            .read(themeSlotControllerProvider(Brightness.dark).notifier)
            .select(BuiltInTheme.glassBlack.name);
        await pumpAppearance(tester, const Size(360, 800));
        final blobs = find.text(l10n.appearanceWallpaperBlobs);
        final none = find.text(l10n.appearanceWallpaperNone);
        await tester.ensureVisible(none);
        await tester.ensureVisible(blobs);
        await tester.pumpAndSettle();
        double offset() => tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .pixels;
        final before = offset();
        expect(before, greaterThan(0));

        await tester.tap(blobs);
        await tester.pumpAndSettle();
        expect(offset(), before);
        expect(
          container.read(wallpaperKindControllerProvider),
          WallpaperKind.blobs,
        );

        await tester.ensureVisible(none);
        await tester.pumpAndSettle();
        final reached = offset();
        await tester.tap(none);
        await tester.pumpAndSettle();
        expect(offset(), reached);
        expect(
          container.read(wallpaperKindControllerProvider),
          WallpaperKind.none,
        );

        await container
            .read(themeSlotControllerProvider(Brightness.dark).notifier)
            .select(BuiltInTheme.black.name);
        await tester.pumpAndSettle();
        expect(offset(), reached);
      },
    );

    testWidgets('blobs are chosen without a picture and worn at home', (
      tester,
    ) async {
      await pumpAppearance(tester);

      await tester.ensureVisible(find.text(l10n.appearanceWallpaperBlobs));
      await tester.tap(find.text(l10n.appearanceWallpaperBlobs));
      await tester.pumpAndSettle();
      expect(find.text(l10n.appearanceWallpaperFade), findsNothing);
      expect(find.text(l10n.appearanceBlobToneShades), findsNothing);

      await unfold(tester);
      expect(find.text(l10n.appearanceWallpaperFade), findsOneWidget);
      expect(find.text(l10n.appearanceWallpaperBlur), findsNothing);

      await tester.tap(find.text(l10n.appearanceBlobToneShades));
      await tester.pumpAndSettle();
      expect(container.read(blobToneControllerProvider), BlobTone.shades);
      expect(
        find.text(
          l10n.appearanceBlobPatternValue(1, BlobPatternController.last),
        ),
        findsOneWidget,
      );
      await onHome(
        tester,
        () => expect(
          find.byWidgetPredicate(
            (widget) => widget is CustomPaint && widget.painter is BlobsPainter,
          ),
          findsOneWidget,
        ),
      );
    });

    testWidgets('the haze takes a preset, and the blobs their motion', (
      tester,
    ) async {
      await pumpAppearance(tester);

      await tester.ensureVisible(find.text(l10n.appearanceWallpaperHaze));
      await tester.tap(find.text(l10n.appearanceWallpaperHaze));
      await tester.pumpAndSettle();
      await unfold(tester);
      final vivid = find.text(l10n.hazePresetVivid);
      await tester.ensureVisible(vivid);
      await tester.pumpAndSettle();
      await tester.tap(vivid);
      await tester.pumpAndSettle();
      expect(
        container.read(hazeLookControllerProvider).preset,
        HazePreset.vivid,
      );
      expect(find.text(l10n.hazeSwirl), findsOneWidget);
      expect(find.text(l10n.appearanceBlobsMoving), findsNothing);

      await tester.ensureVisible(find.text(l10n.appearanceWallpaperBlobs));
      await tester.tap(find.text(l10n.appearanceWallpaperBlobs));
      await tester.pumpAndSettle();
      final motion = find.text(l10n.appearanceBlobsMoving);
      await tester.ensureVisible(motion);
      await tester.pumpAndSettle();
      await tester.tap(motion);
      await tester.pump();
      expect(container.read(blobsMovingControllerProvider), isTrue);
    });

    testWidgets('a chosen picture is previewed, blurred and deleted', (
      tester,
    ) async {
      await choose(tester, File('assets/flags/ad.png').readAsBytesSync());
      await pumpAppearance(tester);
      expect(find.text(l10n.appearanceWallpaperFrame), findsOneWidget);

      await unfold(tester);
      expect(find.text(l10n.appearanceWallpaperFadeValue(70)), findsOneWidget);

      await tester.ensureVisible(find.text(l10n.appearanceWallpaperBlur));
      await tester.tap(find.text(l10n.appearanceWallpaperBlur));
      await tester.pumpAndSettle();
      expect(container.read(wallpaperBlurControllerProvider), isTrue);
      await onHome(tester, () {
        expect(preview(), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(WallpaperBackdrop),
            matching: find.byType(ImageFiltered),
          ),
          findsOneWidget,
        );
      });

      await tester.ensureVisible(find.text(l10n.commonDelete));
      await tester.tap(find.text(l10n.commonDelete));
      await tester.pumpAndSettle();

      expect(wallpapers.bytes, isNull);
      expect(find.text(l10n.appearanceWallpaperFade), findsNothing);
      await onHome(tester, () => expect(preview(), findsNothing));
    });

    testWidgets('a deleted picture comes back where it was framed', (
      tester,
    ) async {
      await choose(tester, File('assets/flags/ad.png').readAsBytesSync());
      await tester.runAsync(
        () => container
            .read(wallpaperFocusControllerProvider.notifier)
            .select(const WallpaperFocus(0.2, 0.8)),
      );
      await pumpAppearance(tester);

      await tester.ensureVisible(find.text(l10n.commonDelete));
      await tester.tap(find.text(l10n.commonDelete));
      await tester.pump();
      await waitFor(tester, () => wallpapers.bytes == null);
      // The options fold away rather than vanishing.
      await tester.pump(const AppMotion().connect);
      expect(find.text(l10n.commonAdvanced), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.bySemanticsLabel(l10n.commonUndo));
      await waitFor(
        tester,
        () =>
            container.read(wallpaperKindControllerProvider) ==
            WallpaperKind.picture,
      );
      await tester.pump();
      await tester.pump(const AppMotion().connect);

      expect(wallpapers.bytes, isNotNull);
      expect(
        container.read(wallpaperFocusControllerProvider),
        const WallpaperFocus(0.2, 0.8),
      );
      expect(find.text(l10n.commonAdvanced), findsOneWidget);
    });

    /// Not settled: a toast's countdown keeps frames coming until it is gone.
    testWidgets('a file that is no picture is refused and says why', (
      tester,
    ) async {
      files.pickedPictures = [
        Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]),
      ];
      await pumpAppearance(tester);

      await tester.ensureVisible(find.text(l10n.appearanceWallpaperPicture));
      await tester.tap(find.text(l10n.appearanceWallpaperPicture));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        [l10n.failureFileNotAPicture],
      );
      expect(wallpapers.bytes, isNull);
    });

    testWidgets('a file too large to read says so rather than nothing', (
      tester,
    ) async {
      files.pickFailure = const FileFailure(FileFailureReason.tooLarge);
      await pumpAppearance(tester);

      await tester.ensureVisible(find.text(l10n.appearanceWallpaperPicture));
      await tester.tap(find.text(l10n.appearanceWallpaperPicture));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        [l10n.failureFileTooLarge],
      );
      expect(wallpapers.bytes, isNull);
    });
  });

  group('the connect button', () {
    Future<void> addServer() async {
      final servers = container.read(serversControllerProvider.notifier);
      await servers.add(
        decodeServer(
          id: 'a',
          json: amneziaServerJson(name: 'Berlin'),
        ),
      );
      await servers.activate('a');
    }

    Future<void> openPlacement(WidgetTester tester) async {
      final place = find.text(l10n.appearanceConnectButtonPlace);
      await tester.ensureVisible(place);
      await tester.pumpAndSettle();
      await tester.tap(place);
      await tester.pumpAndSettle();
    }

    Finder ring() => find.descendant(
      of: find.byType(HomeStage),
      matching: find.byType(ConnectButton),
    );

    Future<void> hold(WidgetTester tester, Offset from, double by) async {
      final gesture = await tester.startGesture(from);
      await tester.pump(const Duration(seconds: 1));
      await gesture.moveBy(Offset(0, by));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    testWidgets('a skin chosen from the previews is worn', (tester) async {
      await pumpAppearance(tester);
      final row = find.text(l10n.appearanceConnectButtonLook);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(find.text(l10n.connectButtonRing), findsOneWidget);

      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(
        find.byType(ConnectButtonFace),
        findsNWidgets(ConnectButtonSkin.values.length),
      );
      await tester.tap(find.text(l10n.connectButtonTile));
      await tester.pumpAndSettle();

      expect(
        container.read(connectButtonSkinControllerProvider),
        ConnectButtonSkin.tile,
      );
    });

    testWidgets('a picture from a file is worn, kept and taken off', (
      tester,
    ) async {
      /// Real event-loop turns: the picture is decoded on another thread.
      Future<void> settle() async {
        for (var frame = 0; frame < 20; frame++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)),
          );
        }
      }

      files.pickedPictures = [(await tester.runAsync(_picture))!];
      await pumpAppearance(tester);
      final row = find.text(l10n.appearanceConnectButtonPicture);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await settle();
      await tester.tap(find.widgetWithText(AppButton, l10n.commonApply));
      await settle();

      final worn = container.read(connectButtonPictureControllerProvider);
      expect(worn, isNotNull);
      final pictures = container.read(iconImagesControllerProvider.notifier);
      unawaited(pictures.add(files.pickedPictures.single));
      await settle();
      expect(
        container.read(iconImagesControllerProvider).value?.keys,
        contains(worn?.digest),
        reason: 'a picture added for another owner leaves this one',
      );

      await tester.tap(
        find.byTooltip(l10n.appearanceConnectButtonPictureRemove),
      );
      await tester.pumpAndSettle();
      expect(container.read(connectButtonPictureControllerProvider), isNull);
    });

    testWidgets('the arrows move the ring a percent a press', (tester) async {
      await pumpAppearance(tester);
      final idle = container.read(connectButtonOffsetControllerProvider);
      final lower = find.byTooltip(l10n.appearanceConnectButtonLower).first;
      await tester.ensureVisible(lower);
      await tester.pumpAndSettle();

      await tester.tap(lower);
      await tester.pumpAndSettle();
      expect(container.read(connectButtonOffsetControllerProvider), idle + 1);
      expect(
        container.read(connectedButtonOffsetControllerProvider),
        idle + 1,
        reason: 'the raised one follows the idle one until it is set',
      );

      final raise = find.byTooltip(l10n.appearanceConnectButtonRaise).first;
      await tester.tap(raise);
      await tester.tap(raise);
      await tester.pumpAndSettle();
      expect(container.read(connectButtonOffsetControllerProvider), idle - 1);
    });

    testWidgets('a held arrow keeps stepping and its release adds none', (
      tester,
    ) async {
      await pumpAppearance(tester);
      final idle = container.read(connectButtonOffsetControllerProvider);
      final lower = find.byTooltip(l10n.appearanceConnectButtonLower).first;
      await tester.ensureVisible(lower);
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(tester.getCenter(lower));
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final held = container.read(connectButtonOffsetControllerProvider);
      expect(held, greaterThan(idle + 5));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(container.read(connectButtonOffsetControllerProvider), held);
    });

    testWidgets('the ring held and moved is kept only once applied', (
      tester,
    ) async {
      await addServer();
      // A phone's height, where a whole percent is under two pixels.
      await pumpAppearance(tester, const Size(360, 760));
      final idle = container.read(connectButtonOffsetControllerProvider);
      await openPlacement(tester);
      expect(find.text(formatSessionDuration(HomeStage.elapsed)), findsNothing);
      final before = tester.getCenter(ring()).dy;

      await hold(tester, tester.getCenter(ring()), 30);

      expect(tester.getCenter(ring()).dy, closeTo(before + 30, 2));
      expect(container.read(connectButtonOffsetControllerProvider), idle);
      await tester.tap(find.text(l10n.commonApply));
      await tester.pumpAndSettle();

      expect(
        container.read(connectButtonOffsetControllerProvider),
        greaterThan(idle),
      );
      expect(find.byType(HomeStage), findsNothing);
    });

    testWidgets('a hold away from the ring moves nothing', (tester) async {
      await addServer();
      await pumpAppearance(tester, const Size(360, 760));
      await openPlacement(tester);
      final before = tester.getCenter(ring()).dy;

      await hold(tester, tester.getTopLeft(ring()) - const Offset(0, 60), 30);

      expect(tester.getCenter(ring()).dy, before);
      expect(
        tester
            .widget<AppButton>(find.widgetWithText(AppButton, l10n.commonApply))
            .onPressed,
        isNull,
      );
    });

    testWidgets('each state is placed on its own and reset to where it was', (
      tester,
    ) async {
      await addServer();
      await pumpAppearance(tester, const Size(360, 760));
      final idle = container.read(connectButtonOffsetControllerProvider);
      await openPlacement(tester);

      await tester.tap(find.byTooltip(l10n.homeStateConnected));
      await tester.pumpAndSettle();
      expect(
        find.text(formatSessionDuration(HomeStage.elapsed)),
        findsOneWidget,
      );
      final before = find.text(l10n.appearanceConnectButtonOffsetValue(idle));
      await hold(tester, tester.getCenter(ring()), -30);
      expect(before, findsNothing);
      await tester.tap(find.byTooltip(l10n.homeStateDisconnected));
      await tester.pumpAndSettle();
      expect(before, findsOneWidget);

      await tester.tap(find.byTooltip(l10n.homeStateConnected));
      await tester.tap(find.byTooltip(l10n.commonReset));
      await tester.pumpAndSettle();
      expect(before, findsOneWidget);
    });

    testWidgets('going back keeps nothing of what was moved', (tester) async {
      await addServer();
      await pumpAppearance(tester, const Size(360, 760));
      final idle = container.read(connectButtonOffsetControllerProvider);
      await openPlacement(tester);

      await hold(tester, tester.getCenter(ring()), 40);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      expect(container.read(connectButtonOffsetControllerProvider), idle);
      expect(find.byType(AppearanceScreen), findsOneWidget);
    });

    testWidgets('without a server the screen is played all the same', (
      tester,
    ) async {
      await pumpAppearance(tester, const Size(360, 760));
      await openPlacement(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(HomeStage), findsOneWidget);
    });
  });

  group('the accent', () {
    testWidgets('a narrow card keeps one line, neutral, own and the chosen', (
      tester,
    ) async {
      await container
          .read(slotAccentControllerProvider(Brightness.light).notifier)
          .select(AccentPreset.pink.settings);
      await pumpAppearance(tester, const Size(320, 2800));

      final circles = [
        for (final label in [
          l10n.appearancePresetNeutral,
          l10n.appearancePresetPink,
          l10n.appearanceAccentOwn,
        ])
          find.byTooltip(label),
      ];
      for (final circle in circles) {
        expect(circle, findsOneWidget);
      }
      expect(find.byTooltip(l10n.appearancePresetOrange), findsNothing);
      expect({
        for (final circle in circles) tester.getCenter(circle).dy,
      }, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a wide card shows every preset', (tester) async {
      await pumpAppearance(tester, const Size(800, 2800));

      expect(find.byTooltip(l10n.appearancePresetOrange), findsOneWidget);
      expect(find.byTooltip(l10n.appearancePresetPink), findsOneWidget);
    });

    testWidgets('the dials wait behind the own colour', (tester) async {
      await pumpAppearance(tester);
      expect(find.text(l10n.appearanceHue), findsNothing);

      final own = find.byTooltip(l10n.appearanceAccentOwn);
      await tester.ensureVisible(own);
      await tester.pumpAndSettle();
      await tester.tap(own);
      await tester.pumpAndSettle();

      expect(find.text(l10n.appearanceHue), findsOneWidget);
      expect(find.text(l10n.appearanceSaturation), findsOneWidget);
    });

    /// Leaves the finger down.
    Future<TestGesture> dragHue(WidgetTester tester) async {
      await container
          .read(slotAccentControllerProvider(Brightness.light).notifier)
          .select(const AccentSettings(hue: 40, saturation: 0.4));
      await pumpAppearance(tester);
      final track = find.byType(AccentHueSlider);
      await tester.ensureVisible(track);
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(tester.getCenter(track));
      for (var move = 0; move < 5; move++) {
        await gesture.moveBy(const Offset(12, 0));
        await tester.pump();
      }
      return gesture;
    }

    Future<double?> storedHue() =>
        SharedPreferencesAsync().getDouble('appearance.accentHue');

    double wornHue() => container.read(accentControllerProvider).hue;

    testWidgets('a held dial is worn at once and stored when let go', (
      tester,
    ) async {
      final gesture = await dragHue(tester);
      expect(wornHue(), greaterThan(180));
      expect(await storedHue(), lessThan(wornHue()));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(await storedHue(), wornHue());
    });

    testWidgets('a dial still held as the screen closes is stored', (
      tester,
    ) async {
      final gesture = await dragHue(tester);

      container.read(routerProvider).go(AppRoutes.settings);
      await tester.pumpAndSettle();
      expect(wornHue(), greaterThan(180));
      expect(await storedHue(), wornHue());
      await gesture.up();
    });
  });

  group('the home screen widget', () {
    testWidgets('is not offered where there is no widget', (tester) async {
      await pumpAppearance(tester);

      expect(find.text(l10n.appearanceHomeWidget), findsNothing);
    });

    testWidgets('starts from what the platform keeps', (tester) async {
      system.transparency = 30;
      await pumpAppearance(tester);

      expect(find.text(l10n.appearanceHomeWidget), findsOneWidget);
      expect(
        find.text(l10n.appearanceWidgetTransparencyValue(30)),
        findsOneWidget,
      );
    });

    testWidgets('a let-go thumb is written once, on its step', (tester) async {
      system.transparency = 0;
      await pumpAppearance(tester);
      final slider = find.descendant(
        of: find.ancestor(
          of: find.text(l10n.appearanceWidgetTransparency),
          matching: find.byType(Column),
        ),
        matching: find.byType(Slider),
      );
      await tester.ensureVisible(slider.first);
      await tester.pumpAndSettle();

      await tester.drag(slider.first, const Offset(2000, 0));
      await tester.pumpAndSettle();

      expect(system.written, [100]);
    });
  });

  testWidgets('the font is shown on a sample with table digits', (
    tester,
  ) async {
    await pumpAppearance(tester);

    expect(find.text(l10n.appearanceFontSample), findsOneWidget);
  });
}

Future<Uint8List> _picture() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawPaint(ui.Paint()..color = const Color(0xFF3366CC));
  final image = await recorder.endRecording().toImage(600, 300);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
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

/// The widget's transparency kept as the platform keeps it.
final class _WidgetChannel extends SystemChannelDefaults {
  int? transparency;
  final List<int> written = [];

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<int?> widgetTransparency() async => transparency;

  @override
  Future<bool?> setWidgetTransparency(int percent) async {
    written.add(percent);
    transparency = percent;
    return true;
  }
}
