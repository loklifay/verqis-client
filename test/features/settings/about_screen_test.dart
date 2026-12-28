import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/project_links.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/version.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/service_client.dart';
import 'package:verqis_client/data/platform/link_opener.dart';
import 'package:verqis_client/data/update/update_download.dart';
import 'package:verqis_client/data/update/update_installer.dart';
import 'package:verqis_client/data/update/update_source.dart';
import 'package:verqis_client/domain/update/release_version.dart';
import 'package:verqis_client/domain/update/retraction.dart';
import 'package:verqis_client/domain/update/update_release.dart';
import 'package:verqis_client/features/settings/tunnel_game_screen.dart';
import 'package:verqis_client/features/settings/update_providers.dart';
import 'package:verqis_client/shared/widgets/app_banner.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:verqis_client/shared/widgets/brand_mark.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

final ReleaseVersion _running = ReleaseVersion.parse(appRelease)!;
final ReleaseVersion _next = ReleaseVersion(
  _running.year,
  _running.month,
  _running.day + 1,
  1,
);

final class _Source implements UpdateSource {
  const _Source({required this.newer, this.withdrawn});

  /// False for a build that already is the newest.
  final bool newer;

  /// Why the latest manifest says the running build was withdrawn.
  final RetractionReason? withdrawn;

  @override
  Future<Result<UpdateRelease?>> latest() async => Result.success(
    newer
        ? UpdateRelease(
            version: _next,
            signed: DateTime.utc(2026, 11, 7),
            assets: {
              'test': UpdateAsset(
                name: 'verqis.apk',
                url: Uri.parse('https://example.org/verqis.apk'),
                sha256: 'a' * 64,
                size: 1,
              ),
            },
            manifest: '{}',
            signature: '',
            retracted: {_running: ?withdrawn},
          )
        : null,
  );
}

final class _Installer implements UpdateInstaller {
  _Installer({this.knows = true});

  /// False is an installer that cannot tell yet, as Windows before the
  /// service has answered.
  final bool knows;

  @override
  bool? offers(UpdateRelease release) => knows ? true : null;

  @override
  Stream<void> get learned => const Stream<void>.empty();

  @override
  Future<Result<void>> install(
    UpdateRelease release, {
    required UpdateProgress onProgress,
  }) async => const Result.success(null);

  @override
  Future<void> arrived() async {}
}

/// How far the mark on the stage has faded in.
double markOpacity(WidgetTester tester) => tester
    .widget<FadeTransition>(
      find
          .ancestor(
            of: find.byType(BrandMark),
            matching: find.byType(FadeTransition),
          )
          .first,
    )
    .opacity
    .value;

