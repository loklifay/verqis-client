import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/subscription/provider_rules_codec.dart';
import 'package:verqis_client/domain/traffic/provider_rules.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/servers/provider_rules_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/held_store.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

const String _blockExample =
    '{"version":1,"rules":[{"kind":"zone","value":"example.com",'
    '"direction":"block"}]}';

void main() {
  late AppLocalizations l10n;
  late FakeTunnelChannel channel;
  late InMemorySecureStore accepted;
  late InMemorySecureStore received;
  late HeldStore held;
  late ProviderContainer container;

  final key = ServerRuleSet('server-1').key;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    accepted = InMemorySecureStore();
    received = InMemorySecureStore();
    held = HeldStore(accepted, holds: StoreOperation.save);
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(
          providerRules: held,
          receivedProviderRules: received,
        ).overrides,
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  ProviderRulesState? rules() =>
      container.read(providerRulesControllerProvider).value?[key];

  Future<void> openWaiting(
    WidgetTester tester, {
    String set = _blockExample,
  }) async {
    await container.read(serversControllerProvider.future);
    await container
        .read(serversControllerProvider.notifier)
        .add(decodeServer(id: 'server-1', json: amneziaServerJson()));
    await container
        .read(providerRulesControllerProvider.notifier)
        .offer(key, parseProviderRuleSet(set));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    unawaited(
      container
          .read(routerProvider)
          .push('${AppRoutes.subscriptionRules}?server=server-1'),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a version accepted but not stored stays on the screen to be '
      'accepted again', (tester) async {
    await openWaiting(tester);
    final shown = <String>[];
    container.listen(
      toastQueueProvider,
      (_, next) => shown.addAll(next.visible.map((toast) => toast.title)),
    );

    accepted.saveFailure = const StorageFailure(
      StorageFailureReason.writeFailed,
    );
    await tester.tap(find.text(l10n.providerRulesAccept));
    await tester.pumpAndSettle();

    expect(rules()?.inForce, isEmpty);
    expect(find.text(l10n.providerRulesAccept), findsOneWidget);
    expect(shown, [l10n.failureStorageWriteFailed]);

    accepted.saveFailure = null;
    await tester.tap(find.text(l10n.providerRulesAccept));
    await tester.pumpAndSettle();

    expect(find.text(l10n.providerRulesAccept), findsNothing);
    expect(rules()?.inForce.single.value, 'example.com');
  });
  testWidgets('an answer given while another version is being stored acts on '
      'the version shown, and the other one waits', (tester) async {
    await openWaiting(tester);
    final shown = <String>[];
    container.listen(
      toastQueueProvider,
      (_, next) => shown.addAll(next.visible.map((toast) => toast.title)),
    );
    final hold = Completer<void>();
    held.held = hold.future;
    unawaited(
      container
          .read(providerRulesControllerProvider.notifier)
          .offer(
            key,
            parseProviderRuleSet(_blockExample.replaceFirst('block', 'bypass')),
          ),
    );
    await tester.pump();

    await tester.tap(find.text(l10n.providerRulesAccept));
    await tester.pump();
    held.held = null;
    hold.complete();
    await tester.pumpAndSettle();

    expect(rules()?.inForce, isEmpty);
    expect(rules()?.waiting?.rules.single.direction, RuleDirection.bypass);
    expect(find.text(l10n.providerRulesAccept), findsOneWidget);
    expect(shown, [l10n.providerRulesVersionChanged]);
  });

  testWidgets('a version in another order asks and says what changed', (
    tester,
  ) async {
    String expressions(List<(String, String)> rules) => jsonEncode({
      'version': 1,
      'rules': [
        for (final (value, direction) in rules)
          {'kind': 'regex', 'value': value, 'direction': direction},
      ],
    });
    const cdn = ('^cdn', 'bypass');
    const example = ('example', 'block');
    await openWaiting(tester, set: expressions([cdn, example]));
    expect(find.text(l10n.providerRulesReordered), findsNothing);
    await tester.tap(find.text(l10n.providerRulesAccept));
    await tester.pumpAndSettle();
    await openWaiting(tester, set: expressions([example, cdn]));

    expect(find.text(l10n.providerRulesReordered), findsOneWidget);
    await tester.tap(find.text(l10n.providerRulesAccept));
    await tester.pumpAndSettle();

    expect(rules()?.inForce.map((rule) => rule.value), ['example', '^cdn']);
  });

  testWidgets('a decline not stored stays on the screen and says so', (
    tester,
  ) async {
    await openWaiting(tester);
    final shown = <String>[];
    container.listen(
      toastQueueProvider,
      (_, next) => shown.addAll(next.visible.map((toast) => toast.title)),
    );

    received.saveFailure = const StorageFailure(
      StorageFailureReason.writeFailed,
    );
    await tester.tap(find.text(l10n.providerRulesDecline));
    await tester.pumpAndSettle();

    expect(find.text(l10n.providerRulesDecline), findsOneWidget);
    expect(shown, [l10n.failureStorageWriteFailed]);
    expect(rules()?.waiting, isNotNull);
  });
}
