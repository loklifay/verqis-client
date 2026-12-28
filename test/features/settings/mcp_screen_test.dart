import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/settings/mcp_access_repository.dart';
import 'package:verqis_client/domain/settings/mcp_access.dart';
import 'package:verqis_client/features/settings/mcp_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

void main() {
  late SharedPreferencesWithCache preferences;
  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
  });

  tearDown(() async => channel.dispose());

  ProviderContainer build() {
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(mcpAccess: store).overrides,
        mcpSupportedProvider.overrideWithValue(true),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> open(WidgetTester tester, ProviderContainer container) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2000);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.mcp);
    await tester.pumpAndSettle();
  }

  Future<McpAccess> stored() async =>
      switch (await McpAccessRepository(store).load()) {
        Success(:final value) => value,
        Failure(:final failure) => throw failure,
      };

  testWidgets('is off until switched on', (tester) async {
    final container = build();
    await open(tester, container);

    expect((await stored()).enabled, isFalse);
    await tester.tap(find.text(l10n.mcpEnable));
    await tester.pumpAndSettle();

    expect((await stored()).enabled, isTrue);
  });

  testWidgets('the stage folds its command away while agents are kept out', (
    tester,
  ) async {
    final container = build();
    await open(tester, container);

    expect(find.text(l10n.mcpStatusOff), findsOneWidget);
    expect(find.text(l10n.mcpCommand), findsNothing);

    await tester.tap(find.text(l10n.mcpEnable));
    await tester.pumpAndSettle();

    expect(find.text(l10n.mcpStatusNoTokens), findsOneWidget);
    expect(find.text(l10n.mcpCommand), findsOneWidget);
  });

  testWidgets('copies the command it is tapped on', (tester) async {
    final copied = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await McpAccessRepository(store)
        .save(const McpAccess(enabled: true, tokens: []));
    final container = build();
    await open(tester, container);

    await tester.tap(find.text(l10n.mcpCommand));
    await tester.pump();

    expect(copied, [endsWith(' mcp')]);
    expect(find.text(l10n.commonCopied), findsOneWidget);
  });

  testWidgets('issues a token of the chosen level and shows it once, in '
      'place', (tester) async {
    final container = build();
    await open(tester, container);

    await tester.tap(find.text(l10n.mcpLevelControl));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.mcpTokenIssue));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(AppTextField), 'Claude Code');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final token = (await stored()).tokens.single;
    expect(token.name, 'Claude Code');
    expect(token.level, McpLevel.control);
    expect(find.byType(AppDialog), findsNothing);
    expect(find.text(l10n.mcpTokenIssuedTitle), findsOneWidget);
    expect(find.textContaining(mcpTokenVariable), findsWidgets);

    await tester.tap(find.text(l10n.commonClose));
    await tester.pumpAndSettle();

    expect(find.text(l10n.mcpTokenIssuedTitle), findsNothing);
    expect(find.textContaining(mcpTokenVariable), findsNothing);
  });

  testWidgets('revokes a token only once held', (tester) async {
    await McpAccessRepository(store).save(
      issueMcpToken(
        McpAccess.off,
        name: 'Codex',
        level: McpLevel.read,
        now: DateTime.utc(2026, 10, 23),
      ).access,
    );
    final container = build();
    await open(tester, container);

    expect(find.text('Codex'), findsOneWidget);
    await tester.tap(find.text('Codex'));
    await tester.pumpAndSettle();
    final revoke = find.text(l10n.mcpTokenRevoke);
    await tester.tap(revoke);
    await tester.pumpAndSettle();
    expect((await stored()).tokens, hasLength(1));

    await tester.holdToConfirm(revoke);
    await tester.pumpAndSettle();

    expect((await stored()).tokens, isEmpty);
    expect(find.text(l10n.mcpTokensEmpty), findsOneWidget);
  });
}
