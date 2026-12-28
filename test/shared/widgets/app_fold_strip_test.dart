import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/app_fold_strip.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<List<bool>> pumpStrip(WidgetTester tester, {String? caption}) async {
    final toggles = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: Column(
          children: [
            AppFoldStrip(
              label: 'Statistics',
              caption: caption,
              expanded: false,
              onToggle: () => toggles.add(true),
              child: const Text('inside'),
            ),
          ],
        ),
      ),
    );
    return toggles;
  }

  testWidgets('the gap above the drawn strip is part of a 48 dp target', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final toggles = await pumpStrip(tester);

    expect(
      tester.getSize(find.byType(AppFoldStrip)).height,
      kMinInteractiveDimension,
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

    await tester.tapAt(
      tester.getTopLeft(find.byType(AppFoldStrip)) + const Offset(20, 2),
    );
    await tester.tap(find.byType(InkWell));
    expect(toggles, hasLength(2));
    handle.dispose();
  });

  testWidgets('a caption is read once, after the name it does not repeat', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pumpStrip(tester, caption: '3 devices');
    expect(
      tester.getSemantics(find.byType(InkWell)),
      matchesSemantics(
        label: 'Statistics',
        value: '3 devices',
        isButton: true,
        isFocusable: true,
        hasExpandedState: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );

    await pumpStrip(tester, caption: 'Statistics');
    expect(
      tester.getSemantics(find.byType(InkWell)),
      matchesSemantics(
        label: 'Statistics',
        isButton: true,
        isFocusable: true,
        hasExpandedState: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    handle.dispose();
  });
}
