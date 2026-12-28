import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/install/amnezia_dns_upstream.dart';
import 'package:verqis_client/features/services/upstream_editor.dart';
import 'package:verqis_client/features/settings/dns_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../shared/widgets/hold.dart';

void main() {
  const zone = UpstreamZone(
    tls: false,
    resolvers: [UpstreamResolver(address: '9.9.9.9', port: 53)],
  );

  Future<void> pumpEditor(
    WidgetTester tester, {
    required bool ipv6,
    List<bool>? asked,
  }) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          if (asked != null)
            dnsControllerProvider.overrideWith(() => _Dns(asked)),
        ],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: UpstreamEditor(
                serverId: 'server',
                zone: zone,
                file: '',
                ipv6: ipv6,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> add(WidgetTester tester, String address) async {
    await tester.enterText(find.byType(TextField).first, address);
    await tester.tap(find.text('Add'));
    await tester.pump();
  }

  testWidgets('an IPv6 address is refused where the resolver asks none', (
    tester,
  ) async {
    await pumpEditor(tester, ipv6: false);

    await add(tester, '2620:fe::fe');

    expect(find.textContaining('does not ask over IPv6'), findsOneWidget);
    expect(find.text('2620:fe::fe'), findsOneWidget);
  });

  testWidgets('an IPv6 address joins the list where the resolver asks it', (
    tester,
  ) async {
    await pumpEditor(tester, ipv6: true);

    await add(tester, '2620:fe::fe');

    expect(find.textContaining('does not ask over IPv6'), findsNothing);
    expect(find.text('2620:fe::fe'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller?.text,
      isEmpty,
    );
  });

  testWidgets('a set the server gets no answer from is saved only when '
      'asked again', (tester) async {
    final asked = <bool>[];
    await pumpEditor(tester, ipv6: true, asked: asked);
    await add(tester, '9.9.9.10');

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(
      find.text('None of these resolvers answered the server'),
      findsOneWidget,
    );
    expect(asked, [false]);

    await tester.holdToConfirm(find.byType(AppHoldButton));
    await tester.pumpAndSettle();

    expect(asked, [false, true]);
  });
}

/// Refuses a checked set as the server would when none of it answers, and
/// writes down how each save asked.
class _Dns extends DnsController {
  _Dns(this.asked);

  final List<bool> asked;

  @override
  Future<Result<bool>> setAmneziaDnsUpstream(
    String serverId,
    List<UpstreamResolver> resolvers, {
    required String replacing,
    bool unchecked = false,
  }) async {
    asked.add(unchecked);
    return unchecked
        ? const Result.success(true)
        : const Result.failure(
            ServerFailure(ServerFailureReason.resolverUpstreamUnreachable),
          );
  }
}
