import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/traffic/traffic_policy.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/leak_check.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';

final class _ProbedSystem extends SystemChannelDefaults {
  const _ProbedSystem(this.address);

  final String? address;

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<TunnelLeakProbe> probeTunnelLeak() async =>
      TunnelLeakProbe(tunnelUp: true, exitAddress: address);
}

void main() {
  late AppLocalizations l10n;
  late SharedPreferencesWithCache preferences;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
  });

  Future<AppStatusLine> probed(
    WidgetTester tester, {
    String? address = '203.0.113.10',
    TrafficPolicy policy = TrafficPolicy.empty,
    VpnProtocol protocol = VpnProtocol.awg,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          systemChannelProvider.overrideWithValue(_ProbedSystem(address)),
          activeTrafficPolicyProvider.overrideWithValue(policy),
          activeProtocolProvider.overrideWithValue(protocol),
        ],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => showLeakProbe(context, ref, l10n),
              child: const Text('probe'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('probe'));
    await tester.pumpAndSettle();
    return tester.widget<AppStatusLine>(find.byType(AppStatusLine));
  }

  TrafficPolicy excluding({required bool strict}) => TrafficPolicy(
    appsEnabled: true,
    appsMode: AppsMode.allExceptListed,
    appPackages: const ['bank'],
    appPaths: const [r'C:\bank.exe'],
    strictSplitTunnel: strict,
  );

  testWidgets('no answer is not taken for a tunnel that holds', (tester) async {
    final line = await probed(tester, address: null);

    expect(line.text, l10n.leakCheckUnanswered);
    expect(line.tone, AppStatusTone.neutral);
  });

  testWidgets('only an excluded app no guard stops is a leak', (tester) async {
    var line = await probed(tester, policy: excluding(strict: false));
    expect(line.tone, AppStatusTone.warning);
    expect(line.details, l10n.leakCheckReachedDetail);

    await tester.tap(find.text(l10n.commonClose));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    line = await probed(tester, policy: excluding(strict: true));
    expect(line.tone, AppStatusTone.good);
    expect(line.details, l10n.leakCheckGuarded);
  });

  testWidgets('with every app in the tunnel there is nobody to leak to', (
    tester,
  ) async {
    final line = await probed(tester);

    expect(line.tone, AppStatusTone.good);
    expect(line.details, l10n.leakCheckNoneExcluded);
  });

  for (final mode in [AppsMode.onlyListed, AppsMode.allExceptListed]) {
    testWidgets('a list of nobody in ${mode.name} leaves nobody out', (
      tester,
    ) async {
      final line = await probed(
        tester,
        policy: TrafficPolicy(
          appsEnabled: true,
          appsMode: mode,
          strictSplitTunnel: false,
        ),
      );

      expect(line.tone, AppStatusTone.good);
      expect(line.details, l10n.leakCheckNoneExcluded);
    });
  }

  testWidgets('strict mode does not count where the engine has no guard', (
    tester,
  ) async {
    final line = await probed(
      tester,
      policy: excluding(strict: true),
      protocol: VpnProtocol.ikev2,
    );

    expect(line.tone, AppStatusTone.warning);
  });
}
