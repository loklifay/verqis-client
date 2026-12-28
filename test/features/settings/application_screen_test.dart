import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/desktop/desktop_providers.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/desktop/windows_autostart.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/data/config/json_read.dart';
import 'package:verqis_client/data/network/trusted_networks_codec.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/storage/app_reset.dart';
import 'package:verqis_client/data/storage/storage_providers.dart';
import 'package:verqis_client/domain/traffic/rule_group.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/features/settings/background_work_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/features/icons/chosen_icon_view.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/desktop/fake_renderer_choice.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

/// The registry, without the registry.
final class FakeAutostart implements Autostart {
  FakeAutostart({this.enabled = false, this.minimized = true});

  bool enabled;
  bool minimized;

  int writes = 0;

  @override
  bool get isEnabled => enabled;

  @override
  bool get startsMinimized => minimized;

  @override
  bool setEnabled({required bool enabled, bool minimized = true}) {
    writes++;
    this.enabled = enabled;
    this.minimized = minimized;
    return true;
  }
}

/// Closing starts by writing the widget back to standard: the write is
/// counted and never answered, so the test process is not the one closed.
final class _ClosingSystemChannel extends SystemChannelDefaults {
  int closings = 0;
  bool exempt = true;
  int exemptionsAsked = 0;

  /// Thrown instead of an answer about background work.
  AppFailure? exemptUnknown;

  /// Holds the answer about background work until completed.
  Completer<void>? answeringExempt;

  bool takesAutoConnect = true;

  @override
  Future<bool> setAutoConnect({required bool enabled}) async =>
      takesAutoConnect;

  @override
  Future<bool> batteryExempt() async {
    await answeringExempt?.future;
    final unknown = exemptUnknown;
    if (unknown != null) throw unknown;
    return exempt;
  }

  @override
  Future<bool> requestBatteryExemption() async {
    exemptionsAsked++;
    return true;
  }

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<bool?> setWidgetTransparency(int percent) {
    closings++;
    return Completer<bool?>().future;
  }
}

