import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/shared/widgets/private_text.dart';

void main() {
  const value = 'secret-value';

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    ProviderScope(
      overrides: [
        privacyHidesProvider(PrivacyCategory.secrets).overrideWithValue(true),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: PrivateText(
            value,
            category: PrivacyCategory.secrets,
            selectable: true,
          ),
        ),
      ),
    ),
  );

  Future<void> doubleTap(WidgetTester tester) async {
    await tester.tap(find.byType(PrivateText));
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(find.byType(PrivateText));
    await tester.pumpAndSettle();
  }

  testWidgets('hides the value behind dots until it is revealed', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text(value), findsNothing);
    expect(find.textContaining('•'), findsOneWidget);
  });

  testWidgets('a double tap reveals the value for selection', (tester) async {
    await pump(tester);
    await doubleTap(tester);

    expect(find.text(value), findsOneWidget);
    expect(find.byType(SelectableText), findsOneWidget);
  });

  testWidgets('a second double tap hides it again', (tester) async {
    await pump(tester);
    await doubleTap(tester);
    expect(find.text(value), findsOneWidget);

    await doubleTap(tester);
    expect(find.text(value), findsNothing);
    expect(find.textContaining('•'), findsOneWidget);
  });

  testWidgets('one that cannot be revealed lets a tap on its row through', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyHidesProvider(PrivacyCategory.secrets).overrideWithValue(true),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: GestureDetector(
              onTap: () => taps++,
              child: const PrivateText(
                value,
                category: PrivacyCategory.secrets,
                revealable: false,
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(PrivateText));
    await tester.pump();
    expect(taps, 1);

    await tester.tap(find.byType(PrivateText));
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(find.byType(PrivateText));
    await tester.pumpAndSettle();
    expect(find.text(value), findsNothing);
  });
}
