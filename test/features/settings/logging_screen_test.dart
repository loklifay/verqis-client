import 'dart:async';

import 'package:verqis_client/core/logging/redaction.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/logging/app_logger.dart';
import 'package:verqis_client/data/share/share_providers.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/features/settings/logging_providers.dart';
import 'package:verqis_client/features/settings/logging_screen.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:verqis_client/shared/widgets/app_glyph_button.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_segmented.dart';
import 'package:verqis_client/shared/widgets/search_field.dart';
import 'package:verqis_client/shared/widgets/text_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/share/fake_file_exchange.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';
import '../wait_for.dart';

void main() {
  late FakeTunnelChannel channel;
  late FakeFileExchange picker;
  late SharedPreferencesWithCache preferences;
  late ProviderContainer container;
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  Future<void> build({bool desktop = true}) async {
    container = ProviderContainer(
      overrides: [
        ...TestStores().overrides,
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        fileExchangeProvider.overrideWithValue(picker),
        onDesktopHostProvider.overrideWithValue(desktop),
      ],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    picker = FakeFileExchange();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    AppLogger.clearRecent();
    AppLogger.enabled = true;
    await build();
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
    AppLogger.clearRecent();
  });

  Future<void> pumpLogs(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.logging);
    await tester.pumpAndSettle();
  }

  Future<void> keepLogs() async {
    await preferences.setBool(loggingEnabledKey, true);
    await build();
  }

  Future<void> showService(WidgetTester tester) async {
    await tester.tap(find.text('Service'));
    await tester.pumpAndSettle();
  }

  testWidgets('with logging off the screen offers to turn them on instead '
      'of a source', (tester) async {
    channel.logText = 'tunnel is up';
    await pumpLogs(tester);
    await showService(tester);

    expect(find.text('tunnel is up'), findsNothing);
    expect(find.text(l10n.loggingOffTitle), findsOneWidget);
    expect(find.text(l10n.loggingOffServiceMessage), findsOneWidget);

    await tester.tap(find.text(l10n.loggingTurnOn));
    await tester.pumpAndSettle();

    expect(container.read(loggingEnabledControllerProvider), isTrue);
    expect(find.text('tunnel is up'), findsOneWidget);
  });

  testWidgets('an empty log says so instead of showing a blank field', (
    tester,
  ) async {
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);

    expect(find.text('Nothing has been written yet.'), findsOneWidget);
  });

  testWidgets('a log that is only whitespace counts as empty too', (
    tester,
  ) async {
    channel.logText = '   \n  \n';
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);

    expect(find.text('Nothing has been written yet.'), findsOneWidget);
  });

  testWidgets('clearing is held to and then empties the source', (
    tester,
  ) async {
    channel.logText = 'tunnel is up';
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);
    expect(find.text('tunnel is up'), findsOneWidget);

    await tester.tap(find.byType(AppHoldButton));
    await tester.pumpAndSettle();
    expect(channel.logsCleared, 0, reason: 'a tap cleared what a hold should');

    await tester.holdToConfirm(find.byType(AppHoldButton));
    await tester.pumpAndSettle();

    expect(channel.logsCleared, 1);
    expect(find.text('tunnel is up'), findsNothing);
  });

  testWidgets('the clear button spins until the emptied log is read back', (
    tester,
  ) async {
    channel.logText = 'tunnel is up';
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);
    final reread = channel.logsHeld = Completer<void>();

    await tester.holdToConfirm(find.byType(AppHoldButton));
    await tester.pump();

    final clear = tester.widget<AppHoldButton>(find.byType(AppHoldButton));
    expect(clear.loading, isTrue);
    expect(clear.onConfirmed, isNull);

    reread.complete();
    await tester.pumpAndSettle();

    expect(
      tester.widget<AppHoldButton>(find.byType(AppHoldButton)).loading,
      isFalse,
    );
  });

  testWidgets('a clear the service could not keep says so and still empties '
      'the view', (tester) async {
    channel
      ..logText = 'tunnel is up'
      ..clearFailure = const StorageFailure(StorageFailureReason.writeFailed);
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);
    final shown = <String>[];
    container.listen(
      toastQueueProvider,
      (_, next) => shown.addAll(next.visible.map((toast) => toast.title)),
    );

    await tester.holdToConfirm(find.byType(AppHoldButton));
    await tester.pumpAndSettle();

    expect(shown, contains(l10n.loggingClearUnsaved));
    expect(find.text('tunnel is up'), findsNothing);
  });

  testWidgets('a late answer of the service neither shows nor leaves as '
      "the app's log", (tester) async {
    channel.logText = 'service line';
    await keepLogs();
    AppLogger('test').info('app line');
    await pumpLogs(tester);
    final late = channel.logsHeld = Completer<void>();
    await tester.tap(find.text('Service'));
    await tester.pump();
    final save = find.widgetWithIcon(AppGlyphButton, AppIcons.exportConfig);
    expect(tester.widget<AppGlyphButton>(save).onPressed, isNull);

    await tester.tap(find.text('Application'));
    await tester.pumpAndSettle();
    late.complete();
    await tester.pumpAndSettle();

    expect(find.textContaining('app line'), findsOneWidget);
    expect(find.textContaining('service line'), findsNothing);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(picker.saved.single.fileName, 'verqis-app.log');
    expect(picker.saved.single.text, contains('app line'));
    expect(picker.saved.single.text, isNot(contains('service line')));
  });

  testWidgets('a short window with large text scrolls to the clear button '
      'instead of overflowing', (tester) async {
    channel.boundsLogSize = true;
    await keepLogs();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 780);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.logging);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byType(AppHoldButton),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byType(AppHoldButton));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(AppHoldButton).hitTestable(), findsOneWidget);
  });

  testWidgets('what leaves in a file is redacted a second time', (
    tester,
  ) async {
    channel.logText =
        'endpoint 203.0.113.7:51820 key '
        'yAnz5TF+lXXJte14tji3zlMNq+hd2rYUIgJBgB3fBmk=';
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);

    await tester.tap(
      find.widgetWithIcon(AppGlyphButton, AppIcons.exportConfig),
    );
    await tester.pumpAndSettle();

    final written = picker.saved.single.text;
    expect(written, isNot(contains('203.0.113.7')));
    expect(written, isNot(contains('yAnz5TF')));
    expect(written, matches(RegExp(r'endpoint <ip:[0-9a-f]{6}>:51820')));
  });

  testWidgets('a search follows the streamer mode turned on and off and '
      'finds a line by its alias', (tester) async {
    channel.logText = 'endpoint 203.0.113.7:51820\nhandshake done';
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);
    final privacy = container.read(privacyControllerProvider.notifier);

    await tester.enterText(find.byType(TextField), '<ip:');
    await tester.pumpAndSettle();
    expect(find.textContaining('endpoint'), findsNothing);

    await privacy.setEnabled(enabled: true);
    await privacy.setCategory(PrivacyCategory.logs, hidden: true);
    await tester.pumpAndSettle();
    expect(
      find.textContaining(RegExp(r'^endpoint <ip:[0-9a-f]{6}>:51820$')),
      findsOneWidget,
    );

    await privacy.setEnabled(enabled: false);
    await tester.enterText(find.byType(TextField), '51820');
    await tester.pumpAndSettle();
    expect(find.text('endpoint 203.0.113.7:51820'), findsOneWidget);

    await tester.tap(find.text('Application'));
    await tester.pumpAndSettle();
    expect(find.textContaining('203.0.113.7'), findsNothing);
  });

  testWidgets('the streamer mode covers the query and gives it back', (
    tester,
  ) async {
    await keepLogs();
    await pumpLogs(tester);
    final privacy = container.read(privacyControllerProvider.notifier);
    bool dotted() => tester
        .widget<EditableText>(
          find.descendant(
            of: find.byType(SearchField),
            matching: find.byType(EditableText),
          ),
        )
        .obscureText;

    await tester.enterText(find.byType(TextField), '203.0.113.7');
    await tester.pumpAndSettle();
    expect(dotted(), isFalse);

    await privacy.setEnabled(enabled: true);
    await privacy.setCategory(PrivacyCategory.logs, hidden: true);
    await tester.pumpAndSettle();
    expect(dotted(), isTrue);

    await privacy.setEnabled(enabled: false);
    await tester.pumpAndSettle();
    expect(dotted(), isFalse);
    expect(find.text('203.0.113.7'), findsOneWidget);
  });

  /// Past the length that is redacted apart.
  String longLog(String line) => [
    line,
    for (var i = 0; i < 4000; i++) 'filler line $i of a long log',
  ].join('\n');

  /// Lets the isolate answer, until [done].
  Future<void> waitApart(WidgetTester tester, bool Function() done) =>
      waitFor(tester, done);

  testWidgets('a long log leaves whole and redacted whichever way it goes', (
    tester,
  ) async {
    channel.logText = longLog('endpoint 203.0.113.7:51820');
    final expected = redactSensitive(channel.logText);
    final copied = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied.add(call.arguments);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);
    await tester.enterText(find.byType(TextField), 'endpoint');
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(l10n.commonCopy));
    await tester.tap(find.byTooltip(l10n.loggingExport));
    await tester.tap(find.byTooltip(l10n.commonShare));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(picker.saved, isEmpty);
    await waitApart(
      tester,
      () =>
          copied.isNotEmpty &&
          picker.saved.length == 2 &&
          picker.sentFiles.isNotEmpty,
    );
    await tester.pumpAndSettle();

    expect(copied, [
      {'text': expected},
    ]);
    expect(picker.sentFiles, [
      (fileName: 'verqis-service.log', text: expected),
    ]);
    for (final file in picker.saved) {
      expect(file.fileName, 'verqis-service.log');
      expect(file.text, expected);
    }
  });

  testWidgets('a log cleared, left or swapped for another source while it is '
      'redacted does not leave', (tester) async {
    final log = longLog('endpoint 203.0.113.7:51820');
    await keepLogs();
    await pumpLogs(tester);
    Future<void> save() async {
      await tester.tap(find.byTooltip(l10n.loggingExport));
      expect(redactionsApart, isPositive);
    }

    Future<void> settleApart() async {
      await waitApart(tester, () => redactionsApart == 0);
      await tester.pumpAndSettle();
    }

    channel.logText = log;
    await showService(tester);
    await save();
    await tester.tap(find.text('Application'));
    await settleApart();
    expect(picker.saved, isEmpty);

    await showService(tester);
    await save();
    await tester.holdToConfirm(find.byType(AppHoldButton));
    await settleApart();
    expect(channel.logsCleared, 1);
    expect(picker.saved, isEmpty);

    channel.logText = log;
    await tester.tap(find.text('Application'));
    await tester.pumpAndSettle();
    await showService(tester);
    await save();
    container.read(routerProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();
    await settleApart();
    expect(picker.saved, isEmpty);
  });

  testWidgets('following a log that stays the same does not redact it again, '
      'until a line or the alias key changes', (tester) async {
    const address = '203.0.113.7';
    channel.logText = longLog('endpoint $address:51820');
    await keepLogs();
    await pumpLogs(tester);
    final privacy = container.read(privacyControllerProvider.notifier);
    await privacy.setEnabled(enabled: true);
    await privacy.setCategory(PrivacyCategory.logs, hidden: true);
    await showService(tester);
    String? shown() => tester.widget<TextPanel>(find.byType(TextPanel)).text;
    await waitApart(tester, () => shown() != null);
    final first = shown();
    expect(first, redactSensitive(channel.logText));

    Future<void> reread() async {
      channel.logText = String.fromCharCodes(channel.logText.codeUnits);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
    }

    await tester.tap(find.byTooltip(l10n.loggingFollow));
    await tester.pump();
    for (var turn = 0; turn < 5; turn++) {
      await reread();
      expect(shown(), same(first));
    }

    channel.logText = channel.logText.replaceFirst('endpoint', 'Endpoint');
    await reread();
    expect(shown(), isNull);
    await waitApart(tester, () => shown() != null);
    expect(shown(), startsWith('Endpoint <ip:'));

    final before = shown();
    rotateLogAliases();
    await reread();
    expect(shown(), isNull);
    await waitApart(tester, () => shown() != null);
    expect(shown(), isNot(before));
    expect(shown(), redactSensitive(channel.logText));

    channel.logsFailure = const TunnelFailure(
      TunnelFailureReason.serviceUnavailable,
    );
    await reread();
    channel.logsFailure = null;
    await reread();
    await waitApart(tester, () => shown() != null);
    expect(shown(), redactSensitive(channel.logText));

    await tester.tap(find.byTooltip(l10n.loggingFollowStop));
    await tester.pumpAndSettle();
  });

  testWidgets('a long log is redacted apart, never shown raw meanwhile, and '
      'with the aliases of this side', (tester) async {
    const line = 'endpoint 203.0.113.7:51820';
    channel.logText = longLog(line);
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);
    final privacy = container.read(privacyControllerProvider.notifier);
    await tester.enterText(find.byType(TextField), '51820');
    await privacy.setEnabled(enabled: true);
    await privacy.setCategory(PrivacyCategory.logs, hidden: true);
    await tester.pumpAndSettle();
    expect(find.textContaining('203.0.113.7'), findsNothing);

    final redacted = find.text(redactSensitive(line));
    await waitApart(tester, () => redacted.evaluate().isNotEmpty);

    expect(redacted, findsOneWidget);
  });

  testWidgets('a search counts the lines it keeps and marks what it found', (
    tester,
  ) async {
    channel.logText = 'handshake done\nendpoint up\nHandshake again';
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);

    await tester.enterText(find.byType(TextField), 'handshake');
    await tester.pumpAndSettle();

    expect(find.text(l10n.loggingSearchMatches(2)), findsOneWidget);
    final shown = tester.widget<SelectableText>(
      find.descendant(
        of: find.byType(TextPanel),
        matching: find.byType(SelectableText),
      ),
    );
    final marked = [
      for (final span in shown.textSpan!.children!)
        if (span.style?.backgroundColor != null) (span as TextSpan).text,
    ];
    expect(marked, ['handshake', 'Handshake']);
  });

  group('the lines around a match', () {
    String shown(WidgetTester tester) => tester
        .widget<SelectableText>(
          find.descendant(
            of: find.byType(TextPanel),
            matching: find.byType(SelectableText),
          ),
        )
        .textSpan!
        .toPlainText();

    Future<void> search(WidgetTester tester, List<String> lines) async {
      channel.logText = lines.join('\n');
      await keepLogs();
      await pumpLogs(tester);
      await showService(tester);
      await tester.enterText(find.byType(TextField), 'hit');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(l10n.loggingContext));
      await tester.pumpAndSettle();
    }

    testWidgets('join where they meet and part where lines are left out', (
      tester,
    ) async {
      await search(tester, [
        'hit first',
        'a',
        'b',
        'c',
        'd',
        'e',
        'hit two',
        'hit three',
        'f',
        'g',
        'h',
        'i',
        'j',
        'hit last',
      ]);

      expect(shown(tester).split('\n'), [
        'hit first',
        'a',
        'b',
        '---',
        'd',
        'e',
        'hit two',
        'hit three',
        'f',
        'g',
        '---',
        'i',
        'j',
        'hit last',
      ]);
      expect(find.text(l10n.loggingSearchMatches(4)), findsOneWidget);

      await tester.tap(find.byTooltip(l10n.loggingContextHide));
      await tester.pumpAndSettle();
      expect(shown(tester), 'hit first\nhit two\nhit three\nhit last');
    });

    testWidgets('adjoining excerpts have nothing between them', (tester) async {
      await search(tester, ['hit', 'a', 'b', 'c', 'd', 'hit']);

      expect(shown(tester), 'hit\na\nb\nc\nd\nhit');
    });

    testWidgets('are redacted as the matches are, and the file is whole', (
      tester,
    ) async {
      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setEnabled(enabled: true);
      await search(tester, [
        'endpoint 203.0.113.7:51820',
        'hit',
        'a',
        'b',
        'c',
      ]);

      expect(shown(tester), isNot(contains('203.0.113.7')));
      expect(
        shown(tester),
        matches(RegExp(r'^endpoint <ip:[0-9a-f]{6}>:51820\nhit\na\nb$')),
      );

      await tester.tap(find.byTooltip(l10n.loggingExport));
      await tester.pumpAndSettle();
      expect(picker.saved.single.text, endsWith('hit\na\nb\nc'));
    });
  });

  testWidgets('following rereads the source until it is stopped', (
    tester,
  ) async {
    channel.logText = 'first';
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);

    await tester.tap(find.byTooltip(l10n.loggingFollow));
    await tester.pump();
    channel.logText = 'first\nsecond';
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('first\nsecond'), findsOneWidget);
    expect(find.text(l10n.loggingReading), findsNothing);

    await tester.tap(find.byTooltip(l10n.loggingFollowStop));
    await tester.pump();
    channel.logText = 'third';
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('third'), findsNothing);
  });

  testWidgets('following rests while nobody sees the screen and reads once '
      'on the way back', (tester) async {
    channel.logText = 'first';
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);
    await tester.tap(find.byTooltip(l10n.loggingFollow));
    await tester.pump();

    void turn(List<AppLifecycleState> states) =>
        states.forEach(tester.binding.handleAppLifecycleStateChanged);
    void openTab(String route) => container.read(routerProvider).go(route);
    for (final (hide, show) in [
      (
        () => turn([AppLifecycleState.inactive, AppLifecycleState.hidden]),
        () => turn([AppLifecycleState.inactive, AppLifecycleState.resumed]),
      ),
      (() => openTab(AppRoutes.home), () => openTab(AppRoutes.logging)),
    ]) {
      hide();
      await tester.pump(const Duration(seconds: 1));
      final before = channel.logReads;
      await tester.pump(const Duration(hours: 1));
      expect(channel.logReads, before);

      show();
      await tester.pump(const Duration(milliseconds: 100));
      expect(channel.logReads, before + 1);
      await tester.pump(const Duration(seconds: 2));
      expect(channel.logReads, before + 2);
    }

    await tester.tap(find.byTooltip(l10n.loggingFollowStop));
    await tester.pumpAndSettle();
  });

  testWidgets('following waits out a slow answer instead of asking again', (
    tester,
  ) async {
    channel.logText = 'first';
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);

    await tester.tap(find.byTooltip(l10n.loggingFollow));
    await tester.pump();
    final slow = channel.logsHeld = Completer<void>();
    channel.logText = 'second';
    await tester.pump(const Duration(seconds: 2));
    channel.logText = 'third';
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(find.text('first'), findsOneWidget);

    slow.complete();
    await tester.pumpAndSettle();
    expect(find.text('second'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('third'), findsOneWidget);

    await tester.tap(find.byTooltip(l10n.loggingFollowStop));
    await tester.pumpAndSettle();
  });

  testWidgets('a panel scrolled back from the end offers a way back to it', (
    tester,
  ) async {
    channel.logText = [for (var i = 0; i < 300; i++) 'line $i'].join('\n');
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);
    expect(find.byTooltip(l10n.loggingToEnd), findsNothing);

    await tester.drag(
      find
          .descendant(
            of: find.byType(TextPanel),
            matching: find.byType(Scrollable),
          )
          .first,
      const Offset(0, 600),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.loggingToEnd));
    await tester.pumpAndSettle();

    expect(find.byTooltip(l10n.loggingToEnd), findsNothing);
  });

  testWidgets('Ctrl+S saves the source and Ctrl+F reaches the search', (
    tester,
  ) async {
    channel.logText = 'tunnel is up';
    await keepLogs();
    await pumpLogs(tester);
    await showService(tester);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(picker.saved.single.fileName, 'verqis-service.log');
    expect(
      find.descendant(
        of: find.byType(SearchField),
        matching: find.byWidgetPredicate(
          (widget) => widget is EditableText && widget.focusNode.hasFocus,
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the screen opens on the source left last time', (tester) async {
    await pumpLogs(tester);
    await showService(tester);

    container.read(routerProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.logging);
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<AppSegmented<LogSource>>(find.byType(AppSegmented<LogSource>))
          .value,
      LogSource.service,
    );
  });

  testWidgets('a log kept past its two weeks is dropped at start', (
    tester,
  ) async {
    await preferences.setBool(loggingEnabledKey, true);
    await preferences.setString(
      loggingSinceKey,
      DateTime.now().subtract(const Duration(days: 20)).toIso8601String(),
    );
    container.dispose();
    await build();

    await pumpLogs(tester);

    expect(container.read(loggingEnabledControllerProvider), isFalse);
    expect(channel.logsExpired, hasLength(1));
    expect(preferences.getString(loggingSinceKey), isNull);
  });

  testWidgets('one kept for less than that hands its deadline on', (
    tester,
  ) async {
    final since = DateTime.now().subtract(const Duration(days: 13));
    await preferences.setBool(loggingEnabledKey, true);
    await preferences.setString(loggingSinceKey, since.toIso8601String());
    container.dispose();
    await build();

    await pumpLogs(tester);

    expect(channel.savingLogs, isTrue);
    expect(channel.savingLogsUntil, since.add(const Duration(days: 14)));
  });

  testWidgets('a window back after the two weeks drops the log', (
    tester,
  ) async {
    await keepLogs();
    await pumpLogs(tester);
    await preferences.setString(
      loggingSinceKey,
      DateTime.now().subtract(const Duration(days: 20)).toIso8601String(),
    );

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(container.read(loggingEnabledControllerProvider), isFalse);
    expect(channel.logsExpired, hasLength(1));
  });

  testWidgets('a window left open drops the log at its deadline', (
    tester,
  ) async {
    await preferences.setBool(loggingEnabledKey, true);
    await preferences.setString(
      loggingSinceKey,
      DateTime.now()
          .subtract(const Duration(days: 14) - const Duration(minutes: 1))
          .toIso8601String(),
    );
    container.dispose();
    await build();
    await pumpLogs(tester);
    expect(container.read(loggingEnabledControllerProvider), isTrue);

    // The pump moves the timers and not the wall clock.
    await preferences.setString(
      loggingSinceKey,
      DateTime.now().subtract(const Duration(days: 20)).toIso8601String(),
    );
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();

    expect(container.read(loggingEnabledControllerProvider), isFalse);
    expect(channel.logsExpired, hasLength(1));
  });

  testWidgets('one kept for less than that is left alone', (tester) async {
    await preferences.setBool(loggingEnabledKey, true);
    await preferences.setString(
      loggingSinceKey,
      DateTime.now().subtract(const Duration(days: 13)).toIso8601String(),
    );
    container.dispose();
    await build();

    await pumpLogs(tester);

    expect(container.read(loggingEnabledControllerProvider), isTrue);
    expect(channel.logsExpired, isEmpty);
  });

  testWidgets('a log with no stamp gets one instead of expiring', (
    tester,
  ) async {
    await preferences.setBool(loggingEnabledKey, true);
    container.dispose();
    await build();

    await pumpLogs(tester);

    expect(container.read(loggingEnabledControllerProvider), isTrue);
    expect(preferences.getString(loggingSinceKey), isNotNull);
    expect(channel.logsExpired, isEmpty);
  });
}
