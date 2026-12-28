import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/features/traffic/app_picker.dart';
import 'package:verqis_client/features/traffic/apps_providers.dart';
import 'package:verqis_client/features/traffic/installed_app_row.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

InstalledApp _app(String packageName, String name, {int? uid}) => InstalledApp(
  packageName: packageName,
  name: name,
  hasIcon: false,
  isLaunchable: true,
  isSystem: false,
  uid: uid,
);

final List<InstalledApp> _installed = [
  _app('com.termux', 'Termux', uid: 10689),
  _app('com.termux.api', 'Termux:API', uid: 10689),
  _app('com.termux.boot', 'Termux:Boot', uid: 10689),
  _app('com.termux.widget', 'Termux:Widget', uid: 10689),
  _app('org.mozilla.firefox', 'Firefox', uid: 10580),
];

void main() {
  Future<void> pumpPicker(
    WidgetTester tester, {
    required bool namesSharedUid,
    List<String> selected = const [],
    AppToggled? onToggled,
    List<InstalledApp> installed = const [],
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
          installedAppsProvider.overrideWith(
            (ref) async => installed.isEmpty ? _installed : installed,
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: AppPicker(
              selected: selected,
              onToggled: onToggled ?? (_, {required checked}) {},
              namesSharedUid: namesSharedUid,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The VPN filters by uid, so choosing one of them chooses the others too.
  testWidgets('a row names the packages sharing its uid', (tester) async {
    await pumpPicker(tester, namesSharedUid: true);

    expect(
      find.text('Shares the network with Termux:API, Termux:Boot and 1 more'),
      findsOneWidget,
    );
    expect(
      find.text('Shares the network with Termux, Termux:Boot and 1 more'),
      findsOneWidget,
    );
    expect(find.textContaining('Firefox,'), findsNothing);
  });

  testWidgets('an unchosen package of a chosen group says it goes along', (
    tester,
  ) async {
    await pumpPicker(tester, namesSharedUid: true, selected: ['com.termux']);

    expect(find.textContaining('Goes as the chosen Termux:'), findsNWidgets(3));
    expect(
      find.text('Shares the network with Termux:API, Termux:Boot and 1 more'),
      findsOneWidget,
    );
  });

  testWidgets('the picker of a key says nothing about uids', (tester) async {
    await pumpPicker(tester, namesSharedUid: false);

    expect(find.textContaining('Shares the network'), findsNothing);
  });

  testWidgets('a chosen package no longer installed is taken back alone', (
    tester,
  ) async {
    (String, bool)? toggled;
    await pumpPicker(
      tester,
      namesSharedUid: true,
      selected: ['org.mozilla.firefox', 'com.example.gone'],
      onToggled: (package, {required checked}) => toggled = (package, checked),
    );

    final row = find.ancestor(
      of: find.text('com.example.gone'),
      matching: find.byType(InstalledAppRow),
    );
    expect(
      find.descendant(of: row, matching: find.text('not installed')),
      findsOneWidget,
    );
    await tester.tap(row);

    expect(toggled, ('com.example.gone', false));
  });

  testWidgets('a row scrolled under the pinned search takes no tap', (
    tester,
  ) async {
    String? toggled;
    await pumpPicker(
      tester,
      namesSharedUid: false,
      installed: [
        for (var index = 0; index < 40; index++)
          _app('com.example.app$index', 'App $index'),
      ],
      onToggled: (package, {required checked}) => toggled = package,
    );

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pumpAndSettle();
    final field = tester.getRect(find.byType(TextField));
    final below = Offset(field.center.dx, field.bottom + 4);
    expect(
      find
          .byType(InstalledAppRow)
          .evaluate()
          .any(
            (row) => tester.getRect(find.byWidget(row.widget)).contains(below),
          ),
      isTrue,
    );
    await tester.tapAt(below);

    expect(toggled, isNull);
  });
}
