import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/shared/widgets/app_banner.dart';
import 'package:verqis_client/data/platform/haptics.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/message_kind.dart';
import 'package:verqis_client/shared/widgets/private_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'hold.dart';

const String _message =
    'The installed service comes from another version of the application. '
    'Reinstalling replaces it.';

class _SilentHaptics extends HapticsController {
  @override
  bool build() => false;

  @override
  void play(AppHaptic haptic) {}
}

void main() {
  Future<void> pumpBanner(WidgetTester tester, double width) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: AppBanner(
                kind: AppMessageKind.warning,
                title: 'The service is out of date',
                message: _message,
                action: AppButton(label: 'Install', onPressed: () {}),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('a narrow banner puts the button under the message', (
    tester,
  ) async {
    await pumpBanner(tester, 320);
    final narrow = tester.getSize(find.byType(AppBanner));

    expect(
      tester.getTopLeft(find.byType(AppButton)).dy,
      greaterThan(tester.getBottomLeft(find.text(_message)).dy),
    );

    await pumpBanner(tester, 640);

    expect(
      tester.getTopLeft(find.byType(AppButton)).dx,
      greaterThan(tester.getTopRight(find.text(_message)).dx),
    );
    expect(
      tester.getSize(find.byType(AppBanner)).height,
      lessThan(narrow.height),
    );
  });

  testWidgets('the banner is tinted by its kind, with no rim', (tester) async {
    await pumpBanner(tester, 640);

    final box = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(AppBanner),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    expect(
      box.decoration,
      isA<BoxDecoration>()
          .having(
            (decoration) => decoration.color,
            'color',
            AppColors.dark.wash(AppColors.dark.warning),
          )
          .having((decoration) => decoration.border, 'border', isNull),
    );
  });

  testWidgets('a hold stands under the message at its width, wide or not, '
      'and confirms by being held', (tester) async {
    var removed = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [hapticsControllerProvider.overrideWith(_SilentHaptics.new)],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 640,
                child: AppBanner(
                  kind: AppMessageKind.warning,
                  title: 'A key of this app is left on the machine',
                  message: _message,
                  hold: AppHoldButton(
                    label: 'Remove',
                    onConfirmed: () => removed++,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final button = tester.getRect(find.byType(AppHoldButton));
    final message = tester.getRect(find.text(_message));
    expect(button.top, greaterThan(message.bottom));
    expect(button.left, message.left);
    expect(button.width, greaterThanOrEqualTo(message.width));

    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(removed, 0);

    await tester.holdToConfirm(find.text('Remove'));
    expect(removed, 1);
    await tester.pumpAndSettle();
  });

  testWidgets('a detail is covered by its category while the message reads', (
    tester,
  ) async {
    const detail = '203.0.113.7:7000';
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          privacyHidesProvider(PrivacyCategory.addresses)
              .overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          home: const Scaffold(
            body: AppBanner(
              kind: AppMessageKind.warning,
              message: _message,
              detail: detail,
              detailPrivacy: PrivacyCategory.addresses,
            ),
          ),
        ),
      ),
    );

    expect(find.text(_message), findsOneWidget);
    expect(find.text(detail), findsNothing);
    expect(find.text(PrivateText.dotsFor(detail)), findsOneWidget);
  });
}
