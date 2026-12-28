import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/features/icons/chosen_icon_view.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(palette: AppColors.dark),
      home: Scaffold(body: Center(child: child)),
    ),
  );

  Color? drawn(WidgetTester tester) =>
      tester.widget<Icon>(find.byType(Icon)).color;

  group('a server symbol', () {
    const symbol = SymbolIcon(IconSymbol.rocket);

    testWidgets('is drawn in the primary text colour by default', (
      tester,
    ) async {
      await pump(tester, const ChosenIconView(icon: symbol));

      expect(drawn(tester), AppColors.dark.textPrimary);
    });

    testWidgets('follows the ambient icon colour it stands in', (tester) async {
      await pump(
        tester,
        IconTheme.merge(
          data: IconThemeData(color: AppColors.dark.onAccent),
          child: const ChosenIconView(icon: symbol),
        ),
      );

      expect(drawn(tester), AppColors.dark.onAccent);
    });

    testWidgets('keeps a colour it is given over the ambient one', (
      tester,
    ) async {
      await pump(
        tester,
        IconTheme.merge(
          data: IconThemeData(color: AppColors.dark.onAccent),
          child: ChosenIconView(icon: symbol, color: AppColors.dark.textMuted),
        ),
      );

      expect(drawn(tester), AppColors.dark.textMuted);
    });
  });
}
