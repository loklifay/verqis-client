import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/install/install_output.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/setup/install_output_panel.dart';
import 'package:verqis_client/features/setup/setup_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/private_cover.dart';

void main() {
  Future<InstallOutput> pump(WidgetTester tester, {bool hidden = false}) async {
    final output = InstallOutput();
    addTearDown(output.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          installOutputProvider.overrideWithValue(output),
          privacyHidesProvider(PrivacyCategory.addresses)
              .overrideWithValue(hidden),
        ],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: SingleChildScrollView(child: InstallOutputPanel()),
          ),
        ),
      ),
    );
    return output;
  }

  Future<void> unfold(WidgetTester tester) async {
    await tester.tap(find.text('Server output'));
    await tester.pumpAndSettle();
  }

  testWidgets('starts folded', (tester) async {
    final output = await pump(tester);
    output.add('Step 1/9 : FROM alpine\n');
    await tester.pump();

    expect(find.text('Server output'), findsOneWidget);
    expect(find.textContaining('Step 1/9'), findsNothing);
  });

  testWidgets('unfolded, it follows what the server prints', (tester) async {
    final output = await pump(tester);
    await unfold(tester);
    expect(find.text('This step has printed nothing yet.'), findsOneWidget);

    output.add('Step 1/9 : FROM alpine\n');
    await tester.pump();

    expect(find.textContaining('Step 1/9 : FROM alpine'), findsOneWidget);
  });

  testWidgets('terminal colours are drawn, not printed', (tester) async {
    final output = await pump(tester);
    await unfold(tester);

    output.add('\x1b[0m\x1b[91mgo: downloading golang.org/x/net\n\x1b[0m\n');
    await tester.pump();

    final text = tester.widget<SelectableText>(find.byType(SelectableText));
    final spans = <TextSpan>[];
    text.textSpan?.visitChildren((span) {
      if (span is TextSpan && span.text != null) spans.add(span);
      return true;
    });
    expect(spans.map((span) => span.text).join(), isNot(contains('\x1b')));
    expect(
      spans
          .singleWhere((span) => (span.text ?? '').contains('go:'))
          .style
          ?.color,
      AppColors.dark.danger,
    );
  });

  testWidgets('the streamer mode covers it', (tester) async {
    final output = await pump(tester, hidden: true);
    output.add('203.0.113.10\n');
    await unfold(tester);

    expect(find.byType(PrivateCover), findsOneWidget);
  });

  testWidgets('without the streamer mode nothing covers it', (tester) async {
    await pump(tester);
    await unfold(tester);

    expect(find.byType(PrivateCover), findsNothing);
  });
}
