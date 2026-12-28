import 'dart:async';

import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/settings/field_style.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_card.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/shared/widgets/private_cover.dart';
import 'package:verqis_client/shared/widgets/remote_navigation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late ProviderContainer container;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
  });

  tearDown(() => container.dispose());

  Future<void> pumpField(
    WidgetTester tester, {
    required int maxLines,
    bool obscureText = false,
    bool revealable = false,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildAppTheme(palette: AppColors.dark),
          home: Scaffold(
            body: AppTextField(
              privacy: PrivacyCategory.links,
              maxLines: maxLines,
              obscureText: obscureText,
              revealable: revealable,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> cover(WidgetTester tester) async {
    await container
        .read(privacyControllerProvider.notifier)
        .setEnabled(enabled: true);
    await tester.pump();
  }

  TextField field(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField));

  Future<void> doubleTapCover(WidgetTester tester) async {
    await tester.tap(find.byType(PrivateCover));
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(find.byType(PrivateCover));
    await tester.pumpAndSettle();
  }

  /// Flutter asserts that an obscured field is single-line.
  testWidgets('a covered multiline field stays multiline', (tester) async {
    await pumpField(tester, maxLines: 10);
    await cover(tester);

    expect(field(tester).obscureText, isFalse);
    expect(field(tester).maxLines, 10);
    expect(find.byType(PrivateCover), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a covered single-line field shows dots', (tester) async {
    await pumpField(tester, maxLines: 1);
    await cover(tester);

    expect(field(tester).obscureText, isTrue);
    expect(find.byType(PrivateCover), findsNothing);
  });

  testWidgets('holding the peek button uncovers the field, letting go covers '
      'it again', (tester) async {
    await pumpField(tester, maxLines: 1);
    await cover(tester);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byIcon(AppIcons.privacy)),
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 20));
    expect(field(tester).obscureText, isFalse);

    await gesture.up();
    await tester.pump();

    expect(field(tester).obscureText, isTrue);
  });

  testWidgets('tapping the eye reveals the field until it is tapped again', (
    tester,
  ) async {
    await pumpField(tester, maxLines: 1);
    await cover(tester);
    expect(field(tester).obscureText, isTrue);

    await tester.tap(find.byIcon(AppIcons.privacy));
    await tester.pump();
    expect(field(tester).obscureText, isFalse);

    await tester.tap(find.byIcon(AppIcons.reveal));
    await tester.pump();
    expect(field(tester).obscureText, isTrue);
  });

  testWidgets('a multiline secret keeps its height while dotted', (
    tester,
  ) async {
    await pumpField(tester, maxLines: 4);
    final open = tester.getSize(find.byType(TextField)).height;

    await pumpField(tester, maxLines: 4, obscureText: true);

    expect(field(tester).obscureText, isTrue);
    expect(tester.getSize(find.byType(TextField)).height, open);
  });

  testWidgets('a revealable secret carries one eye, the streamer mode or not', (
    tester,
  ) async {
    await pumpField(tester, maxLines: 1, obscureText: true, revealable: true);
    expect(find.byIcon(AppIcons.privacy), findsOneWidget);

    await cover(tester);
    expect(find.byIcon(AppIcons.privacy), findsOneWidget);
    expect(find.byIcon(AppIcons.reveal), findsNothing);

    await tester.tap(find.byIcon(AppIcons.privacy));
    await tester.pump();
    expect(field(tester).obscureText, isFalse);
  });

  testWidgets('a secret that is not revealable offers no eye under the '
      'streamer mode', (tester) async {
    await pumpField(tester, maxLines: 1, obscureText: true);
    await cover(tester);

    expect(find.byIcon(AppIcons.privacy), findsNothing);
    expect(field(tester).obscureText, isTrue);
  });

  testWidgets('a double tap reveals a covered multiline field until a second '
      'one covers it again', (tester) async {
    await pumpField(tester, maxLines: 10);
    await cover(tester);
    expect(find.text('Hold to show'), findsOneWidget);

    await doubleTapCover(tester);
    expect(find.text('Hold to show'), findsNothing);

    await doubleTapCover(tester);
    expect(find.text('Hold to show'), findsOneWidget);
  });

  group('the keyboard', () {
    Future<TextField> pumpInner(WidgetTester tester, AppTextField field) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: buildAppTheme(palette: AppColors.dark),
            home: Scaffold(body: field),
          ),
        ),
      );
      return tester.widget<TextField>(find.byType(TextField));
    }

    void expectLiteral(TextField inner, {required bool literal}) {
      expect(inner.autocorrect, !literal);
      expect(inner.enableSuggestions, !literal);
      expect(inner.smartQuotesType == SmartQuotesType.disabled, literal);
      expect(inner.smartDashesType == SmartDashesType.disabled, literal);
    }

    testWidgets('a plain field corrects and suggests', (tester) async {
      expectLiteral(
        await pumpInner(tester, const AppTextField()),
        literal: false,
      );
    });

    testWidgets('address, number, monospace and secret text is left as typed', (
      tester,
    ) async {
      for (final field in const [
        AppTextField(keyboardType: TextInputType.url),
        AppTextField(
          keyboardType: TextInputType.numberWithOptions(decimal: true),
        ),
        AppTextField(monospace: true),
        AppTextField(obscureText: true),
        AppTextField(literal: true),
      ]) {
        expectLiteral(await pumpInner(tester, field), literal: true);
      }
    });

    testWidgets('a monospace field may still ask for corrections', (
      tester,
    ) async {
      expectLiteral(
        await pumpInner(
          tester,
          const AppTextField(monospace: true, literal: false),
        ),
        literal: false,
      );
    });

    testWidgets('closing it takes the focus off the field typed in', (
      tester,
    ) async {
      await pumpInner(tester, const AppTextField());
      await tester.showKeyboard(find.byType(TextField));
      expect(tester.testTextInput.isVisible, isTrue);

      closeKeyboard();
      await tester.pump();

      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('closing it leaves a focused button focused', (tester) async {
      final button = FocusNode();
      addTearDown(button.dispose);
      await pumpInner(
        tester,
        AppTextField(
          suffix: TextButton(
            focusNode: button,
            onPressed: () {},
            child: const Text('Share'),
          ),
        ),
      );
      button.requestFocus();
      await tester.pump();

      closeKeyboard();
      await tester.pump();

      expect(button.hasPrimaryFocus, isTrue);
    });
  });

  group('a field that commits', () {
    final committed = <String>[];
    late TextEditingController controller;
    var accepts = true;

    setUp(() {
      committed.clear();
      accepts = true;
      controller = TextEditingController(text: '1.1.1.1');
    });

    tearDown(() => controller.dispose());

    Future<void> pumpCommitting(WidgetTester tester) => tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: buildAppTheme(palette: AppColors.dark),
          home: Scaffold(
            body: Column(
              children: [
                AppTextField(
                  controller: controller,
                  onCommit: (value) {
                    committed.add(value);
                    return accepts;
                  },
                ),
                const TextField(key: Key('other')),
              ],
            ),
          ),
        ),
      ),
    );

    testWidgets('Enter hands the value over once and marks it saved', (
      tester,
    ) async {
      await pumpCommitting(tester);
      await tester.enterText(find.byType(AppTextField), '9.9.9.9');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.tap(find.byKey(const Key('other')));
      await tester.pump();

      expect(committed, ['9.9.9.9']);
      expect(find.byIcon(AppIcons.check), findsOneWidget);

      await tester.enterText(find.byType(AppTextField), '9.9.9.');
      await tester.pump();
      expect(find.byIcon(AppIcons.check), findsNothing);
    });

    testWidgets('leaving the field commits, an untouched one does not', (
      tester,
    ) async {
      await pumpCommitting(tester);
      await tester.tap(find.byType(AppTextField));
      await tester.tap(find.byKey(const Key('other')));
      await tester.pump();
      expect(committed, isEmpty);

      await tester.enterText(find.byType(AppTextField), '8.8.8.8');
      await tester.tap(find.byKey(const Key('other')));
      await tester.pump();
      expect(committed, ['8.8.8.8']);
    });

    testWidgets('a refused value is tried again and is not marked', (
      tester,
    ) async {
      accepts = false;
      await pumpCommitting(tester);
      await tester.enterText(find.byType(AppTextField), 'nonsense');
      await tester.tap(find.byKey(const Key('other')));
      await tester.pump();
      expect(find.byIcon(AppIcons.check), findsNothing);

      await tester.tap(find.byType(AppTextField));
      await tester.tap(find.byKey(const Key('other')));
      await tester.pump();
      expect(committed, ['nonsense', 'nonsense']);
    });

    testWidgets('a screen closed over the field commits it on the way out', (
      tester,
    ) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            navigatorKey: navigator,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: buildAppTheme(palette: AppColors.dark),
            home: const Scaffold(),
          ),
        ),
      );
      unawaited(
        navigator.currentState?.push(
          MaterialPageRoute<void>(
            builder: (context) => Scaffold(
              body: AppTextField(
                controller: controller,
                onCommit: (value) {
                  committed.add(value);
                  return accepts;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(AppTextField), '4.4.4.4');

      navigator.currentState?.pop();
      await tester.pumpAndSettle();

      expect(committed, ['4.4.4.4']);
    });
  });

  group('on a remote', () {
    late TextEditingController controller;

    setUp(() => controller = TextEditingController());
    tearDown(() => controller.dispose());

    Future<void> pumpRemote(WidgetTester tester) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: buildAppTheme(palette: AppColors.dark),
            builder: (context, child) => RemoteNavigation(
              enabled: true,
              child: child ?? const SizedBox.shrink(),
            ),
            home: Scaffold(
              body: Column(
                children: [
                  TextButton(onPressed: () {}, child: const Text('Above')),
                  AppTextField(controller: controller, maxLines: 4),
                  TextButton(onPressed: () {}, child: const Text('Below')),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    bool editing(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField)).focusNode?.hasFocus ??
        false;

    bool focused(WidgetTester tester, String label) =>
        Focus.of(tester.element(find.text(label))).hasPrimaryFocus;

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    testWidgets('the arrows stop on the field without starting an edit', (
      tester,
    ) async {
      await pumpRemote(tester);

      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(editing(tester), isFalse);

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focused(tester, 'Below'), isTrue);
    });

    testWidgets('OK starts the edit, and the arrow past the end leaves it', (
      tester,
    ) async {
      await pumpRemote(tester);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.arrowDown);

      await press(tester, LogicalKeyboardKey.select);
      expect(editing(tester), isTrue);
      controller.value = const TextEditingValue(
        text: 'vpn://key',
        selection: TextSelection.collapsed(offset: 9),
      );
      await press(tester, LogicalKeyboardKey.arrowDown);

      expect(editing(tester), isFalse);
      expect(focused(tester, 'Below'), isTrue);
    });

    // Escape stands in for the remote's back key, which has no scan code.
    testWidgets('back ends the edit and keeps the screen', (tester) async {
      await pumpRemote(tester);
      await press(tester, LogicalKeyboardKey.tab);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.select);

      await press(tester, LogicalKeyboardKey.escape);

      expect(editing(tester), isFalse);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focused(tester, 'Above'), isTrue);
    });
  });

  group('the looks', () {
    Future<void> pumpLook(
      WidgetTester tester,
      FieldStyle look,
      Widget field,
    ) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: buildAppTheme(palette: AppColors.dark, fieldStyle: look),
            home: Scaffold(body: field),
          ),
        ),
      );
      // A new look reaches the field through the theme's own animation.
      await tester.pumpAndSettle();
    }

    double middleOf(WidgetTester tester, Finder finder) =>
        tester.getCenter(finder).dy;

    Matcher filledWith(Color color) =>
        isA<BoxDecoration>().having((box) => box.color, 'color', color);

    Decoration? groundOf(WidgetTester tester) => tester
        .widget<AnimatedContainer>(
          find.descendant(
            of: find.byType(AppTextField),
            matching: find.byType(AnimatedContainer),
          ),
        )
        .decoration;

    testWidgets('a row carries its label on the line of the value', (
      tester,
    ) async {
      await pumpLook(
        tester,
        FieldStyle.row,
        const AppTextField(header: 'Port'),
      );

      expect(
        middleOf(tester, find.text('Port')),
        moreOrLessEquals(
          middleOf(tester, find.byType(EditableText)),
          epsilon: 1,
        ),
      );
    });

    testWidgets('a plate, and a row with several lines, keep the label above', (
      tester,
    ) async {
      for (final (look, field) in const [
        (FieldStyle.plate, AppTextField(header: 'Port')),
        (FieldStyle.row, AppTextField(header: 'Port', maxLines: 3)),
      ]) {
        await pumpLook(tester, look, field);

        expect(
          middleOf(tester, find.text('Port')),
          lessThan(middleOf(tester, find.byType(EditableText))),
          reason: '$look',
        );
      }
    });

    testWidgets('only the classic look outlines the field', (tester) async {
      await pumpLook(tester, FieldStyle.classic, const AppTextField());
      expect(
        field(tester).decoration?.focusedBorder,
        isA<OutlineInputBorder>(),
      );

      await pumpLook(tester, FieldStyle.plate, const AppTextField());
      expect(field(tester).decoration?.focusedBorder, InputBorder.none);
    });

    testWidgets('a plate on a card takes a step above the card', (
      tester,
    ) async {
      await pumpLook(tester, FieldStyle.plate, const AppTextField());
      expect(groundOf(tester), filledWith(AppColors.dark.surface));

      await pumpLook(
        tester,
        FieldStyle.plate,
        const AppCard(child: AppTextField()),
      );
      expect(groundOf(tester), filledWith(AppColors.dark.surfaceRaised));
    });
  });
}