void main() {
  late FakeAutostart autostart;
  late _ClosingSystemChannel system;
  late InMemoryRendererChoice renderer;
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late InMemorySecureStore networks;
  late InMemorySecureStore policy;
  late InMemorySecretKeyStore secretKey;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    autostart = FakeAutostart();
    renderer = InMemoryRendererChoice();
    system = _ClosingSystemChannel();
    channel = FakeTunnelChannel();
    networks = InMemorySecureStore();
    policy = InMemorySecureStore();
    secretKey = InMemorySecretKeyStore(const [1, 2, 3]);
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        autostartProvider.overrideWithValue(autostart),
        rendererChoiceProvider.overrideWithValue(renderer),
        systemChannelProvider.overrideWithValue(system),
        backgroundWorkSupportedProvider.overrideWithValue(true),
        appResetProvider.overrideWith(
          (ref) async => AppReset(
            documents: const [],
            secretKey: secretKey,
            preferences: preferences,
          ),
        ),
        ...TestService(channel: channel).overrides,
        ...TestStores(
          trustedNetworks: networks,
          trafficPolicy: policy,
          localCopies: InMemorySecureStore(),
        ).overrides,
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.application);
    await tester.pumpAndSettle();
  }

  Future<void> frames(WidgetTester tester) async {
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> unfoldSections(WidgetTester tester) async {
    await tester.scrollUntilVisible(find.text('Reset settings'), 200);
    await tester.tap(find.text('Reset settings'));
    await tester.pumpAndSettle();
  }

  Future<void> tick(WidgetTester tester, String section) async {
    // The last: the screen names the same networks under the auto-connect.
    final tile = find.text(section).last;
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    await tester.tap(tile);
    await tester.pump();
  }

  testWidgets('everything is deleted only once the button is held', (
    tester,
  ) async {
    await pump(tester);
    final everything = find.text('Reset and delete all data');
    await tester.scrollUntilVisible(everything, 200);

    await tester.holdToConfirm(
      everything,
      duration: AppHoldButton.holdDuration ~/ 2,
    );
    await tester.pumpAndSettle();

    expect(secretKey.key, isNotNull);
    expect(find.text('Hold to confirm'), findsOneWidget);
  });

  testWidgets('the full reset names its cost and takes the logs with it', (
    tester,
  ) async {
    channel
      ..savingLogs = true
      ..logText = 'tunnel line';
    await pump(tester);
    final everything = find.text('Reset and delete all data');
    await tester.scrollUntilVisible(everything, 200);
    expect(find.textContaining('This cannot be undone'), findsOneWidget);

    await tester.holdToConfirm(everything);
    await frames(tester);

    expect(channel.logText, isEmpty);
    expect(channel.savingLogs, isFalse);
    expect(secretKey.key, isNull);
  });

  testWidgets('a reset that left the key behind says so on the screen and '
      'runs again', (tester) async {
    secretKey.keeps = false;
    await pump(tester);
    final everything = find.text('Reset and delete all data');
    await tester.scrollUntilVisible(everything, 200);
    await tester.holdToConfirm(everything);
    await tester.pumpAndSettle();

    expect(find.byType(AppDialog), findsNothing);
    expect(find.textContaining('Not everything was deleted'), findsOneWidget);
    expect(secretKey.key, isNotNull);

    secretKey.keeps = true;
    await tester.ensureVisible(find.widgetWithText(AppButton, 'Retry'));
    await tester.tap(find.widgetWithText(AppButton, 'Retry'));
    // The application is closing: its retry button spins to the end.
    await frames(tester);

    expect(secretKey.key, isNull);
  });

  testWidgets('leaving a reset that left data behind closes the application', (
    tester,
  ) async {
    secretKey.keeps = false;
    await pump(tester);
    final everything = find.text('Reset and delete all data');
    await tester.scrollUntilVisible(everything, 200);
    await tester.holdToConfirm(everything);
    await tester.pumpAndSettle();
    expect(system.closings, 0);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(system.closings, 1);
    expect(find.textContaining('Not everything was deleted'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    expect(system.closings, 2);
    expect(find.textContaining('Not everything was deleted'), findsOneWidget);
  });

  testWidgets('a reset by section unfolds in place and resets once held', (
    tester,
  ) async {
    await pump(tester);
    await unfoldSections(tester);

    expect(find.byType(AppDialog), findsNothing);
    final reset = find.text('Reset what is ticked');
    expect(
      tester
          .widget<AppHoldButton>(
            find.ancestor(of: reset, matching: find.byType(AppHoldButton)),
          )
          .onConfirmed,
      isNull,
    );

    await tick(tester, 'Trusted networks');
    await tester.ensureVisible(reset);
    await tester.pumpAndSettle();
    await tester.tap(reset);
    await frames(tester);
    expect(find.text('Settings reset'), findsNothing);

    await tester.holdToConfirm(reset);
    await frames(tester);

    expect(find.text('Settings reset'), findsOneWidget);
    expect(
      await networks.load(),
      isA<Success<Map<String, Object?>>>().having(
        (result) => decodeTrustedNetworks(
          readObject(result.value, NetworkKeys.trustedNetworks),
        ),
        'networks',
        isEmpty,
      ),
    );
  });

  testWidgets('a reset refused halfway leaves the screens on what was stored '
      'and says what is left on the screen', (tester) async {
    await container.read(trafficPolicyControllerProvider.future);
    await container
        .read(trafficPolicyControllerProvider.notifier)
        .setKillSwitch(KillSwitchMode.soft);
    networks.saveFailure = const StorageFailure(
      StorageFailureReason.writeFailed,
    );
    await pump(tester);
    await unfoldSections(tester);

    for (final name in ['Kill switch', 'Trusted networks']) {
      await tick(tester, name);
    }
    final reset = find.text('Reset what is ticked');
    await tester.ensureVisible(reset);
    await tester.pumpAndSettle();
    await tester.holdToConfirm(reset);
    await frames(tester);

    expect(find.text('Settings reset'), findsNothing);
    expect(find.byType(AppDialog), findsNothing);
    expect(find.text('Not everything was reset'), findsOneWidget);
    expect(find.textContaining('Not reset: Trusted networks'), findsOneWidget);
    expect(
      (await container.read(trafficPolicyControllerProvider.future)).killSwitch,
      KillSwitchMode.off,
    );

    networks.saveFailure = null;
    await tester.tap(find.widgetWithText(AppButton, 'Retry'));
    await frames(tester);

    expect(find.text('Not everything was reset'), findsNothing);
    expect(find.text('Settings reset'), findsOneWidget);
  });

  testWidgets('a reset by section refused halfway lets the screen go', (
    tester,
  ) async {
    networks.saveFailure = const StorageFailure(
      StorageFailureReason.writeFailed,
    );
    await pump(tester);
    await unfoldSections(tester);
    await tick(tester, 'Trusted networks');
    final reset = find.text('Reset what is ticked');
    await tester.ensureVisible(reset);
    await tester.pumpAndSettle();
    await tester.holdToConfirm(reset);
    await frames(tester);
    expect(find.text('Not everything was reset'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('Not everything was reset'), findsNothing);
    expect(system.closings, 0);
  });

  testWidgets('the desktop settings are both there', (tester) async {
    await pump(tester);

    expect(find.text('Start at sign-in'), findsOneWidget);
    expect(find.text('Closing the window hides it'), findsOneWidget);
  });

  testWidgets('autostart follows the registry, not a stored copy', (
    tester,
  ) async {
    await pump(tester);

    await tester.tap(find.text('Start at sign-in'));
    await tester.pumpAndSettle();

    expect(autostart.isEnabled, isTrue);
    expect(autostart.writes, 1);
    expect(container.read(autostartControllerProvider), isTrue);
  });

  testWidgets('closing to the tray is on until it is turned off', (
    tester,
  ) async {
    await pump(tester);
    expect(container.read(closeToTrayControllerProvider), isTrue);

    await tester.tap(find.text('Closing the window hides it'));
    await tester.pumpAndSettle();

    expect(container.read(closeToTrayControllerProvider), isFalse);
  });

  testWidgets('the renderer offers a restart only while it would change', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Restart'), findsNothing);

    await tester.tap(find.text('Previous renderer (Skia)'));
    await tester.pumpAndSettle();

    expect(renderer.legacy, isTrue);
    expect(find.text('Restart'), findsOneWidget);

    await tester.tap(find.text('Previous renderer (Skia)'));
    await tester.pumpAndSettle();

    expect(renderer.legacy, isFalse);
    expect(find.text('Restart'), findsNothing);
  }, skip: !Platform.isWindows);

  testWidgets('a renderer choice that could not be stored stays as it was', (
    tester,
  ) async {
    renderer.refuses = true;
    await pump(tester);

    await tester.tap(find.text('Previous renderer (Skia)'));
    await tester.pumpAndSettle();

    expect(container.read(legacyRendererControllerProvider), isFalse);
    expect(find.text('Restart'), findsNothing);
  }, skip: !Platform.isWindows);

  testWidgets('starting into the tray is offered only while autostart is on', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Start into the tray'), findsNothing);

    await tester.tap(find.text('Start at sign-in'));
    await tester.pumpAndSettle();
    expect(autostart.isEnabled, isTrue);
    expect(autostart.startsMinimized, isTrue);

    await tester.tap(find.text('Start into the tray'));
    await tester.pumpAndSettle();

    expect(autostart.startsMinimized, isFalse);
  });

  test('the forced quit flag is taken once', () {
    final quit = container.read(quitOnCloseControllerProvider.notifier);

    expect(quit.take(), isFalse);

    quit.request();
    expect(container.read(quitOnCloseControllerProvider), isTrue);
    expect(quit.take(), isTrue);
    expect(quit.take(), isFalse);
  });

  testWidgets('the trusted networks are one step from autoconnect', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text('None yet'), findsOneWidget);
    await tester.tap(find.text('Trusted networks'));
    await tester.pumpAndSettle();

    expect(
      container.read(routerProvider).state.uri.path,
      AppRoutes.trustedNetworks,
    );
  });

  testWidgets('the language comes first and the resets last', (tester) async {
    await pump(tester);

    final language = tester.getTopLeft(find.text('Language')).dy;
    final start = tester.getTopLeft(find.text('Start')).dy;
    expect(language, lessThan(start));
    await tester.scrollUntilVisible(find.text('Reset'), 200);
    expect(
      tester.getTopLeft(find.text('Reset')).dy,
      lessThan(tester.getTopLeft(find.text('Reset settings')).dy),
    );
  });

  testWidgets('background work is asked for only while it is missing', (
    tester,
  ) async {
    system.exempt = false;
    await pump(tester);

    await tester.tap(
      find.text('Not allowed: the system may stop Verqis and drop the tunnel'),
    );
    await tester.pumpAndSettle();
    expect(system.exemptionsAsked, 1);

    system.exempt = true;
    container.invalidate(backgroundWorkAllowedProvider);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allowed: battery saving does not stop Verqis'));
    await tester.pumpAndSettle();

    expect(system.exemptionsAsked, 1);
  });

  testWidgets('background work is not called allowed before an answer', (
    tester,
  ) async {
    const allowed = 'Allowed: battery saving does not stop Verqis';
    const unknown = 'Could not be checked. Tap to check again';
    final answering = system.answeringExempt = Completer();
    system.exemptUnknown = const PlatformFailure(
      PlatformFailureReason.callFailed,
    );
    await pump(tester);

    expect(find.text('Checking...'), findsOneWidget);
    expect(find.text(allowed), findsNothing);

    answering.complete();
    await tester.pumpAndSettle();
    expect(find.text(unknown), findsOneWidget);
    expect(find.text(allowed), findsNothing);

    system.exemptUnknown = null;
    await tester.tap(find.text(unknown));
    await tester.pumpAndSettle();
    expect(find.text(allowed), findsOneWidget);
    expect(system.exemptionsAsked, 0);
  });

  testWidgets('a choice the boot receiver refused is told again by a tap', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Not applied for a reboot'), findsNothing);

    system.takesAutoConnect = false;
    await tester.tap(find.text('Connect on start'));
    await tester.pumpAndSettle();
    expect(find.text('Not applied for a reboot'), findsOneWidget);

    system.takesAutoConnect = true;
    await tester.tap(find.text('Not applied for a reboot'));
    await tester.pumpAndSettle();
    expect(find.text('Not applied for a reboot'), findsNothing);
  });

  testWidgets('autoconnect is off until it is asked for', (tester) async {
    await pump(tester);
    expect(container.read(autoConnectControllerProvider), isFalse);
    expect(find.textContaining('returns after a reboot'), findsOneWidget);

    await tester.tap(find.text('Connect on start'));
    await tester.pumpAndSettle();

    expect(container.read(autoConnectControllerProvider), isTrue);
  });

  testWidgets('SSH looks like OpenSSH only once it is asked to', (
    tester,
  ) async {
    await pump(tester);
    expect(container.read(sshAsOpenSshControllerProvider), isFalse);

    await tester.scrollUntilVisible(find.text('Look like OpenSSH'), 200);
    await tester.tap(find.text('Look like OpenSSH'));
    await tester.pumpAndSettle();

    expect(container.read(sshAsOpenSshControllerProvider), isTrue);
    expect(
      container.read(sharedPreferencesProvider).getBool(sshAsOpenSshKey),
      isTrue,
    );
  });

  testWidgets('a sheet covers the window, navigation bar included', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(500, 900);
    addTearDown(tester.view.reset);
    await pump(tester);

    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();

    expect(
      tester.getSize(find.byType(ModalBarrier).last).height,
      900,
      reason: 'the barrier stops short of the bottom',
    );
  });

  testWidgets('a sheet stands above the keyboard', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(500, 900);
    addTearDown(tester.view.reset);
    await pump(tester);

    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();

    final list = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(SingleChildScrollView),
    );
    final withoutKeyboard = tester.getRect(list).bottom;

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();

    final withKeyboard = tester.getRect(list).bottom;
    expect(withKeyboard, lessThan(withoutKeyboard));
    expect(withKeyboard, lessThanOrEqualTo(600));
  });

  testWidgets('the language picker offers what the build carries', (
    tester,
  ) async {
    await pump(tester);

    await tester.ensureVisible(find.text('Language'));
    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();

    expect(find.text('System'), findsWidgets);
    for (final language in AppLanguage.values) {
      final endonym = language.endonym;
      if (endonym == null) continue;
      expect(
        find.text(endonym),
        findsOneWidget,
        reason: '${language.name} is missing from the picker',
      );
    }

    final russian = find.text('Русский');
    await tester.ensureVisible(russian);
    await tester.tap(russian);
    await tester.pumpAndSettle();

    expect(container.read(languageControllerProvider), AppLanguage.russian);
  });

  testWidgets(
    'the language row shows the flag of its choice, none for system',
    (tester) async {
      await pump(tester);
      Finder flag(String title) => find.descendant(
        of: find.ancestor(
          of: find.text(title),
          matching: find.byType(AppNavigationTile),
        ),
        matching: find.byType(FlagView),
      );
      expect(flag('Language'), findsNothing);
      final rowHeight = tester
          .getSize(find.widgetWithText(AppNavigationTile, 'Language'))
          .height;

      await container
          .read(languageControllerProvider.notifier)
          .select(AppLanguage.german);
      await tester.pumpAndSettle();

      expect(flag('Sprache'), findsOneWidget);
      expect(
        tester.widget<FlagView>(flag('Sprache')).countryCode,
        AppLanguage.german.flag,
      );
      expect(
        tester
            .getSize(find.widgetWithText(AppNavigationTile, 'Sprache'))
            .height,
        rowHeight,
      );
    },
  );

  testWidgets('the languages are searched by endonym, name and code', (
    tester,
  ) async {
    await pump(tester);

    await tester.ensureVisible(find.text('Language'));
    await tester.tap(find.text('Language'));
    await tester.pumpAndSettle();
    final search = find.byType(AppTextField).first;

    await tester.enterText(search, 'german');
    await tester.pumpAndSettle();
    expect(find.text('Deutsch'), findsOneWidget);
    expect(find.text('Русский'), findsNothing);

    await tester.enterText(search, 'ua');
    await tester.pumpAndSettle();
    expect(find.text('Українська'), findsOneWidget);
    expect(find.text('Deutsch'), findsNothing);

    await tester.enterText(search, 'Türk');
    await tester.pumpAndSettle();
    expect(find.text('Türkçe'), findsOneWidget);

    await tester.enterText(search, 'klingon');
    await tester.pumpAndSettle();
    expect(find.text('Nothing found'), findsOneWidget);
  });
}
