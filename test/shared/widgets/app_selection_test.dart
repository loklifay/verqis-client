import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/domain/settings/glass_look.dart';
import 'package:verqis_client/domain/settings/switch_style.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    TextDirection direction = TextDirection.ltr,
    Set<PrivacyCategory> hidden = const {},
    SwitchLook look = SwitchLook.rockerPreset,
  }) => tester.pumpWidget(
    ProviderScope(
      overrides: [
        for (final category in PrivacyCategory.values)
          privacyHidesProvider(category)
              .overrideWithValue(hidden.contains(category)),
      ],
      child: MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark, switchLook: look),
        home: Directionality(
          textDirection: direction,
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    ),
  );

  group('a switch', () {
    testWidgets('turns over once a press, inside its row too', (tester) async {
      final heard = <bool>[];
      await pump(
        tester,
        AppSwitchTile(title: 'Kill switch', value: false, onChanged: heard.add),
      );

      await tester.tap(find.byType(AppSwitch));
      await tester.tap(find.text('Kill switch'));

      expect(heard, [true, true]);
    });

    testWidgets('a disabled one is dimmed and answers nothing', (tester) async {
      await pump(
        tester,
        const AppSwitch(value: true, onChanged: null, label: 'Kill switch'),
      );

      await tester.tap(find.byType(AppSwitch));

      expect(
        tester.widget<Opacity>(find.byType(Opacity)).opacity,
        controlDisabledOpacity,
      );
      expect(
        tester.getSemantics(find.byType(AppSwitch)),
        matchesSemantics(
          label: 'Kill switch',
          hasToggledState: true,
          isToggled: true,
          hasEnabledState: true,
        ),
      );
    });

    testWidgets('its plate sits at the end on either side', (tester) async {
      Future<double> thumbOffset(TextDirection direction) async {
        await pump(
          tester,
          AppSwitch(value: true, onChanged: (_) {}, label: 'On'),
          direction: direction,
        );
        final track = tester.getCenter(find.byType(AppSwitch));
        final plate = tester.getCenter(
          find.descendant(
            of: find.byType(AppSwitch),
            matching: find.byType(CustomPaint),
          ),
        );
        return plate.dx - track.dx;
      }

      expect(await thumbOffset(TextDirection.ltr), greaterThan(0));
      expect(await thumbOffset(TextDirection.rtl), lessThan(0));
    });

    testWidgets('names itself alone, and leaves that to its row', (
      tester,
    ) async {
      await pump(
        tester,
        AppSwitch(value: false, onChanged: (_) {}, label: 'Kill switch'),
      );
      expect(
        tester.getSemantics(find.byType(AppSwitch)),
        matchesSemantics(
          label: 'Kill switch',
          hasToggledState: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );

      await pump(
        tester,
        AppSwitchTile(title: 'Kill switch', value: false, onChanged: (_) {}),
      );
      expect(find.bySemanticsLabel('Kill switch'), findsOneWidget);
    });

    testWidgets('its row covers the title and the subtitle each by its own '
        'category', (tester) async {
      Widget row() => AppSwitchTile(
        title: 'Home-5G',
        titlePrivacy: PrivacyCategory.names,
        subtitle: '203.0.113.7:4242',
        subtitlePrivacy: PrivacyCategory.addresses,
        value: true,
        onChanged: (_) {},
      );

      await pump(tester, row(), hidden: {PrivacyCategory.addresses});
      expect(find.text('Home-5G'), findsOneWidget);
      expect(find.text('203.0.113.7:4242'), findsNothing);

      await pump(tester, row(), hidden: {PrivacyCategory.names});
      expect(find.text('Home-5G'), findsNothing);
      expect(find.text('203.0.113.7:4242'), findsOneWidget);
    });
  });

  group('the round style', () {
    testWidgets('draws a round thumb on a rounded track that still turns', (
      tester,
    ) async {
      final heard = <bool>[];
      await pump(
        tester,
        AppSwitch(value: false, onChanged: heard.add, label: 'Kill switch'),
        look: SwitchLook.roundPreset,
      );

      final track = tester.getSize(
        find.descendant(
          of: find.byType(AppSwitch),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
      );
      expect(track.width, lessThan(track.height * 2));
      await tester.tap(find.byType(AppSwitch));
      expect(heard, [true]);
    });

    testWidgets('checks its box with the check glyph', (tester) async {
      await pump(
        tester,
        AppCheckbox(value: true, onChanged: (_) {}, label: 'Remember'),
        look: SwitchLook.roundPreset,
      );

      expect(
        find.descendant(
          of: find.byType(AppCheckbox),
          matching: find.byIcon(AppIcons.check),
        ),
        findsOneWidget,
      );
    });
  });

  group('a checkbox', () {
    testWidgets('turns over once a press, inside its row too', (tester) async {
      final heard = <bool>[];
      await pump(
        tester,
        AppCheckboxTile(title: 'Telegram', value: true, onChanged: heard.add),
      );

      await tester.tap(find.byType(AppCheckbox));
      await tester.tap(find.text('Telegram'));

      expect(heard, [false, false]);
    });

    testWidgets('its row and a switch row stand flush where asked', (
      tester,
    ) async {
      await pump(
        tester,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              AppCheckboxTile(
                title: 'Telegram',
                value: true,
                onChanged: (_) {},
                flush: true,
              ),
              AppSwitchTile(
                title: 'Kill switch',
                value: true,
                onChanged: (_) {},
                flush: true,
              ),
            ],
          ),
        ),
      );

      expect(tester.getTopLeft(find.text('Telegram')).dx, 16);
      expect(tester.getTopLeft(find.text('Kill switch')).dx, 16);
    });

    testWidgets('says it is checked rather than toggled', (tester) async {
      await pump(
        tester,
        AppCheckbox(value: true, onChanged: (_) {}, label: 'Telegram'),
      );

      expect(
        tester.getSemantics(find.byType(AppCheckbox)),
        matchesSemantics(
          label: 'Telegram',
          hasCheckedState: true,
          isChecked: true,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
    });
  });

  group('the looks built of choices', () {
    testWidgets('draw every combination within the pressed box', (
      tester,
    ) async {
      for (final shape in SwitchShape.values) {
        for (final track in SwitchTrack.values) {
          for (final filled in [true, false]) {
            for (final marks in SwitchMarks.values) {
              for (final thumb in SwitchThumb.values) {
                final look = SwitchLook(
                  shape: shape,
                  track: track,
                  filled: filled,
                  marks: marks,
                  thumb: thumb,
                  glow: true,
                );
                for (final value in [false, true]) {
                  await pump(
                    tester,
                    AppSwitch(value: value, onChanged: (_) {}, label: 'Ping'),
                    look: look,
                  );
                  final drawn = tester.getSize(
                    find.descendant(
                      of: find.byType(AppSwitch),
                      matching: find.byType(TweenAnimationBuilder<double>),
                    ),
                  );
                  expect(
                    drawn.height,
                    lessThanOrEqualTo(kMinInteractiveDimension),
                    reason: '$look',
                  );
                  expect(tester.takeException(), isNull, reason: '$look');
                }
              }
            }
          }
        }
      }
    });

    testWidgets('an unfilled look outlines its checked box', (tester) async {
      await pump(
        tester,
        AppCheckbox(value: true, onChanged: (_) {}, label: 'Remember'),
        look: SwitchLook.outlinePreset,
      );

      final box = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byType(AppCheckbox),
          matching: find.byType(AnimatedContainer),
        ),
      );
      final decoration = box.decoration;
      expect(decoration, isA<BoxDecoration>());
      expect(
        (decoration as BoxDecoration?)?.color,
        isNot(AppColors.dark.accent),
      );
    });

    testWidgets('glows around what is on under the Glass theme alone', (
      tester,
    ) async {
      List<BoxShadow>? glowOf(WidgetTester tester) {
        final decorated = tester.widgetList<Container>(
          find.descendant(
            of: find.byType(AppSwitch),
            matching: find.byType(Container),
          ),
        );
        return [
          for (final container in decorated)
            if (container.decoration case BoxDecoration(:final boxShadow?))
              ...boxShadow,
        ];
      }

      final look = SwitchLook.roundPreset.copyWith(glow: true);
      for (final glass in [null, const GlassLook()]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: buildAppTheme(
              palette: AppColors.dark,
              glass: glass,
              switchLook: look,
            ),
            home: Scaffold(
              body: Center(
                child: AppSwitch(value: true, onChanged: (_) {}, label: 'Ping'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(glowOf(tester), glass == null ? isEmpty : isNotEmpty);
      }
    });
  });
}
