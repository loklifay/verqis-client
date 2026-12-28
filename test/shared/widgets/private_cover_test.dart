import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/private_cover.dart';

void main() {
  Future<void> pump(WidgetTester tester, {required bool covers}) =>
      tester.pumpWidget(
        ProviderScope(
          overrides: [
            privacyHidesProvider(PrivacyCategory.addresses)
                .overrideWithValue(covers),
          ],
          child: MaterialApp(
            theme: buildAppTheme(palette: AppColors.dark),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(
              body: PrivateCover(
                category: PrivacyCategory.addresses,
                child: SizedBox(height: 200, child: Text('203.0.113.10')),
              ),
            ),
          ),
        ),
      );

  testWidgets('a value nothing covers offers nothing to hold', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, covers: false);

    expect(find.semantics.byAction(SemanticsAction.longPress), findsNothing);
    handle.dispose();
  });

  testWidgets('a covered value shows while held', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, covers: true);
    expect(find.semantics.byAction(SemanticsAction.longPress), findsOne);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PrivateCover)),
    );
    await tester.pump(kLongPressTimeout);
    expect(
      tester.widget<Opacity>(find.byType(Opacity)).opacity,
      1,
      reason: 'the value stays covered while held',
    );

    await gesture.up();
    await tester.pump();
    expect(tester.widget<Opacity>(find.byType(Opacity)).opacity, 0);
    handle.dispose();
  });
}
