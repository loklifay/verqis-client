import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:verqis_client/features/traffic/dpi_handshake_view.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<void> pumpView(
    WidgetTester tester,
    DpiStream stream, {
    Locale locale = const Locale('en'),
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: DpiHandshakeView(stream: stream)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('an untouched handshake names no technique', (tester) async {
    await pumpView(tester, const DpiStream());

    expect(find.text(l10n.dpiSketchWhole), findsOneWidget);
    expect(find.text(l10n.dpiSketchDecoy), findsNothing);
    expect(find.text(l10n.dpiSketchLate), findsNothing);
  });

  for (final language in ['ru', 'uk', 'pl']) {
    testWidgets('a whole handshake stays whole in $language', (tester) async {
      final locale = Locale(language);
      final localized = await AppLocalizations.delegate.load(locale);

      await pumpView(tester, const DpiStream(), locale: locale);

      expect(find.text(localized.dpiSketchWhole), findsOneWidget);
      expect(localized.dpiSketchPieces(21), contains('21'));
    });
  }

  testWidgets('names only what the set does', (tester) async {
    await pumpView(
      tester,
      const DpiStream(
        split: ['-1'],
        records: ['10'],
        fake: true,
        fakeName: whitelistedFakeName,
      ),
    );

    expect(find.text(l10n.dpiSketchPieces(2)), findsOneWidget);
    expect(find.text(l10n.dpiSketchDecoy), findsOneWidget);
    expect(find.text(l10n.dpiSketchRecord), findsOneWidget);
    expect(find.text(l10n.dpiSketchLate), findsNothing);
    expect(find.text(l10n.dpiSketchOutOfBand), findsNothing);
  });
}
