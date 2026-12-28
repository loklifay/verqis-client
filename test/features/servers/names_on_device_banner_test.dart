import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/names_on_device_banner.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/storage/in_memory_secure_store.dart';

const Server _server = Server(
  id: 'a',
  name: 'Amsterdam',
  hostName: '203.0.113.10',
  containers: [],
);

void main() {
  late AppLocalizations l10n;
  late ProviderContainer container;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        secureStoreProvider.overrideWith((ref) async => InMemorySecureStore()),
      ],
    );
  });

  tearDown(() => container.dispose());

  Future<void> show(WidgetTester tester, Server server) async {
    await container.read(serversControllerProvider.future);
    await container.read(serversControllerProvider.notifier).add(server);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.dark),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: NamesOnDeviceBanner(serverId: 'a')),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  DateTime? stored() => container
      .read(serversControllerProvider)
      .value
      ?.servers
      .single
      .namesOnDeviceUntil;

  testWidgets('says why names are resolved here, and until when', (
    tester,
  ) async {
    final until = DateTime.now().add(const Duration(hours: 5));
    await show(tester, _server.copyWith(namesOnDeviceUntil: until));

    expect(find.text(l10n.serverNamesOnDeviceTitle), findsOneWidget);
    expect(
      find.text(
        l10n.serverNamesOnDeviceMessage(
          DateFormat.MMMd('en').add_Hm().format(until),
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('is gone from a server never flagged', (tester) async {
    await show(tester, _server);

    expect(find.text(l10n.serverNamesOnDeviceTitle), findsNothing);
  });

  testWidgets('is gone once the day is over', (tester) async {
    await show(
      tester,
      _server.copyWith(
        namesOnDeviceUntil: DateTime.now().subtract(const Duration(minutes: 1)),
      ),
    );

    expect(find.text(l10n.serverNamesOnDeviceTitle), findsNothing);
  });

  testWidgets('taking it off clears the flag at once', (tester) async {
    await show(
      tester,
      _server.copyWith(
        namesOnDeviceUntil: DateTime.now().add(const Duration(hours: 5)),
      ),
    );

    await tester.tap(find.text(l10n.serverNamesOnDeviceRemove));
    await tester.pumpAndSettle();

    expect(stored(), isNull);
    expect(find.text(l10n.serverNamesOnDeviceTitle), findsNothing);
  });
}
