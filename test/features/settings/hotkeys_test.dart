import 'dart:async';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/global_hotkey_channel.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/domain/settings/app_hotkey.dart';
import 'package:verqis_client/features/settings/hotkey_providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

final class _FakeHotkeyChannel implements GlobalHotkeyChannel {
  bool gives = true;

  /// Held by another application.
  final Set<Hotkey> held = {};
  final List<Hotkey?> asked = [];
  final StreamController<void> presses = StreamController<void>.broadcast();

  @override
  bool get supported => true;

  @override
  Future<bool> register(Hotkey? hotkey) async {
    asked.add(hotkey);
    return hotkey == null || gives && !held.contains(hotkey);
  }

  @override
  Stream<void> get pressed => presses.stream;
}

void main() {
  late ProviderContainer container;
  late FakeTunnelChannel channel;
  late _FakeHotkeyChannel hotkeys;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    hotkeys = _FakeHotkeyChannel();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        ...TestStores().overrides,
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        globalHotkeyChannelProvider.overrideWithValue(hotkeys),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await hotkeys.presses.close();
    await channel.dispose();
  });

  group('the combinations inside the application', () {
    test('start as the ones the application ships with', () {
      expect(container.read(hotkeysControllerProvider), defaultHotkeys);
    });

    test('a rebinding survives the controller being read again', () async {
      const chosen = Hotkey(LogicalKeyboardKey.f8, control: true);
      await container
          .read(hotkeysControllerProvider.notifier)
          .set(HotkeyAction.quit, chosen);

      container.invalidate(hotkeysControllerProvider);

      expect(
        container.read(hotkeysControllerProvider)[HotkeyAction.quit],
        chosen,
      );
    });

    test('an action can be left answering nothing', () async {
      await container
          .read(hotkeysControllerProvider.notifier)
          .set(HotkeyAction.privacy, null);

      container.invalidate(hotkeysControllerProvider);

      expect(
        container.read(hotkeysControllerProvider)[HotkeyAction.privacy],
        isNull,
      );
    });

    test('the default comes back on request', () async {
      final controller = container.read(hotkeysControllerProvider.notifier);
      await controller.set(HotkeyAction.privacy, null);
      await controller.reset(HotkeyAction.privacy);

      expect(
        container.read(hotkeysControllerProvider)[HotkeyAction.privacy],
        defaultHotkeys[HotkeyAction.privacy],
      );
    });

    test('a modifier alone is not a combination and is refused', () async {
      await container
          .read(hotkeysControllerProvider.notifier)
          .set(HotkeyAction.quit, const Hotkey(LogicalKeyboardKey.shiftLeft));

      expect(
        container.read(hotkeysControllerProvider)[HotkeyAction.quit],
        defaultHotkeys[HotkeyAction.quit],
      );
    });

    test('a combination taken by another row leaves that row', () async {
      final controller = container.read(hotkeysControllerProvider.notifier);
      final quit = defaultHotkeys[HotkeyAction.quit];

      expect(
        await controller.set(HotkeyAction.privacy, quit),
        HotkeyAction.quit,
      );

      container.invalidate(hotkeysControllerProvider);
      final stored = container.read(hotkeysControllerProvider);
      expect(stored[HotkeyAction.privacy], quit);
      expect(stored[HotkeyAction.quit], isNull);
    });

    test('a reset takes its default back from the row holding it', () async {
      final controller = container.read(hotkeysControllerProvider.notifier);
      final quit = defaultHotkeys[HotkeyAction.quit];
      await controller.set(HotkeyAction.privacy, quit);

      expect(await controller.reset(HotkeyAction.quit), HotkeyAction.privacy);

      container.invalidate(hotkeysControllerProvider);
      final stored = container.read(hotkeysControllerProvider);
      expect(stored[HotkeyAction.quit], quit);
      expect(stored[HotkeyAction.privacy], isNull);
    });
  });

  group('the combination the system gives up', () {
    test('is none until somebody asks for one', () {
      expect(container.read(globalHotkeyControllerProvider), isNull);
      expect(hotkeys.asked, isEmpty);
    });

    test('reaches the system and is remembered', () async {
      const chosen = Hotkey(LogicalKeyboardKey.keyV, control: true, alt: true);

      expect(
        await container
            .read(globalHotkeyControllerProvider.notifier)
            .set(chosen),
        (given: true, holder: null),
      );

      expect(hotkeys.asked, [chosen]);
      container.invalidate(globalHotkeyControllerProvider);
      expect(container.read(globalHotkeyControllerProvider), chosen);
    });

    test('without a modifier it never reaches the system at all', () async {
      expect(
        await container
            .read(globalHotkeyControllerProvider.notifier)
            .set(const Hotkey(LogicalKeyboardKey.f9)),
        (given: false, holder: null),
      );

      expect(hotkeys.asked, isEmpty);
      expect(container.read(globalHotkeyControllerProvider), isNull);
    });

    test('a refusal is remembered as having none', () async {
      hotkeys.gives = false;

      expect(
        await container
            .read(globalHotkeyControllerProvider.notifier)
            .set(const Hotkey(LogicalKeyboardKey.keyV, control: true)),
        (given: false, holder: null),
      );

      expect(container.read(globalHotkeyControllerProvider), isNull);
    });

    test('a refusal leaves the one before where the system gives it back, and '
        'none where it does not', () async {
      const working = Hotkey(LogicalKeyboardKey.keyV, control: true);
      const taken = Hotkey(LogicalKeyboardKey.keyL, meta: true);
      final controller = container.read(
        globalHotkeyControllerProvider.notifier,
      );
      await controller.set(working);
      hotkeys.held.add(taken);

      expect((await controller.set(taken)).given, isFalse);

      expect(hotkeys.asked, [working, taken, working]);
      container.invalidate(globalHotkeyControllerProvider);
      expect(container.read(globalHotkeyControllerProvider), working);

      hotkeys.held.add(working);
      await container.read(globalHotkeyControllerProvider.notifier).set(taken);
      expect(container.read(globalHotkeyControllerProvider), isNull);
    });

    test('leaves the row of the window that held it', () async {
      final search = defaultHotkeys[HotkeyAction.searchSettings];

      expect(
        await container
            .read(globalHotkeyControllerProvider.notifier)
            .set(search),
        (given: true, holder: HotkeyAction.searchSettings),
      );

      container.invalidate(hotkeysControllerProvider);
      final rows = container.read(hotkeysControllerProvider);
      expect(rows[HotkeyAction.searchSettings], isNull);
      expect(rows[HotkeyAction.quit], defaultHotkeys[HotkeyAction.quit]);
    });

    test('goes to a row of the window that takes it, but not to the row of the '
        'tunnel', () async {
      const chosen = Hotkey(LogicalKeyboardKey.keyV, control: true);
      final rows = container.read(hotkeysControllerProvider.notifier);
      await container.read(globalHotkeyControllerProvider.notifier).set(chosen);

      expect(await rows.set(globalHotkeyAction, chosen), isNull);
      expect(container.read(globalHotkeyControllerProvider), chosen);

      await rows.set(globalHotkeyAction, null);
      expect(await rows.set(HotkeyAction.privacy, chosen), globalHotkeyAction);
      expect(container.read(globalHotkeyControllerProvider), isNull);
      expect(hotkeys.asked, [chosen, null]);
    });

    test('one taken while the application was away is dropped', () async {
      const chosen = Hotkey(LogicalKeyboardKey.keyV, control: true);
      await container.read(globalHotkeyControllerProvider.notifier).set(chosen);

      hotkeys.gives = false;
      await container.read(globalHotkeyControllerProvider.notifier).apply();

      expect(container.read(globalHotkeyControllerProvider), isNull);
    });
  });

  group('the screen', () {
    Future<void> pump(WidgetTester tester) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const VerqisApp(),
        ),
      );
      await tester.pumpAndSettle();
      container.read(routerProvider).go(AppRoutes.hotkeys);
      await tester.pumpAndSettle();
    }

    testWidgets('prints the combination each action answers', (tester) async {
      await pump(tester);

      expect(find.text('Ctrl + Q'), findsOneWidget);
      expect(find.text('Ctrl + H'), findsOneWidget);
      expect(find.text('Ctrl + F'), findsOneWidget);
      expect(find.text('Space'), findsOneWidget);
    });

    testWidgets('the system-wide row starts with no combination', (
      tester,
    ) async {
      await pump(tester);

      expect(find.text('Connect or disconnect'), findsNWidgets(2));
      expect(find.text('None'), findsOneWidget);
    });

    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('a long press takes the combination away at once, and the '
        'toast puts it back', (tester) async {
      await pump(tester);

      await tester.longPress(find.text('Quit the application'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove the combination'));
      await settle(tester);

      expect(
        container.read(hotkeysControllerProvider)[HotkeyAction.quit],
        isNull,
      );
      expect(find.text('Ctrl + Q'), findsNothing);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await settle(tester);

      expect(
        container.read(hotkeysControllerProvider)[HotkeyAction.quit],
        defaultHotkeys[HotkeyAction.quit],
      );
      expect(find.text('Ctrl + Q'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('every default comes back at once, and the toast undoes it', (
      tester,
    ) async {
      const chosen = Hotkey(LogicalKeyboardKey.keyJ, control: true);
      await container
          .read(hotkeysControllerProvider.notifier)
          .set(HotkeyAction.openSettings, chosen);
      await pump(tester);

      await tester.ensureVisible(find.text('Restore all defaults'));
      await tester.pump();
      await tester.tap(find.text('Restore all defaults'));
      await settle(tester);

      expect(
        container.read(hotkeysControllerProvider)[HotkeyAction.openSettings],
        defaultHotkeys[HotkeyAction.openSettings],
      );

      await tester.tap(find.bySemanticsLabel('Undo'));
      await settle(tester);

      expect(
        container.read(hotkeysControllerProvider)[HotkeyAction.openSettings],
        chosen,
      );
      await tester.pumpAndSettle();
    });

    Future<void> restoreDefaults(WidgetTester tester) async {
      await tester.ensureVisible(find.text('Restore all defaults'));
      await tester.pump();
      await tester.tap(find.text('Restore all defaults'));
      await settle(tester);
    }

    testWidgets('every default takes the system-wide combination away, and '
        'the toast puts it back', (tester) async {
      const chosen = Hotkey(LogicalKeyboardKey.keyV, control: true, alt: true);
      await container.read(globalHotkeyControllerProvider.notifier).set(chosen);
      await pump(tester);
      hotkeys.asked.clear();

      await restoreDefaults(tester);

      expect(hotkeys.asked, [null]);
      container.invalidate(globalHotkeyControllerProvider);
      expect(container.read(globalHotkeyControllerProvider), isNull);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await settle(tester);

      expect(hotkeys.asked, [null, chosen]);
      expect(container.read(globalHotkeyControllerProvider), chosen);
      await tester.pumpAndSettle();
    });

    testWidgets('a system-wide combination given away meanwhile does not come '
        'back with the rest', (tester) async {
      const chosen = Hotkey(LogicalKeyboardKey.keyV, control: true, alt: true);
      await container.read(globalHotkeyControllerProvider.notifier).set(chosen);
      await container
          .read(hotkeysControllerProvider.notifier)
          .set(HotkeyAction.privacy, null);
      await pump(tester);
      await restoreDefaults(tester);

      hotkeys.gives = false;
      await tester.tap(find.bySemanticsLabel('Undo'));
      await settle(tester);

      expect(container.read(globalHotkeyControllerProvider), isNull);
      expect(
        container.read(hotkeysControllerProvider)[HotkeyAction.privacy],
        isNull,
      );
      expect(find.textContaining('Ctrl + Alt + V'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('a recorded combination is the one that was held', (
      tester,
    ) async {
      await pump(tester);

      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(
        container.read(hotkeysControllerProvider)[HotkeyAction.openSettings],
        const Hotkey(LogicalKeyboardKey.keyJ, control: true, shift: true),
      );
    });

    testWidgets('the recorder shows the modifiers while they are held', (
      tester,
    ) async {
      await pump(tester);

      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(find.text('Ctrl'), findsOneWidget);
      expect(find.text('Shift'), findsOneWidget);

      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(find.text('Ctrl'), findsOneWidget);
      expect(find.text('Shift'), findsNothing);

      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    });

    testWidgets('a refused combination stays on the caps beside the reason', (
      tester,
    ) async {
      await pump(tester);

      await tester.ensureVisible(find.text('Connect or disconnect').last);
      await tester.pump();
      await tester.tap(find.text('Connect or disconnect').last);
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.f5);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.f5);
      await tester.pump();

      expect(find.text('F5'), findsOneWidget);
      expect(
        find.text(
          'A combination the whole system gives up needs Ctrl, Alt, Shift '
          'or Win.',
        ),
        findsOneWidget,
      );
      expect(container.read(globalHotkeyControllerProvider), isNull);
      await tester.pumpAndSettle();
    });
  });
}
