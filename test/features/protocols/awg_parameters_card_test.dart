import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/features/protocols/awg_parameters_card.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';

Future<void> _pump(
  WidgetTester tester,
  List<(String, String)> parameters, {
  double width = 272,
}) => tester.pumpWidget(
  ProviderScope(
    overrides: [
      for (final category in PrivacyCategory.values)
        privacyHidesProvider(category).overrideWithValue(false),
    ],
    child: MaterialApp(
      theme: buildAppTheme(palette: AppColors.dark),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: width,
            child: AwgParametersCard(parameters: parameters),
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('a short name keeps its value beside it', (tester) async {
    await _pump(tester, const [('Jc', '4'), ('Jmin', '40')]);

    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.text('4')).dy,
      tester.getTopLeft(find.text('Jc')).dy,
    );
    expect(
      tester.getTopLeft(find.text('4')).dx,
      tester.getTopLeft(find.text('40')).dx,
    );
  });

  testWidgets('a pair too wide for the line stands name over value', (
    tester,
  ) async {
    await _pump(tester, const [('MaxHandshakeAttempts', '18')]);

    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.text('18')).dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(find.text('MaxHandshakeAttempts')).dy,
      ),
    );
  });
}