void main() {
  late FakeTunnelChannel channel;

  final opened = <Uri>[];

  Future<void> pump(
    WidgetTester tester, {
    required bool releases,
    bool newer = true,
    bool opens = true,
    ServiceStatus? service,
    bool settle = true,
    bool installs = true,
    bool knows = true,
    RetractionReason? withdrawn,
  }) async {
    opened.clear();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        ...TestStores().overrides,
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel, status: service).overrides,
        updateInstallerProvider.overrideWithValue(
          installs ? _Installer(knows: knows) : null,
        ),
        if (releases)
          updateSourceProvider.overrideWithValue(
            _Source(newer: newer, withdrawn: withdrawn),
          ),
        linkOpenerProvider.overrideWithValue((url) async {
          opened.add(url);
          return opens;
        }),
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
    container.read(routerProvider).go(AppRoutes.about);
    if (settle) await tester.pumpAndSettle();
  }

  List<String> catchCopies() {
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
    return copied;
  }

  testWidgets('a release that was found is offered by its version', (
    tester,
  ) async {
    await pump(tester, releases: true);

    expect(find.text('Update available'), findsOneWidget);
    expect(find.text('Version $_next is available'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Update'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Check'), findsNothing);
  });

  testWidgets('a withdrawn version says why above the offer', (tester) async {
    await pump(tester, releases: true, withdrawn: RetractionReason.security);

    expect(find.text('Version $appRelease is withdrawn'), findsOneWidget);
    expect(
      find.text(
        'A vulnerability was found in it. Update to the latest version.',
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(AppButton, 'Releases page'), findsNothing);
    expect(find.widgetWithText(AppButton, 'Update'), findsOneWidget);
  });

  testWidgets('a release waiting for the service leaves the check at hand', (
    tester,
  ) async {
    await pump(tester, releases: true, knows: false);

    expect(find.text('Update found, waiting for the service'), findsOneWidget);
    final check = tester.widget<AppButton>(
      find.widgetWithText(AppButton, 'Check'),
    );
    expect(check.loading, isFalse);
    expect(check.onPressed, isNotNull);
  });

  testWidgets('where nothing installs updates it leads to the releases', (
    tester,
  ) async {
    await pump(
      tester,
      releases: true,
      installs: false,
      withdrawn: RetractionReason.connection,
    );

    expect(
      find.text('A bug in it breaks connecting. Update to the latest version.'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(AppButton, 'Releases page'));
    await tester.pump();

    expect(opened.single.host, 'github.com');
    expect(opened.single.path, endsWith('/releases/latest'));
  });

  testWidgets('the newest build is said to be current and offers nothing', (
    tester,
  ) async {
    await pump(tester, releases: true, newer: false);

    expect(find.text('This is the latest version'), findsOneWidget);
    expect(find.byType(AppBanner), findsNothing);
    expect(find.widgetWithText(AppButton, 'Check'), findsOneWidget);
  });

  testWidgets('a build that cannot look for releases shows no such card', (
    tester,
  ) async {
    await pump(tester, releases: false);

    expect(find.text('Updates'), findsNothing);
    expect(find.text('Check'), findsNothing);
    expect(find.byType(AppStatusLine), findsNothing);
  });

  testWidgets('a tap on the version copies it with the service', (
    tester,
  ) async {
    final copied = catchCopies();
    await pump(tester, releases: false, service: ServiceStatus.ready);

    await tester.tap(find.text(appVersion));
    await tester.pump();

    expect(copied, hasLength(1));
    expect(copied.single, startsWith('app $appVersion\nservice '));
    expect(find.text('Copied'), findsOneWidget);
  });

  testWidgets('without a service the version is copied alone', (tester) async {
    final copied = catchCopies();
    await pump(tester, releases: false);

    expect(find.text('Service'), findsNothing);
    await tester.tap(find.text(appVersion));
    await tester.pump();

    expect(copied, [appVersion]);
  });

  testWidgets('seven presses on the mark open the hidden game', (tester) async {
    await pump(tester, releases: false);
    final mark = find.byType(BrandMark).first;

    for (var press = 1; press <= 3; press++) {
      await tester.tap(mark);
      await tester.pump();
    }
    expect(find.text('4 more presses'), findsOneWidget);
    for (var press = 4; press <= 7; press++) {
      await tester.tap(mark);
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(find.byType(TunnelGameScreen), findsOneWidget);
  });

  testWidgets('the mark grows into place as the screen opens', (tester) async {
    await pump(tester, releases: false, settle: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(markOpacity(tester), lessThan(1));
    await tester.pumpAndSettle();
    expect(markOpacity(tester), 1);
  });

  testWidgets('with reduced motion the mark stands in place at once', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pump(tester, releases: false, settle: false);
    await tester.pump();

    expect(markOpacity(tester), 1);
  });

  testWidgets('the source code and the licence open where they are published', (
    tester,
  ) async {
    await pump(tester, releases: false);

    await tester.tap(find.text('Source code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GPL-3.0-or-later · © 2026 loklifay'));
    await tester.pumpAndSettle();

    expect(opened, [sourceRepository, licenceText]);
  });

  testWidgets('what is new opens the release of the running build', (
    tester,
  ) async {
    await pump(tester, releases: false);

    await tester.tap(find.text("What's new"));
    await tester.pumpAndSettle();

    expect('${opened.single}', endsWith('/releases/tag/v$appVersion'));
  });

  testWidgets('a device with nothing to open a link gets it copied', (
    tester,
  ) async {
    final copied = catchCopies();
    await pump(tester, releases: false, opens: false);

    await tester.tap(find.text('Source code'));
    await tester.pumpAndSettle();

    expect(copied, ['$sourceRepository']);
  });
}
