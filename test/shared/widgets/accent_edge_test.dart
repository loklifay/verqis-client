import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/accent_edge.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const Color _accent = Color(0xFFFF5A5A);
const Key _card = Key('edge');

void main() {
  Future<ByteData> pumpEdge(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: const Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: _card,
              child: SizedBox(
                width: 200,
                height: 80,
                child: AccentEdge(color: _accent, child: SizedBox.expand()),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_card),
    );
    final image = await tester.runAsync(boundary.toImage);
    addTearDown(() => image?.dispose());
    final data = await tester.runAsync(
      () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    return data!;
  }

  testWidgets('the edge is on the leading side and nowhere else', (
    tester,
  ) async {
    final pixels = await pumpEdge(tester);
    const width = 200;

    bool isAccentAt(int x, int y) {
      final pixel = pixels.getUint32((y * width + x) * 4);
      final red = (pixel >> 24) & 0xFF;
      final green = (pixel >> 16) & 0xFF;
      return red > 0x80 && green < 0x90;
    }

    expect(isAccentAt(1, 40), isTrue, reason: 'the leading edge is not lit');
    expect(
      isAccentAt(198, 2),
      isFalse,
      reason: 'the trailing corner is tinted',
    );
    expect(
      isAccentAt(198, 77),
      isFalse,
      reason: 'the trailing corner is tinted',
    );
    expect(isAccentAt(100, 1), isFalse, reason: 'the top edge is lit');
  });
}
