import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/qr_decode.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/private_cover.dart';
import 'package:verqis_client/shared/widgets/qr_codes_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// The longest chunk: 850 bytes of payload and an eight-byte header, base64url.
final String _longestChunk = List.generate(
  1144,
  (index) =>
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_'[index %
          64],
).join();

final class _WindowChannel extends SystemChannelDefaults {
  bool bright = false;

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<bool> setBrightScreen({required bool enabled}) async {
    bright = enabled;
    return true;
  }
}

void main() {
  late ProviderContainer container;
  late _WindowChannel window;
  late SharedPreferencesWithCache preferences;

  ProviderContainer containerFor({required bool coversLinks}) =>
      ProviderContainer(
        overrides: [
          systemChannelProvider.overrideWithValue(window),
          sharedPreferencesProvider.overrideWithValue(preferences),
          privacyHidesProvider(PrivacyCategory.links)
              .overrideWithValue(coversLinks),
        ],
      );

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    window = _WindowChannel();
    container = containerFor(coversLinks: false);
  });

  tearDown(() => container.dispose());

  final GlobalKey boundary = GlobalKey();

  Future<void> pumpCodes(WidgetTester tester, List<String> codes) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildAppTheme(palette: AppColors.dark),
          home: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: boundary,
                child: QrCodesView(codes: codes),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// One snapshot per test: a second `toImage` inside `testWidgets` never returns.
  Future<String?> readBack(WidgetTester tester) async {
    final RenderRepaintBoundary render = tester.renderObject(
      find.byKey(boundary),
    );
    String? text;
    await tester.runAsync(() async {
      final ui.Image picture = await render.toImage(pixelRatio: 3);
      final ByteData? rgba = await picture.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      picture.dispose();
      if (rgba == null) fail('The engine gave back no pixels.');
      text = decodeQrCodes(
        LuminanceFrame.fromRgba(
          rgba.buffer.asUint8List(rgba.offsetInBytes, rgba.lengthInBytes),
          width: picture.width,
          height: picture.height,
        ),
      ).singleOrNull;
    });
    return text;
  }

  testWidgets('a short code reads back as what it was drawn from', (
    tester,
  ) async {
    await pumpCodes(tester, const ['vpn://short-config']);

    expect(await readBack(tester), 'vpn://short-config');
  });

  testWidgets('the longest chunk of a series still reads back', (tester) async {
    await pumpCodes(tester, [_longestChunk]);

    expect(await readBack(tester), _longestChunk);
  });

  testWidgets('a later code of a series reads back as its own', (tester) async {
    await pumpCodes(tester, const ['first', 'second', 'third']);

    await tester.pump(const Duration(milliseconds: 900));

    expect(await readBack(tester), 'second');
  });

  testWidgets('a series swapped for another starts at its first code', (
    tester,
  ) async {
    await pumpCodes(tester, const ['first', 'second', 'third']);
    await tester.pump(const Duration(milliseconds: 900));

    await pumpCodes(tester, const ['other', 'series']);

    expect(find.text('Code 1 of 2'), findsOneWidget);
    expect(await readBack(tester), 'other');
  });

  testWidgets('a series moves on by itself and names the part', (tester) async {
    await pumpCodes(tester, const ['first', 'second']);

    expect(find.text('Code 1 of 2'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 900));

    expect(find.text('Code 2 of 2'), findsOneWidget);
  });

  testWidgets('a config that fits in no code says so instead', (tester) async {
    await pumpCodes(tester, const []);

    expect(find.byType(PrivateCover), findsNothing);
    expect(find.text('The config is too long for a QR code.'), findsOneWidget);
  });

  testWidgets('a text past the largest code says so instead of failing', (
    tester,
  ) async {
    await pumpCodes(tester, ['fits', 'x' * 3000]);

    expect(find.byType(PrivateCover), findsNothing);
    expect(find.text('The config is too long for a QR code.'), findsOneWidget);
  });

  testWidgets('a series keeps one size from code to code', (tester) async {
    await pumpCodes(tester, ['short', 'x' * 600]);
    final Size first = tester.getSize(find.byType(PrivateCover));

    await tester.pump(const Duration(milliseconds: 900));

    expect(find.text('Code 2 of 2'), findsOneWidget);
    expect(tester.getSize(find.byType(PrivateCover)), first);
  });

  testWidgets('a tap holds the series on its code', (tester) async {
    await pumpCodes(tester, const ['first', 'second', 'third']);

    await tester.tap(find.byType(CustomPaint).last);
    await tester.pump(const Duration(milliseconds: 2700));

    expect(find.text('Code 1 of 3'), findsOneWidget);

    await tester.tap(find.byTooltip('Resume changing codes'));
    await tester.pump(const Duration(milliseconds: 900));

    expect(find.text('Code 2 of 3'), findsOneWidget);
  });

  testWidgets('the arrows step through the series and wrap around', (
    tester,
  ) async {
    await pumpCodes(tester, const ['first', 'second', 'third']);

    await tester.tap(find.byTooltip('Previous code'));
    await tester.pump();
    expect(find.text('Code 3 of 3'), findsOneWidget);

    await tester.tap(find.byTooltip('Next code'));
    await tester.pump(const Duration(milliseconds: 1800));
    expect(find.text('Code 1 of 3'), findsOneWidget);
  });

  testWidgets('the screen is bright only while a code is on it', (
    tester,
  ) async {
    await pumpCodes(tester, const ['vpn://short-config']);
    expect(window.bright, isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(window.bright, isFalse);
  });

  testWidgets('a covered code lights the screen only once revealed', (
    tester,
  ) async {
    container.dispose();
    container = containerFor(coversLinks: true);
    await pumpCodes(tester, const ['vpn://short-config']);
    expect(window.bright, isFalse);

    await tester.tap(find.byType(PrivateCover));
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(find.byType(PrivateCover));
    await tester.pumpAndSettle();
    expect(window.bright, isTrue);

    await tester.tap(find.byType(PrivateCover));
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(find.byType(PrivateCover));
    await tester.pumpAndSettle();
    expect(window.bright, isFalse);
  });
}
