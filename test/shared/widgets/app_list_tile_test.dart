import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';

void main() {
  testWidgets('a row leading on covers its title by its category', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          for (final category in PrivacyCategory.values)
            privacyHidesProvider(category)
                .overrideWithValue(category == PrivacyCategory.addresses),
        ],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          home: Scaffold(
            body: AppNavigationTile(
              title: 'dav.example.org/backups',
              titlePrivacy: PrivacyCategory.addresses,
              subtitle: 'Connected',
              onTap: () {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('dav.example.org/backups'), findsNothing);
    expect(find.textContaining('•'), findsOneWidget);
    expect(find.text('Connected'), findsOneWidget);
  });

  testWidgets('a flush row stands its text on the edge it is given and '
      'answers across it', (tester) async {
    var tapped = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: AppListTile(
              title: 'Hop between ports',
              onTap: () => tapped++,
              flush: true,
            ),
          ),
        ),
      ),
    );

    final row = tester.getRect(find.byType(AppListTile));
    final ink = tester.getRect(find.byType(InkWell));
    expect(tester.getTopLeft(find.text('Hop between ports')).dx, row.left);
    expect(ink.left, row.left - const AppSpacing().lg);
    expect(ink.right, row.right + const AppSpacing().lg);

    await tester.tap(find.text('Hop between ports'));
    expect(tapped, 1);
  });
}
