import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/domain/settings/modal_look.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_modal.dart';
import 'package:verqis_client/shared/widgets/app_text_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'hold.dart';

const String _title = 'Remove the folder?';
const String _subject = 'Work';
const String _confirm = 'Remove';
const Size _phone = Size(400, 800);

void main() {
  tearDown(ModalAnchors.forget);

  /// A phone with a row [rowTop] from the top that opens the dialog, and a
  /// button that opens it from no row at all.
  Future<void> pumpPhone(
    WidgetTester tester, {
    ModalLook look = const ModalLook(),
    double rowTop = 40,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = _phone;
    addTearDown(tester.view.reset);
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );

    Future<bool> confirm(BuildContext context) => showAppConfirm(
      context: context,
      title: _title,
      confirmLabel: _confirm,
      subject: _subject,
      danger: true,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark, modals: look),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  SizedBox(height: rowTop),
                  AppListTile(
                    title: 'Folder',
                    onTap: () => unawaited(confirm(context)),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => unawaited(confirm(context)),
                    child: const Text('Open'),
                  ),
                  TextButton(
                    onPressed: () => unawaited(
                      showTextDialog(context, title: 'Rename', current: 'Work'),
                    ),
                    child: const Text('Type'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> open(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  Rect cardOf(WidgetTester tester) => tester.getRect(find.byType(ModalSurface));

  group('where a dialog stands', () {
    testWidgets('the dock sets it against the bottom of a phone', (
      tester,
    ) async {
      await pumpPhone(tester);
      await open(tester, 'Open');

      expect(cardOf(tester).bottom, greaterThan(_phone.height - 40));
      expect(cardOf(tester).top, greaterThan(_phone.height / 2));
    });

    for (final skin in [ModalSkin.glass, ModalSkin.halo]) {
      testWidgets('${skin.name} sets it in the middle', (tester) async {
        await pumpPhone(tester, look: ModalLook(skin: skin));
        await open(tester, 'Open');

        expect(
          (cardOf(tester).center.dy - _phone.height / 2).abs(),
          lessThan(40),
        );
      });
    }

    testWidgets('the row skin opens under the row that was pressed', (
      tester,
    ) async {
      await pumpPhone(tester, look: const ModalLook(skin: ModalSkin.row));
      final row = tester.getRect(find.byType(AppListTile));
      await open(tester, 'Folder');

      expect(cardOf(tester).top, greaterThan(row.bottom));
      expect(cardOf(tester).top - row.bottom, lessThan(24));
    });

    testWidgets('the row skin opens over a row with little room under it', (
      tester,
    ) async {
      await pumpPhone(
        tester,
        look: const ModalLook(skin: ModalSkin.row),
        rowTop: 640,
      );
      final row = tester.getRect(find.byType(AppListTile));
      await open(tester, 'Folder');

      expect(cardOf(tester).bottom, lessThan(row.top));
    });

    testWidgets('the row skin keeps the dialog above the keyboard', (
      tester,
    ) async {
      await pumpPhone(tester, look: const ModalLook(skin: ModalSkin.row));
      await open(tester, 'Folder');
      tester.view.viewInsets = const FakeViewPadding(bottom: 420);
      await tester.pumpAndSettle();

      expect(cardOf(tester).bottom, lessThanOrEqualTo(_phone.height - 420));
    });

    testWidgets('a leaving dialog stays put as the keyboard drops', (
      tester,
    ) async {
      await pumpPhone(tester);
      await open(tester, 'Open');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      final raised = cardOf(tester);

      await tester.tap(find.text('Cancel'));
      tester.view.resetViewInsets();
      await tester.pump();
      await tester.pump(const AppMotion().sheet ~/ 2);

      // The exit slide moves it a few pixels, following the keyboard hundreds.
      expect(cardOf(tester).bottom, closeTo(raised.bottom, 16));
    });

    testWidgets('the row skin docks a dialog that no row opened', (
      tester,
    ) async {
      await pumpPhone(tester, look: const ModalLook(skin: ModalSkin.row));
      await open(tester, 'Open');

      expect(cardOf(tester).bottom, greaterThan(_phone.height - 40));
    });
  });

  group('what a dialog shows', () {
    testWidgets('the dock names what it is about only while asked to', (
      tester,
    ) async {
      await pumpPhone(tester);
      await open(tester, 'Open');
      expect(find.text(_subject), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await pumpPhone(tester, look: const ModalLook(dockSubject: false));
      await open(tester, 'Open');
      expect(find.text(_subject), findsNothing);
    });

    testWidgets('stacked answers put the one that acts on top', (tester) async {
      await pumpPhone(
        tester,
        look: const ModalLook(answerLayout: ModalAnswerLayout.stacked),
      );
      await open(tester, 'Open');

      final acts = tester.getRect(find.text(_confirm));
      final cancels = tester.getRect(find.text('Cancel'));
      expect(acts.bottom, lessThanOrEqualTo(cancels.top));
    });

    testWidgets('a danger is confirmed by holding, not by a press', (
      tester,
    ) async {
      await pumpPhone(tester);
      bool? answer;
      unawaited(
        showAppConfirm(
          context: tester.element(find.text('Open')),
          title: _title,
          confirmLabel: _confirm,
          danger: true,
        ).then((value) => answer = value),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AppHoldButton), findsOneWidget);

      await tester.tap(find.text(_confirm));
      await tester.pumpAndSettle();
      expect(answer, isNull, reason: 'a press confirmed without the hold');

      await tester.holdToConfirm(find.byType(AppHoldButton));
      await tester.pumpAndSettle();
      expect(answer, isTrue);
    });

    testWidgets('a bar of words holds nothing', (tester) async {
      await pumpPhone(
        tester,
        look: const ModalLook(answerLayout: ModalAnswerLayout.bar),
      );
      await open(tester, 'Open');

      expect(find.byType(AppHoldButton), findsNothing);
      expect(find.byType(AppButton), findsNothing);
      expect(find.text(_confirm), findsOneWidget);
    });

    testWidgets('the cross leaves and the action takes the rest', (
      tester,
    ) async {
      await pumpPhone(
        tester,
        look: const ModalLook(
          answerLayout: ModalAnswerLayout.cross,
          holdDanger: false,
        ),
      );
      await open(tester, 'Open');
      expect(find.text('Cancel'), findsNothing);

      await tester.tap(find.byIcon(AppIcons.close));
      await tester.pumpAndSettle();
      expect(find.byType(AppDialog), findsNothing);
    });

    testWidgets('in a row the answers share the width', (tester) async {
      await pumpPhone(
        tester,
        look: const ModalLook(answerLayout: ModalAnswerLayout.pair),
      );
      await open(tester, 'Open');

      final acts = tester.getRect(find.text(_confirm));
      final cancels = tester.getRect(find.text('Cancel'));
      expect(acts.center.dy, cancels.center.dy);
    });

    testWidgets('a field stands out from the raised dialog it is set into', (
      tester,
    ) async {
      await pumpPhone(tester);
      await open(tester, 'Type');

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.decoration?.fillColor, AppColors.dark.inset);
      expect(field.decoration?.fillColor, isNot(AppColors.dark.surfaceRaised));
    });

    testWidgets('a dialog answers what was pressed', (tester) async {
      await pumpPhone(tester);
      bool? answer;
      final context = tester.element(find.text('Open'));
      unawaited(
        showAppConfirm(
          context: context,
          title: _title,
          confirmLabel: _confirm,
        ).then((value) => answer = value),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(_confirm));
      await tester.pumpAndSettle();

      expect(answer, isTrue);
      expect(find.byType(AppDialog), findsNothing);
    });
  });
}
