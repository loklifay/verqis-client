import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:verqis_client/features/protocols/xdrive_grant_sheet.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

/// Opens the sheet from a button. [granted] receives what it pops with.
Future<void> _open(
  WidgetTester tester,
  List<XrayXdriveGrant?> granted, {
  XrayXdriveGrant? replacing,
}) async {
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  final preferences = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(
      allowList: appPreferenceKeys,
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
      child: MaterialApp(
        theme: buildAppTheme(palette: AppColors.dark),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => granted.add(
                await showXdriveGrantSheet(context, replacing: replacing),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

/// The S3 form's fields in their order on the screen.
Future<void> _fill(
  WidgetTester tester, {
  String endpoint = 'https://storage.example.com',
  String bucket = 'exchange',
  String accessKey = 'AKIAIOSFODNN7EXAMPLE',
  String secretKey = 'secret',
}) async {
  final fields = find.byType(TextField);
  await tester.enterText(fields.at(0), endpoint);
  await tester.enterText(fields.at(2), bucket);
  await tester.enterText(fields.at(3), accessKey);
  await tester.enterText(fields.at(4), secretKey);
}

void main() {
  testWidgets('a bucket over plain HTTP is refused in the field', (
    tester,
  ) async {
    final granted = <XrayXdriveGrant?>[];
    await _open(tester, granted);
    final l10n = AppLocalizations.of(tester.element(find.text('S3')));

    await tester.tap(find.text('S3'));
    await tester.pumpAndSettle();
    await _fill(tester, endpoint: 'http://storage.example.com');
    await tester.tap(find.text(l10n.xrayXdriveS3Connect));
    await tester.pumpAndSettle();

    expect(find.text(l10n.xrayXdriveS3EndpointInvalid), findsOneWidget);
    expect(granted, isEmpty);
  });

  testWidgets('a bucket that passes comes back as the grant', (tester) async {
    final granted = <XrayXdriveGrant?>[];
    await _open(tester, granted);
    final l10n = AppLocalizations.of(tester.element(find.text('S3')));

    await tester.tap(find.text('S3'));
    await tester.pumpAndSettle();
    await _fill(tester);
    await tester.tap(find.text(l10n.xrayXdriveS3Connect));
    await tester.pumpAndSettle();

    final grant = granted.single;
    expect(grant, isA<XrayS3Grant>());
    if (grant is! XrayS3Grant) return;
    expect(grant.endpoint, 'https://storage.example.com');
    expect(grant.pathStyle, isTrue);
    expect(grant.accessKey, 'AKIAIOSFODNN7EXAMPLE');
  });

  testWidgets('a reissue of a bucket opens on it and warns of the old keys', (
    tester,
  ) async {
    await _open(
      tester,
      [],
      replacing: const XrayS3Grant(
        endpoint: 'https://storage.example.com',
        region: '',
        bucket: 'exchange',
        pathStyle: true,
        accessKey: 'old',
        secretKey: 'old',
        folder: 'x-old',
      ),
    );
    final l10n = AppLocalizations.of(tester.element(find.text('S3')));

    expect(find.text(l10n.xrayXdriveS3ReissueMessage), findsOneWidget);
    final fields = tester.widgetList<TextField>(find.byType(TextField));
    expect(fields.first.controller?.text, 'https://storage.example.com');
    expect(fields.last.controller?.text, isEmpty);
  });
}
