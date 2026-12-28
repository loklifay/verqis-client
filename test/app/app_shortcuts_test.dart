import 'dart:async';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/app_shortcuts.dart';
import 'package:verqis_client/app/desktop/desktop_providers.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/home/connect_readiness.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/settings_search_request.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../data/desktop/test_service.dart';
import '../data/storage/test_stores.dart';
import '../data/tunnel/fake_tunnel_channel.dart';

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;

  Future<void> pumpApp(
    WidgetTester tester, {
    List<Override> overrides = const [],
  }) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel, status: null).overrides,
        ...TestStores().overrides,
        onDesktopHostProvider.overrideWithValue(false),
        ...overrides,
      ],
    );
    addTearDown(() async {
      container.dispose();
      await channel.dispose();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pressSearch(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  String pathOf() => container.read(routerProvider).state.uri.path;

  bool searchFocused(WidgetTester tester) =>
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus;

  Future<void> pressWithControl(
    WidgetTester tester,
    LogicalKeyboardKey key,
  ) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(key);
    await tester.sendKeyUpEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  testWidgets('the scale keys step the interface and say where it stands', (
    tester,
  ) async {
    await pumpApp(tester);
    int scale() => container.read(interfaceScaleControllerProvider);

    await pressWithControl(tester, LogicalKeyboardKey.equal);
    await pressWithControl(tester, LogicalKeyboardKey.equal);
    expect(scale(), 150);
    expect(
      container.read(toastQueueProvider).visible.map((toast) => toast.title),
      contains('Interface scale 150%'),
    );

    await pressWithControl(tester, LogicalKeyboardKey.minus);
    expect(scale(), 125);

    await pressWithControl(tester, LogicalKeyboardKey.digit0);
    expect(scale(), 100);

    await pressWithControl(tester, LogicalKeyboardKey.minus);
    await pressWithControl(tester, LogicalKeyboardKey.minus);
    expect(scale(), 75, reason: 'below the first step');

    await pressWithControl(tester, LogicalKeyboardKey.digit0);
    expect(scale(), 100);
    await tester.pumpAndSettle();
  });

  testWidgets('the tunnel key ends a pause as the ring does', (tester) async {
    await pumpApp(
      tester,
      overrides: [connectBlockProvider.overrideWithValue(null)],
    );
    channel.emitStatus(
      ConnectionStatus.disconnected,
      pauseLeft: const Duration(minutes: 5),
    );
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();

    expect(channel.pauseResumes, 1);
    expect(channel.startedWith, isEmpty);

    channel.emitStatus(ConnectionStatus.disconnected);
    await tester.pump();
  });

  testWidgets('the settings key opens Settings once', (tester) async {
    await pumpApp(tester);

    await pressWithControl(tester, LogicalKeyboardKey.comma);
    await tester.pumpAndSettle();
    await pressWithControl(tester, LogicalKeyboardKey.comma);
    await tester.pumpAndSettle();

    expect(pathOf(), AppRoutes.settings);
    expect(container.read(routerProvider).canPop(), isFalse);
  });

  testWidgets('the streamer mode key turns it both ways and says so', (
    tester,
  ) async {
    await pumpApp(tester);
    List<String> toasts() => [
      for (final toast in container.read(toastQueueProvider).visible)
        toast.title,
    ];
    final l10n = AppLocalizations.of(tester.element(find.byType(AppShortcuts)));

    await pressWithControl(tester, LogicalKeyboardKey.keyH);
    expect(container.read(privacyControllerProvider).enabled, isTrue);
    expect(toasts().last, l10n.privacyOn);

    await pressWithControl(tester, LogicalKeyboardKey.keyH);
    expect(container.read(privacyControllerProvider).enabled, isFalse);
    expect(toasts().last, l10n.privacyOff);
    await tester.pumpAndSettle();
  });

  group('the tunnel key', () {
    Future<void> pressWhileConnected(WidgetTester tester) async {
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.pump();
    }

    Future<void> down(WidgetTester tester) async {
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
      await tester.pump();
    }

    testWidgets('takes the tunnel down', (tester) async {
      await pumpApp(
        tester,
        overrides: [connectBlockProvider.overrideWithValue(null)],
      );

      await pressWhileConnected(tester);

      expect(channel.stopCalls, 1);
      await down(tester);
    });

    testWidgets('does nothing where the button is blocked', (tester) async {
      await pumpApp(
        tester,
        overrides: [
          connectBlockProvider.overrideWithValue(
            ConnectBlock.serviceUnavailable,
          ),
        ],
      );

      await pressWhileConnected(tester);

      expect(channel.stopCalls, 0);
      await down(tester);
    });
  });

  group('searching the settings', () {
    testWidgets('opens Settings with the cursor in the search', (tester) async {
      await pumpApp(tester);

      await pressSearch(tester);

      expect(pathOf(), AppRoutes.settings);
      expect(searchFocused(tester), isTrue);
      expect(container.read(settingsSearchRequestProvider), isFalse);
    });

    testWidgets('on Settings moves the cursor and keeps the query', (
      tester,
    ) async {
      await pumpApp(tester);
      container.read(routerProvider).go(AppRoutes.settings);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'dns');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(searchFocused(tester), isFalse);

      await pressSearch(tester);

      expect(searchFocused(tester), isTrue);
      expect(find.text('dns'), findsOneWidget);
      expect(container.read(routerProvider).canPop(), isFalse);
    });

    testWidgets('from a screen inside Settings opens Settings on top', (
      tester,
    ) async {
      await pumpApp(tester);
      container.read(routerProvider).go(AppRoutes.settings);
      await tester.pumpAndSettle();
      unawaited(container.read(routerProvider).push<void>(AppRoutes.dns));
      await tester.pumpAndSettle();

      await pressSearch(tester);

      expect(pathOf(), AppRoutes.settings);
      expect(searchFocused(tester), isTrue);
      container.read(routerProvider).pop();
      await tester.pumpAndSettle();
      expect(pathOf(), AppRoutes.dns);
    });

    testWidgets('Settings under another screen leaves the request alone', (
      tester,
    ) async {
      await pumpApp(tester);
      container.read(routerProvider).go(AppRoutes.settings);
      await tester.pumpAndSettle();
      unawaited(container.read(routerProvider).push<void>(AppRoutes.dns));
      await tester.pumpAndSettle();

      container.read(settingsSearchRequestProvider.notifier).ask();
      await tester.pumpAndSettle();

      expect(container.read(settingsSearchRequestProvider), isTrue);
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>(),
        isNull,
      );
    });
  });
}
