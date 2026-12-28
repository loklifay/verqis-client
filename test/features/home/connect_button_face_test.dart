import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/wallpaper_providers.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/settings/connect_button_skin.dart';
import 'package:verqis_client/features/home/connect_button_face.dart';
import 'package:verqis_client/features/home/next_attempt_providers.dart';
import 'package:verqis_client/shared/format/session_duration.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';

const Duration _elapsed = Duration(minutes: 14, seconds: 22);

/// One colour for every role the state is told by, so only the shape is left.
const Color _ink = Color(0xFFFFFFFF);

Future<Uint8List> _picture() async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawPaint(Paint()..color = const Color(0xFFFF0000));
  final image = await recorder.endRecording().toImage(8, 8);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  final boundary = GlobalKey();

  Future<void> pump(
    WidgetTester tester, {
    required ConnectionStatus status,
    required ConnectButtonSkin skin,
    Uint8List? picture,
    AppColors palette = AppColors.dark,
    NextAttempt? next,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        key: ValueKey(next),
        overrides: [
          shownWallpaperProvider.overrideWithValue(null),
          nextAttemptProvider.overrideWithValue(next),
        ],
        child: MaterialApp(
          theme: buildAppTheme(palette: palette),
          home: Center(
            child: RepaintBoundary(
              key: boundary,
              child: ConnectButtonFace(
                status: status,
                skin: skin,
                picture: picture,
                retrying: next != null,
                elapsed: _elapsed,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<Uint8List> pixels(WidgetTester tester) async => (await tester.runAsync(
    () async {
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await render.toImage();
      return (await image.toByteData())!.buffer.asUint8List();
    },
  ))!;

  for (final skin in ConnectButtonSkin.values) {
    testWidgets('$skin runs the wait before the next try out along its edge', (
      tester,
    ) async {
      final palette = AppColors.dark.copyWith(warning: _ink);
      Future<int> lit(Duration left) async {
        await pump(
          tester,
          status: ConnectionStatus.failed,
          skin: skin,
          palette: palette,
          next: NextAttempt(left, wait: const Duration(minutes: 1)),
        );
        expect(find.text(formatCountdown(left)), findsOneWidget);
        expect(find.byIcon(AppIcons.error), findsNothing);
        final bytes = await pixels(tester);
        const side = ConnectButtonFace.defaultDiameter;
        const middle = side / 2;
        var count = 0;
        for (var y = 0; y < side; y++) {
          for (var x = 0; x < side; x++) {
            // The edge alone, clear of the figures.
            if (math.max((x - middle).abs(), (y - middle).abs()) < 60 ||
                math.Point(x - middle, y - middle).magnitude < middle - 12) {
              continue;
            }
            if (bytes[(y * side.toInt() + x) * 4] > 200) count++;
          }
        }
        return count;
      }

      final whole = await lit(const Duration(minutes: 1));
      final little = await lit(const Duration(seconds: 6));

      expect(whole, greaterThan(little));
    });

    testWidgets('$skin tells every state by its shape, not its colour', (
      tester,
    ) async {
      final palette = AppColors.dark.copyWith(
        accent: _ink,
        accentText: _ink,
        danger: _ink,
        textMuted: _ink,
      );
      final drawn = <Uint8List>[];
      for (final status in const [
        ConnectionStatus.disconnected,
        ConnectionStatus.connecting,
        ConnectionStatus.connected,
        ConnectionStatus.failed,
      ]) {
        await pump(tester, status: status, skin: skin, palette: palette);
        final shot = await pixels(tester);
        // The content alone would tell them apart, so only the band is kept.
        const side = 208;
        final band = Uint8List.fromList([
          for (var y = 0; y < side; y++)
            for (var x = 0; x < side; x++)
              if (Offset(x - side / 2, y - side / 2).distance > 88)
                shot[(y * side + x) * 4],
        ]);
        expect(drawn, isNot(contains(orderedEquals(band))), reason: '$status');
        drawn.add(band);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a picture leaves the state and the timer in sight', (
    tester,
  ) async {
    final picture = (await tester.runAsync(_picture))!;

    await pump(
      tester,
      status: ConnectionStatus.disconnected,
      skin: ConnectButtonSkin.ring,
      picture: picture,
    );
    expect(find.byType(Image), findsOneWidget);
    expect(find.byIcon(AppIcons.connect), findsOneWidget);

    await pump(
      tester,
      status: ConnectionStatus.connected,
      skin: ConnectButtonSkin.ring,
      picture: picture,
    );
    expect(find.text(formatSessionDuration(_elapsed)), findsOneWidget);
  });

  testWidgets('a picture is grey until connected', (tester) async {
    final picture = (await tester.runAsync(_picture))!;

    Future<List<int>> colour(ConnectionStatus status) async {
      await pump(
        tester,
        status: status,
        skin: ConnectButtonSkin.ring,
        picture: picture,
      );
      await tester.runAsync(
        () => precacheImage(
          tester.widget<Image>(find.byType(Image)).image,
          tester.element(find.byType(Image)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      final shot = await pixels(tester);
      const middle = (60 * 208 + 104) * 4;
      return shot.sublist(middle, middle + 3);
    }

    final grey = await colour(ConnectionStatus.disconnected);
    expect(grey.toSet(), hasLength(1));
    expect(await colour(ConnectionStatus.connected), [255, 0, 0]);
  });
}
