import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_card.dart';
import 'package:verqis_client/shared/widgets/app_even_row.dart';
import 'package:verqis_client/shared/widgets/app_glyph_button.dart';
import 'package:verqis_client/shared/widgets/app_hint.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:verqis_client/shared/widgets/app_status_chain.dart';
import 'package:verqis_client/shared/widgets/private_text.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    double width = 400,
    double textScale = 1,
    bool reduceMotion = false,
    TextDirection direction = TextDirection.ltr,
    Set<PrivacyCategory> hidden = const {},
  }) => tester.pumpWidget(
    ProviderScope(
      overrides: [
        for (final category in PrivacyCategory.values)
          privacyHidesProvider(category)
              .overrideWithValue(hidden.contains(category)),
      ],
      child: MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(
            disableAnimations: reduceMotion,
            textScaler: TextScaler.linear(textScale),
          ),
          child: Directionality(
            textDirection: direction,
            child: Scaffold(
              body: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(width: width, child: child),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget stage({
    required bool value,
    ValueChanged<bool>? onChanged,
    VoidCallback? onWell,
  }) => AppStage(
    title: 'DPI bypass',
    status: value ? 'Works while connected' : 'Off',
    tone: value ? AppStatusTone.good : AppStatusTone.neutral,
    value: value,
    onChanged: onChanged,
    child: value
        ? AppEvenRow(
            children: [
              AppStageWell(
                icon: AppIcons.iconVideo,
                title: '2 services',
                onTap: onWell,
              ),
              const AppStageWell(
                icon: AppIcons.download,
                title: 'zapret2',
                tone: AppStatusTone.warning,
              ),
            ],
          )
        : null,
  );

  testWidgets('the whole header turns the switch and says its state', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final heard = <bool>[];
    await pump(tester, stage(value: true, onChanged: heard.add));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Works while connected'));
    expect(heard, [false]);
    expect(
      tester.getSemantics(find.text('DPI bypass')),
      matchesSemantics(
        label: 'DPI bypass\nWorks while connected',
        hasToggledState: true,
        isToggled: true,
        hasEnabledState: true,
        isEnabled: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    handle.dispose();
  });

  testWidgets('the dot before the status carries its tone', (tester) async {
    await pump(tester, stage(value: true, onChanged: (_) {}));
    await tester.pumpAndSettle();

    final dot = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(ExcludeSemantics),
            matching: find.byType(Container),
          )
          .first,
    );
    expect(
      dot.decoration,
      isA<BoxDecoration>().having(
        (decoration) => decoration.color,
        'color',
        AppColors.dark.success,
      ),
    );
  });

  testWidgets('no exhibits fold the bottom away', (tester) async {
    await pump(tester, stage(value: true, onChanged: (_) {}));
    await tester.pumpAndSettle();
    final open = tester.getSize(find.byType(AppStage)).height;

    await pump(tester, stage(value: false, onChanged: (_) {}));
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(AppStage)).height, lessThan(open));
    expect(find.text('zapret2'), findsNothing);
  });

  testWidgets('a well leading somewhere is a 48 dp button', (tester) async {
    final handle = tester.ensureSemantics();
    var opened = 0;
    await pump(
      tester,
      stage(value: true, onChanged: (_) {}, onWell: () => opened++),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('2 services'));
    expect(opened, 1);
    expect(
      tester.getSemantics(find.text('2 services')),
      matchesSemantics(
        label: '2 services',
        isButton: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    expect(
      tester
          .getSize(
            find.ancestor(
              of: find.text('zapret2'),
              matching: find.byType(AppStageWell),
            ),
          )
          .height,
      greaterThanOrEqualTo(kMinInteractiveDimension),
    );
    handle.dispose();
  });

  testWidgets('wells stand side by side and stack under large text', (
    tester,
  ) async {
    await pump(tester, stage(value: true, onChanged: (_) {}));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byType(AppStageWell).first).dy,
      tester.getTopLeft(find.byType(AppStageWell).last).dy,
    );
    expect(
      tester.getSize(find.byType(AppStageWell).first),
      tester.getSize(find.byType(AppStageWell).last),
    );

    await pump(tester, stage(value: true, onChanged: (_) {}), textScale: 1.5);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byType(AppStageWell).last).dy,
      greaterThan(tester.getBottomLeft(find.byType(AppStageWell).first).dy),
    );
  });

  testWidgets('the first well stands at the reading edge', (tester) async {
    await pump(
      tester,
      stage(value: true, onChanged: (_) {}),
      direction: TextDirection.rtl,
    );
    await tester.pumpAndSettle();

    expect(
      tester.getCenter(find.byType(AppStageWell).first).dx,
      greaterThan(tester.getCenter(find.byType(AppStageWell).last).dx),
    );
  });

  testWidgets('under reduced motion the bottom folds at once', (tester) async {
    await pump(
      tester,
      stage(value: true, onChanged: (_) {}),
      reduceMotion: true,
    );
    await pump(
      tester,
      stage(value: false, onChanged: (_) {}),
      reduceMotion: true,
    );
    await tester.pump();

    expect(find.text('zapret2'), findsNothing);
  });

  testWidgets('a well leading somewhere ends in a chevron, a chain link not', (
    tester,
  ) async {
    final forward = AppIcons.forwardOf(TextDirection.ltr);
    await pump(
      tester,
      Column(
        children: [
          AppStageWell(icon: AppIcons.server, title: 'Leads', onTap: () {}),
          const AppStageWell(icon: AppIcons.server, title: 'Stays'),
          AppStatusChain(
            label: 'Answering now',
            steps: [
              AppStatusStep(icon: AppIcons.server, title: 'Link', onTap: () {}),
            ],
          ),
        ],
      ),
    );

    Finder chevronIn(String title) => find.descendant(
      of: find.ancestor(
        of: find.text(title),
        matching: find.byType(AppStageWell),
      ),
      matching: find.byIcon(forward),
    );
    expect(chevronIn('Leads'), findsOneWidget);
    expect(chevronIn('Stays'), findsNothing);
    expect(chevronIn('Link'), findsNothing);
    expect(
      tester.getTopRight(chevronIn('Leads')).dx,
      greaterThan(tester.getTopRight(find.text('Leads')).dx),
    );
  });

  testWidgets('a narrow well stands its icon over the words', (tester) async {
    Widget pair() => const AppEvenRow(
      children: [
        AppStageWell(icon: AppIcons.server, title: 'Before connecting'),
        AppStageWell(icon: AppIcons.server, title: 'When it drops'),
      ],
    );

    await pump(tester, pair(), width: 360);
    final icon = tester.getRect(find.byIcon(AppIcons.server).first);
    final words = tester.getRect(find.text('Before connecting'));
    expect(icon.bottom, lessThanOrEqualTo(words.top));

    await pump(tester, pair(), width: 600);
    expect(
      tester.getCenter(find.byIcon(AppIcons.server).first).dx,
      lessThan(tester.getTopLeft(find.text('Before connecting')).dx),
    );
  });

  testWidgets('a status that wraps keeps its dot at the first line', (
    tester,
  ) async {
    await pump(
      tester,
      const AppStatusLine(
        text: 'Works while the tunnel is up and through every restart of it',
        tone: AppStatusTone.good,
      ),
      width: 160,
    );

    final dot = tester.getRect(
      find.descendant(
        of: find.byType(AppStatusLine),
        matching: find.byType(Container),
      ),
    );
    final text = tester.getRect(find.byType(Text));
    expect(text.height, greaterThan(dot.height * 3));
    expect(dot.center.dy, lessThan(text.top + text.height / 3));
  });

  testWidgets(
    'a status line and a hint under it keep their words on one line',
    (tester) async {
      await pump(
        tester,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: const AppSpacing().xs),
              child: const AppStatusLine(
                text: 'Two channels',
                tone: AppStatusTone.good,
              ),
            ),
            const AppHint(title: 'Each packet goes both ways'),
          ],
        ),
      );

      expect(
        tester.getTopLeft(find.text('Two channels')).dx,
        tester.getTopLeft(find.text('Each packet goes both ways')).dx,
        reason: 'inset as the hint insets its own line',
      );
    },
  );

  testWidgets('a status line leading somewhere is a 48 dp button ending in a '
      'chevron', (tester) async {
    final handle = tester.ensureSemantics();
    var opened = 0;
    await pump(
      tester,
      AppStatusLine(
        text: 'No resolver on the server',
        onTap: () => opened++,
        tapHint: 'Install in Services',
      ),
    );

    await tester.tap(find.text('No resolver on the server'));
    expect(opened, 1);
    expect(find.byIcon(AppIcons.forwardOf(TextDirection.ltr)), findsOneWidget);
    expect(
      tester.getSize(find.byType(AppStatusLine)).height,
      greaterThanOrEqualTo(kMinInteractiveDimension),
    );
    expect(
      tester.getSemantics(find.text('No resolver on the server')),
      matchesSemantics(
        label: 'No resolver on the server',
        hint: 'Install in Services',
        isButton: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );

    await pump(tester, const AppStatusLine(text: 'Off'));
    expect(find.byIcon(AppIcons.forwardOf(TextDirection.ltr)), findsNothing);
    handle.dispose();
  });

  testWidgets('a well with a share fills that much of its bar and says it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(
      tester,
      const AppStageWell(
        icon: AppIcons.quota,
        title: '250 KB of 1 MB',
        detail: 'Tunnel log',
        fill: 0.25,
      ),
    );

    final bar = find.byType(FractionallySizedBox);
    expect(tester.widget<FractionallySizedBox>(bar).widthFactor, 0.25);
    expect(
      tester.getTopLeft(bar).dy,
      greaterThan(tester.getBottomLeft(find.text('Tunnel log')).dy),
    );
    expect(find.semantics.byValue('25%'), findsOne);

    await pump(
      tester,
      const AppStageWell(icon: AppIcons.quota, title: 'Up to 1 MB'),
    );
    expect(find.byType(FractionallySizedBox), findsNothing);
    handle.dispose();
  });

  testWidgets('a well covers its title and its detail each by its own '
      'category', (tester) async {
    Widget well() => const AppStageWell(
      icon: AppIcons.transportWifi,
      title: 'Home-5G',
      titlePrivacy: PrivacyCategory.names,
      detail: '192.168.1.0/24',
      detailPrivacy: PrivacyCategory.addresses,
    );

    await pump(tester, well(), hidden: {PrivacyCategory.addresses});
    expect(find.text('Home-5G'), findsOneWidget);
    expect(find.text('192.168.1.0/24'), findsNothing);

    await pump(tester, well(), hidden: {PrivacyCategory.names});
    expect(find.text('Home-5G'), findsNothing);
    expect(find.text('192.168.1.0/24'), findsOneWidget);
  });

  testWidgets('a well that acts ends in its glyph and says what a tap does', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    var copied = 0;
    await pump(
      tester,
      AppStageWell(
        title: 'socks5h://127.0.0.1:1080',
        monospace: true,
        onTap: () => copied++,
        action: (glyph: AppIcons.copy, hint: 'Copy'),
      ),
    );

    await tester.tap(find.text('socks5h://127.0.0.1:1080'));
    expect(copied, 1);
    expect(find.byIcon(AppIcons.copy), findsOneWidget);
    expect(find.byIcon(AppIcons.forwardOf(TextDirection.ltr)), findsNothing);
    expect(
      tester.getSemantics(find.text('socks5h://127.0.0.1:1080')),
      matchesSemantics(
        label: 'socks5h://127.0.0.1:1080',
        hint: 'Copy',
        isButton: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('a covered value under a well that acts answers the first tap', (
    tester,
  ) async {
    var copied = 0;
    await pump(
      tester,
      AppStageWell(
        title: 'http://192.168.1.5:1080',
        titlePrivacy: PrivacyCategory.addresses,
        onTap: () => copied++,
        action: (glyph: AppIcons.copy, hint: 'Copy'),
      ),
      hidden: {PrivacyCategory.addresses},
    );

    await tester.tap(find.textContaining('•'));
    await tester.pump();

    expect(copied, 1);
    expect(find.text('http://192.168.1.5:1080'), findsNothing);
  });

  testWidgets('a well that acts shows its covered value by an eye, which the '
      'streamer mode alone puts there', (tester) async {
    var copied = 0;
    Widget well() => AppStageWell(
      title: '203.0.113.40:55424',
      titlePrivacy: PrivacyCategory.addresses,
      onTap: () => copied++,
      action: (glyph: AppIcons.copy, hint: 'Copy'),
    );

    await pump(tester, well());
    expect(find.byIcon(AppIcons.reveal), findsNothing);

    await pump(tester, well(), hidden: {PrivacyCategory.addresses});
    await tester.tap(find.byIcon(AppIcons.reveal));
    await tester.pump();
    expect(find.text('203.0.113.40:55424'), findsOneWidget);
    expect(copied, 0);

    await tester.tap(find.text('203.0.113.40:55424'));
    expect(copied, 1);
  });

  group('a sealed well', () {
    const secret = 'cPrivateKeyOfTheClient0123456789abcdefghij=';

    Widget sealed({VoidCallback? onTap}) => AppStageWell(
      title: secret,
      detail: 'Client private key',
      monospace: true,
      titlePrivacy: PrivacyCategory.secrets,
      sealed: true,
      onTap: onTap,
      action: onTap == null ? null : (glyph: AppIcons.copy, hint: 'Copy'),
    );

    testWidgets('stands covered with the streamer mode off, unheard by a '
        'screen reader, and copies so', (tester) async {
      final handle = tester.ensureSemantics();
      var copied = 0;
      await pump(tester, sealed(onTap: () => copied++));

      expect(find.text(secret), findsNothing);
      expect(find.text(PrivateText.dotsFor(secret)), findsOneWidget);
      expect(find.semantics.byLabel(RegExp('•')), findsNothing);

      await tester.tap(find.text(PrivateText.dotsFor(secret)));
      expect(copied, 1);
      handle.dispose();
    });

    for (final hidden in [false, true]) {
      testWidgets('its eye shows it and covers it again, the streamer mode '
          '${hidden ? 'on' : 'off'}', (tester) async {
        await pump(
          tester,
          sealed(onTap: () {}),
          hidden: {if (hidden) PrivacyCategory.secrets},
        );

        expect(
          tester.getSize(find.byType(AppGlyphButton)),
          const Size.square(kMinInteractiveDimension),
        );
        expect(find.byTooltip('Show'), findsOneWidget);

        await tester.tap(find.byIcon(AppIcons.reveal));
        await tester.pump();
        expect(find.text(secret), findsOneWidget);
        expect(find.byTooltip('Hide'), findsOneWidget);

        await tester.tap(find.byIcon(AppIcons.hide));
        await tester.pump();
        expect(find.text(secret), findsNothing);
      });
    }

    testWidgets('forgets what it showed once its screen is covered', (
      tester,
    ) async {
      await pump(
        tester,
        Builder(
          builder: (context) => Column(
            children: [
              sealed(),
              TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const Text('Next')),
                ),
                child: const Text('Open'),
              ),
            ],
          ),
        ),
      );

      await tester.tap(find.byIcon(AppIcons.reveal));
      await tester.pump();
      expect(find.text(secret), findsOneWidget);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();

      expect(find.text(secret), findsNothing);
    });
  });

  testWidgets('a well takes a picture for its mark, in its tone', (
    tester,
  ) async {
    await pump(
      tester,
      AppStageWell(
        leading: Builder(
          builder: (context) => Icon(
            AppIcons.server,
            color: IconTheme.of(context).color,
            size: IconTheme.of(context).size,
          ),
        ),
        title: 'Home server',
        tone: AppStatusTone.good,
      ),
    );

    final mark = tester.widget<Icon>(find.byIcon(AppIcons.server));
    expect(mark.color, AppColors.dark.success);
    expect(mark.size, AppIconSize.md);
    expect(
      tester.getTopRight(find.byIcon(AppIcons.server)).dx,
      lessThan(tester.getTopLeft(find.text('Home server')).dx),
    );
  });

  testWidgets('a status line with details unfolds them in place and says so', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await pump(
      tester,
      const AppStatusLine(
        text: 'Names partly in force',
        tone: AppStatusTone.warning,
        details: 'Some rules wait for the next connection.',
      ),
      reduceMotion: true,
    );

    expect(find.text('Some rules wait for the next connection.'), findsNothing);
    expect(
      tester.getSize(find.byType(AppStatusLine)).height,
      greaterThanOrEqualTo(kMinInteractiveDimension),
    );
    expect(
      tester.getSemantics(find.text('Names partly in force')),
      matchesSemantics(
        label: 'Names partly in force',
        isButton: true,
        hasExpandedState: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );

    await tester.tap(find.text('Names partly in force'));
    await tester.pumpAndSettle();

    expect(
      find.text('Some rules wait for the next connection.'),
      findsOneWidget,
    );
    expect(find.byIcon(AppIcons.collapse), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Names partly in force')),
      matchesSemantics(
        label: 'Names partly in force',
        isButton: true,
        hasExpandedState: true,
        isExpanded: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('a chain on a stage stands on it bare and covers a named '
      'step', (tester) async {
    await pump(
      tester,
      const AppStage(
        title: 'Path of traffic',
        status: 'Set up',
        child: AppStatusChain.onStage(
          steps: [
            AppStatusStep(icon: AppIcons.devicePhone, title: 'Device'),
            AppStatusStep(
              icon: AppIcons.server,
              title: 'Amsterdam',
              titlePrivacy: PrivacyCategory.names,
              detail: 'Entry',
            ),
          ],
        ),
      ),
      hidden: {PrivacyCategory.names},
    );

    expect(find.byType(AppCard), findsOneWidget);
    expect(find.text('Amsterdam'), findsNothing);
    expect(find.text('Entry'), findsOneWidget);
    expect(find.text('Device'), findsOneWidget);
  });
}
