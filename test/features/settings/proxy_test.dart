import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/platform/system_channel.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/settings/proxy_codec.dart';
import 'package:verqis_client/data/settings/proxy_repository.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/domain/settings/port_holder.dart';
import 'package:verqis_client/domain/settings/proxy_profile.dart';
import 'package:verqis_client/domain/traffic/rule_group.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/proxy_links.dart';
import 'package:verqis_client/features/settings/proxy_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/shared/widgets/app_choice.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/shared/widgets/private_cover.dart';
import 'package:verqis_client/shared/widgets/qr_codes_view.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

final class _SystemChannel extends SystemChannelDefaults {
  _SystemChannel({required this.localNetwork});

  final bool localNetwork;

  @override
  Future<List<InstalledApp>> installedApps() async => const [];

  @override
  Future<Uint8List?> appIcon(String packageName, {int size = 96}) async => null;

  @override
  Future<bool> localNetworkGranted() async => localNetwork;
}

void main() {
  late SharedPreferencesWithCache preferences;
  late FakeTunnelChannel channel;
  late AppLocalizations l10n;
  late Set<int> taken;
  late int? free;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  setUp(() async {
    taken = {};
    free = 49160;
    channel = FakeTunnelChannel();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
  });

  tearDown(() async => channel.dispose());

  ProviderContainer build({
    bool supported = true,
    SecureStore? store,
    bool localNetwork = true,
    bool? desktop,
  }) {
    final container = ProviderContainer(
      overrides: [
        systemChannelProvider.overrideWithValue(
          _SystemChannel(localNetwork: localNetwork),
        ),
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(proxyProfile: store).overrides,
        proxyModeSupportedProvider.overrideWithValue(supported),
        portProbeProvider.overrideWithValue(
          (port) async => !taken.contains(port),
        ),
        portPickerProvider.overrideWithValue(() async => free),
        if (desktop != null) onDesktopHostProvider.overrideWithValue(desktop),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> open(
    WidgetTester tester,
    ProviderContainer container,
    String route,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1600);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(route);
    await tester.pumpAndSettle();
  }

  group('the proxy profile', () {
    test('draws credentials the first time the mode is switched on', () async {
      final container = build();
      final controller = container.read(
        proxyProfileControllerProvider.notifier,
      );
      await container.read(proxyProfileControllerProvider.future);

      await controller.setMode(ProxyMode.loopback);

      final profile = container.read(proxyProfileControllerProvider).value!;
      expect(profile.user, isNotEmpty);
      expect(profile.password, isNotEmpty);
      expect(profile.complete, isTrue);
    });

    test('keeps the credentials it already had', () async {
      final container = build();
      final controller = container.read(
        proxyProfileControllerProvider.notifier,
      );
      await container.read(proxyProfileControllerProvider.future);

      await controller.setMode(ProxyMode.loopback);
      final first = container.read(proxyProfileControllerProvider).value!;
      await controller.setMode(ProxyMode.off);
      await controller.setMode(ProxyMode.share);

      final second = container.read(proxyProfileControllerProvider).value!;
      expect(second.user, first.user);
      expect(second.password, first.password);
      expect(second.mode, ProxyMode.share);
    });

    test('draws a new password when asked, and only then', () async {
      final container = build();
      final controller = container.read(
        proxyProfileControllerProvider.notifier,
      );
      await container.read(proxyProfileControllerProvider.future);
      await controller.setMode(ProxyMode.loopback);
      final before = container.read(proxyProfileControllerProvider).value!;

      await controller.redrawPassword();

      final after = container.read(proxyProfileControllerProvider).value!;
      expect(after.password, isNot(before.password));
      expect(after.user, before.user);
    });

    test('is incomplete once the password is cleared', () async {
      final container = build();
      final controller = container.read(
        proxyProfileControllerProvider.notifier,
      );
      await container.read(proxyProfileControllerProvider.future);
      await controller.setMode(ProxyMode.loopback);

      await controller.setCredentials(user: 'someone', password: '');

      expect(
        container.read(proxyProfileControllerProvider).value!.complete,
        isFalse,
      );
    });

    group('when an earlier write fails under a later edit', () {
      late InMemorySecureStore disk;
      late _AnsweredStore store;
      late ProviderContainer container;

      setUp(() async {
        disk = InMemorySecureStore();
        store = _AnsweredStore(disk);
        container = build(store: store);
        await container.read(proxyProfileControllerProvider.future);
      });

      Future<ProxyMode> stored() async =>
          switch (await ProxyRepository(disk).load()) {
            Success(:final value) => value.mode,
            Failure(:final failure) => fail('unreadable: $failure'),
          };

      Future<void> twoEdits({required bool secondKept}) async {
        final controller = container.read(
          proxyProfileControllerProvider.notifier,
        );
        final first = controller.setMode(ProxyMode.loopback);
        final second = controller.setMode(ProxyMode.share);
        await pumpEventQueue();
        store.answers[0].complete(false);
        store.answers[1].complete(secondKept);
        await Future.wait([first, second]);
      }

      test('shows the later edit the disk kept', () async {
        await twoEdits(secondKept: true);

        expect(await stored(), ProxyMode.share);
        expect(
          container.read(proxyProfileControllerProvider).value?.mode,
          ProxyMode.share,
        );
        expect(
          container.read(activeProxyProfileProvider).mode,
          ProxyMode.share,
        );
      });

      test('goes back to what the disk holds when both fail', () async {
        await twoEdits(secondKept: false);

        expect(await stored(), ProxyMode.off);
        expect(
          container.read(proxyProfileControllerProvider).value?.mode,
          ProxyMode.off,
        );
      });
    });

    test('names a port somebody else holds, and not its own', () async {
      final container = build();
      final controller = container.read(
        proxyProfileControllerProvider.notifier,
      );
      taken = {1081};

      expect(await controller.portTaken(1081, live: ProxySession.none), isTrue);
      expect(
        await controller.portTaken(1082, live: ProxySession.none),
        isFalse,
      );
      expect(
        await controller.portTaken(
          1081,
          live: const ProxySession(listening: '127.0.0.1:1081'),
        ),
        isFalse,
      );
    });
  });

  group('the proxy screen', () {
    testWidgets('names what the mode gives up only once it is chosen', (
      tester,
    ) async {
      final container = build();

      await open(tester, container, AppRoutes.proxy);
      expect(find.text(l10n.proxyLimitsTitle), findsNothing);

      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.loopback);
      await tester.pumpAndSettle();

      expect(find.text(l10n.proxyLimitsTitle), findsOneWidget);
    });

    testWidgets('offers nothing where there is no engine for the port', (
      tester,
    ) async {
      final container = build(supported: false);

      await open(tester, container, AppRoutes.proxy);

      expect(find.text(l10n.proxyUnsupported), findsOneWidget);
      expect(find.byType(AppChoiceTiles<ProxyMode>), findsNothing);
    });

    /// Chromium never sends a password to a SOCKS5 proxy.
    testWidgets('shows where to point a client once the port is open', (
      tester,
    ) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.loopback);
      container
          .read(proxySessionControllerProvider.notifier)
          .report(const ProxySession(listening: '127.0.0.1:1081'));

      await open(tester, container, AppRoutes.proxy);

      expect(find.text('socks5h://127.0.0.1:1081'), findsOneWidget);
      expect(find.text('http://127.0.0.1:1081'), findsOneWidget);
    });

    testWidgets('a mode chosen on the stage says how the port stands', (
      tester,
    ) async {
      final container = build();
      await open(tester, container, AppRoutes.proxy);
      expect(find.text(l10n.proxyModeOffMessage), findsOneWidget);
      expect(find.text('socks5h://127.0.0.1:1080'), findsNothing);

      await tester.tap(find.text(l10n.proxyModeLoopback));
      await tester.pumpAndSettle();

      expect(find.text(l10n.proxyNotRunning), findsOneWidget);
      expect(find.text('socks5h://127.0.0.1:1080'), findsOneWidget);

      container
          .read(proxySessionControllerProvider.notifier)
          .report(const ProxySession(listening: '127.0.0.1:1080'));
      await tester.pumpAndSettle();

      expect(find.text(l10n.proxyStatusOpen), findsOneWidget);

      await tester.tap(find.text(l10n.proxyModeOff));
      await tester.pumpAndSettle();

      expect(find.text(l10n.proxyStatusOpen), findsOneWidget);
      expect(find.text('socks5h://127.0.0.1:1080'), findsOneWidget);
      expect(
        find.text(l10n.proxyModePending(l10n.proxyModeOff)),
        findsOneWidget,
      );

      container
          .read(proxySessionControllerProvider.notifier)
          .report(ProxySession.none);
      await tester.pumpAndSettle();

      expect(find.text(l10n.proxyModeOffMessage), findsOneWidget);
      expect(find.text('socks5h://127.0.0.1:1080'), findsNothing);
      expect(find.text(l10n.proxyModePending(l10n.proxyModeOff)), findsNothing);
    });

    testWidgets('lays out the settings of the port only while the mode is on', (
      tester,
    ) async {
      final container = build();
      await open(tester, container, AppRoutes.proxy);
      expect(find.text(l10n.proxyAccessGroup), findsNothing);
      expect(find.text(l10n.proxySessionGroup), findsNothing);
      expect(find.text(l10n.proxyFormTitle), findsNothing);

      await tester.tap(find.text(l10n.proxyModeLoopback));
      await tester.pumpAndSettle();

      expect(find.text(l10n.proxyAccessGroup), findsOneWidget);
      expect(find.text(l10n.proxySessionGroup), findsOneWidget);
      expect(find.text(l10n.proxyFormTitle), findsOneWidget);
    });

    testWidgets('copies an address it is tapped on', (tester) async {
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
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.loopback);
      await open(tester, container, AppRoutes.proxy);

      await tester.tap(find.text('http://127.0.0.1:1080'));
      await tester.pump();

      expect(copied, ['http://127.0.0.1:1080']);
      expect(find.text(l10n.commonCopied), findsOneWidget);
    });

    testWidgets('the limits say the sharing price, kill switch and WebRTC', (
      tester,
    ) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.share);

      await open(tester, container, AppRoutes.proxy);
      await tester.tap(find.text(l10n.proxyLimitsTitle));
      await tester.pumpAndSettle();

      final limits = find.textContaining(l10n.proxyNoKillSwitch);
      expect(limits, findsOneWidget);
      final text = tester.widget<Text>(limits).data ?? '';
      expect(text, startsWith(l10n.proxyShareWarning));
      expect(text, contains(l10n.proxyWebRtcMessage));
    });

    testWidgets('refuses a port somebody else holds and keeps its own', (
      tester,
    ) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.loopback);
      final before = container.read(proxyProfileControllerProvider).value!.port;
      taken = {8080};

      await open(tester, container, AppRoutes.proxy);
      await tester.enterText(
        find.ancestor(
          of: find.text(l10n.proxyPort),
          matching: find.byType(AppTextField),
        ),
        '8080',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(find.text(l10n.proxyPortTaken(8080)), findsOneWidget);
      expect(
        container.read(proxyProfileControllerProvider).value!.port,
        before,
      );
    });

    group('a port picked in place of a taken one', () {
      Finder port() => find.ancestor(
        of: find.text(l10n.proxyPort),
        matching: find.byType(AppTextField),
      );

      Future<void> enter(WidgetTester tester) async {
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }

      Future<ProviderContainer> pick(WidgetTester tester) async {
        final container = build();
        await container.read(proxyProfileControllerProvider.future);
        await container
            .read(proxyProfileControllerProvider.notifier)
            .setMode(ProxyMode.loopback);
        taken = {8080};
        await open(tester, container, AppRoutes.proxy);
        expect(find.text(l10n.proxyPortPick), findsNothing);
        await tester.enterText(port(), '8080');
        await enter(tester);
        await tester.tap(find.text(l10n.proxyPortPick));
        await tester.pumpAndSettle();
        return container;
      }

      testWidgets('waits in the field to be confirmed', (tester) async {
        final container = await pick(tester);
        int stored() =>
            container.read(proxyProfileControllerProvider).value!.port;

        expect(find.text('49160'), findsOneWidget);
        expect(find.text(l10n.proxyPortTaken(8080)), findsNothing);
        expect(stored(), defaultProxyPort);

        await enter(tester);
        expect(stored(), 49160);
      });

      testWidgets('is checked again as any other', (tester) async {
        final container = await pick(tester);

        taken = {49160};
        await enter(tester);

        expect(find.text(l10n.proxyPortTaken(49160)), findsOneWidget);
        expect(
          container.read(proxyProfileControllerProvider).value!.port,
          defaultProxyPort,
        );
      });

      testWidgets('is not offered for a number that is no port', (
        tester,
      ) async {
        await pick(tester);

        await tester.enterText(port(), '70000');
        await enter(tester);

        expect(find.text(l10n.proxyPortInvalid), findsOneWidget);
        expect(find.text(l10n.proxyPortPick), findsNothing);
      });
    });

    testWidgets('names the program that holds the refused port', (
      tester,
    ) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.loopback);
      taken = {8080};
      channel.portHolders = {
        8080: const PortHolder(pid: 4120, name: 'nginx.exe'),
      };

      await open(tester, container, AppRoutes.proxy);
      await tester.enterText(
        find.ancestor(
          of: find.text(l10n.proxyPort),
          matching: find.byType(AppTextField),
        ),
        '8080',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(
        find.text(l10n.proxyPortTakenBy(8080, 'nginx.exe')),
        findsOneWidget,
      );
    });
  });

  group('the credentials', () {
    testWidgets('name the field a mode switched on still lacks', (
      tester,
    ) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      final controller = container.read(
        proxyProfileControllerProvider.notifier,
      );
      await controller.setMode(ProxyMode.loopback);
      await controller.setCredentials(user: 'someone', password: '');

      await open(tester, container, AppRoutes.proxy);

      expect(find.text(l10n.proxyCredentialRequired), findsOneWidget);
      expect(find.text(l10n.proxyIncomplete), findsOneWidget);
    });

    Finder field(String header) => find.ancestor(
      of: find.text(header),
      matching: find.byType(AppTextField),
    );

    testWidgets('warn of what a client cannot send, and are kept all the '
        'same', (tester) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.loopback);
      await open(tester, container, AppRoutes.proxy);

      // Two bytes a letter: 254 bytes, then 256.
      await tester.enterText(field(l10n.proxyPassword), 'ж' * 127);
      await tester.pump();
      expect(find.text(l10n.proxyCredentialTooLong), findsNothing);

      final long = 'ж' * 128;
      await tester.enterText(field(l10n.proxyPassword), long);
      await tester.pump();
      expect(find.text(l10n.proxyCredentialTooLong), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        container.read(proxyProfileControllerProvider).value!.password,
        long,
      );

      await tester.enterText(field(l10n.proxyPassword), 'a:b');
      await tester.enterText(field(l10n.proxyUser), 'a:b');
      await tester.pump();
      expect(find.text(l10n.proxyUserColon), findsOneWidget);
      expect(find.text(l10n.proxyCredentialTooLong), findsNothing);
    });

    testWidgets('a password half typed outlives another edit of the profile', (
      tester,
    ) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      final controller = container.read(
        proxyProfileControllerProvider.notifier,
      );
      await controller.setMode(ProxyMode.loopback);
      await open(tester, container, AppRoutes.proxy);

      await tester.enterText(field(l10n.proxyPassword), 'half');
      await controller.setRulesApply(apply: false);
      await tester.pumpAndSettle();
      String? typed() => tester
          .widget<AppTextField>(field(l10n.proxyPassword))
          .controller
          ?.text;
      expect(typed(), 'half');

      await controller.redrawPassword();
      await tester.pumpAndSettle();
      expect(
        typed(),
        container.read(proxyProfileControllerProvider).value!.password,
      );
    });
  });

  group('the limits of the two protocols', () {
    test('a SOCKS5 field takes 255 bytes, not letters', () {
      expect(fitsSocks5Credential('a' * 255), isTrue);
      expect(fitsSocks5Credential('a' * 256), isFalse);
      expect(fitsSocks5Credential('${'ж' * 127}a'), isTrue);
      expect(fitsSocks5Credential('ж' * 128), isFalse);
    });
  });

  group('a start refused over the port', () {
    Future<ProviderContainer> refused() async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.loopback);
      container
          .read(tunnelFailureControllerProvider.notifier)
          .report(
            const TunnelFailure(TunnelFailureReason.proxyPortUnavailable),
          );
      return container;
    }

    testWidgets('names the port on its field', (tester) async {
      final container = await refused();

      await open(tester, container, AppRoutes.proxy);

      expect(find.text(l10n.proxyPortTaken(defaultProxyPort)), findsOneWidget);
    });

    testWidgets('offers another port in place of the refused one', (
      tester,
    ) async {
      final container = await refused();
      await open(tester, container, AppRoutes.proxy);

      await tester.tap(find.text(l10n.proxyPortPick));
      await tester.pumpAndSettle();
      expect(find.text(l10n.proxyPortTaken(defaultProxyPort)), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(container.read(proxyProfileControllerProvider).value!.port, free);
    });

    testWidgets('names a holder that would not open by its process', (
      tester,
    ) async {
      final container = await refused();
      channel.portHolders = {
        defaultProxyPort: const PortHolder(pid: 912, name: ''),
      };

      await open(tester, container, AppRoutes.proxy);

      expect(
        find.text(l10n.proxyPortTakenByProcess(defaultProxyPort, 912)),
        findsOneWidget,
      );
    });

    testWidgets('says nothing of a port changed since', (tester) async {
      final container = await refused();
      await open(tester, container, AppRoutes.proxy);

      await tester.enterText(
        find.ancestor(
          of: find.text(l10n.proxyPort),
          matching: find.byType(AppTextField),
        ),
        '1081',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(container.read(proxyProfileControllerProvider).value!.port, 1081);
      expect(find.text(l10n.proxyPortTaken(1081)), findsNothing);
      expect(find.text(l10n.proxyPortTaken(defaultProxyPort)), findsNothing);
    });
  });

  group('the kill switch beside the mode', () {
    Future<ProviderContainer> underKillSwitch({bool proxyOn = false}) async {
      final container = build(desktop: true);
      await container.read(proxyProfileControllerProvider.future);
      await container.read(trafficPolicyControllerProvider.future);
      await container
          .read(trafficPolicyControllerProvider.notifier)
          .setKillSwitch(KillSwitchMode.strict);
      if (proxyOn) {
        await container
            .read(proxyProfileControllerProvider.notifier)
            .setMode(ProxyMode.loopback);
      }
      return container;
    }

    KillSwitchMode killSwitchOf(ProviderContainer container) =>
        container.read(activeTrafficPolicyProvider).killSwitch;

    ProxyMode modeOf(ProviderContainer container) =>
        container.read(proxyProfileControllerProvider).value!.mode;

    testWidgets('is asked about before the mode is switched on', (
      tester,
    ) async {
      final container = await underKillSwitch();
      await open(tester, container, AppRoutes.proxy);

      await tester.tap(find.text(l10n.proxyModeLoopback));
      await tester.pumpAndSettle();
      expect(find.text(l10n.proxyKillSwitchConflictTitle), findsOneWidget);
      await tester.tap(find.text(l10n.commonCancel));
      await tester.pumpAndSettle();

      expect(modeOf(container), ProxyMode.off);
      expect(killSwitchOf(container), KillSwitchMode.strict);
    });

    testWidgets('goes off, and the mode on, once that is chosen', (
      tester,
    ) async {
      final container = await underKillSwitch();
      await open(tester, container, AppRoutes.proxy);

      await tester.tap(find.text(l10n.proxyModeShare));
      await tester.pumpAndSettle();
      await tester.holdToConfirm(find.byType(AppHoldButton));
      await tester.pumpAndSettle();

      expect(modeOf(container), ProxyMode.share);
      expect(killSwitchOf(container), KillSwitchMode.off);
      expect(find.text(l10n.proxyKillSwitchConflict), findsNothing);
    });

    testWidgets('kept from before is said on the screen and resolved there', (
      tester,
    ) async {
      final container = await underKillSwitch(proxyOn: true);
      await open(tester, container, AppRoutes.proxy);
      expect(find.text(l10n.proxyKillSwitchConflict), findsOneWidget);

      await tester.tap(find.text(l10n.proxyKillSwitchTurnOff));
      await tester.pumpAndSettle();
      await tester.holdToConfirm(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.byType(AppHoldButton),
        ),
      );
      await tester.pumpAndSettle();

      expect(killSwitchOf(container), KillSwitchMode.off);
      expect(modeOf(container), ProxyMode.loopback);
      expect(find.text(l10n.proxyKillSwitchConflict), findsNothing);
    });

    testWidgets('is not said over a port already open', (tester) async {
      final container = await underKillSwitch(proxyOn: true);
      container
          .read(proxySessionControllerProvider.notifier)
          .report(const ProxySession(listening: '127.0.0.1:1080'));

      await open(tester, container, AppRoutes.proxy);

      expect(find.text(l10n.proxyKillSwitchConflict), findsNothing);
      expect(find.text('socks5h://127.0.0.1:1080'), findsWidgets);
    });
  });

  group('the running listener', () {
    Future<(ProviderContainer, ProxyProfile)> raised() async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.loopback);
      final profile = container.read(proxyProfileControllerProvider).value!;
      container.read(runningTunnelConfigProvider.notifier).started({
        ConfigKeys.proxy: encodeProxyProfile(profile),
      });
      container
          .read(proxySessionControllerProvider.notifier)
          .report(const ProxySession(listening: '127.0.0.1:1081'));
      return (container, profile);
    }

    test('keeps the password the port was raised with after an edit', () async {
      final (container, profile) = await raised();
      container.listen(ownFetchProxyProvider, (_, _) {});
      channel.emitStatus(ConnectionStatus.connected);
      await pumpEventQueue();
      // The status carries no port of its own here, the session says it after.
      container
          .read(proxySessionControllerProvider.notifier)
          .report(const ProxySession(listening: '127.0.0.1:1081'));

      await container
          .read(proxyProfileControllerProvider.notifier)
          .redrawPassword();

      expect(
        container.read(liveProxyProfileProvider)?.password,
        profile.password,
      );
      expect(container.read(ownFetchProxyProvider), (
        port: 1081,
        user: profile.user,
        password: profile.password,
      ));
    });

    test('a window that did not raise a session vouches for nothing', () async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.loopback);
      container
          .read(proxySessionControllerProvider.notifier)
          .report(const ProxySession(listening: '127.0.0.1:1081'));

      expect(container.read(liveProxyProfileProvider), isNull);
    });

    testWidgets('an edited profile says it waits for a reconnect', (
      tester,
    ) async {
      final (container, _) = await raised();
      await container
          .read(proxyProfileControllerProvider.notifier)
          .redrawPassword();

      await open(tester, container, AppRoutes.proxy);

      expect(find.text(l10n.proxyPendingReconnect), findsOneWidget);
      expect(find.text(l10n.proxyTelegram), findsOneWidget);
    });

    testWidgets('gives its user and password back to an edited profile', (
      tester,
    ) async {
      final (container, live) = await raised();
      final controller = container.read(
        proxyProfileControllerProvider.notifier,
      );
      await open(tester, container, AppRoutes.proxy);
      expect(find.text(l10n.proxyCredentialsReturn), findsNothing);

      await controller.setPort(1085);
      await controller.setCredentials(user: 'other', password: 'changed');
      await tester.pumpAndSettle();
      final button = find.text(l10n.proxyCredentialsReturn);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();

      final profile = container.read(proxyProfileControllerProvider).value!;
      expect((profile.user, profile.password), (live.user, live.password));
      expect(profile.port, 1085);
      for (final (header, text) in [
        (l10n.proxyUser, live.user),
        (l10n.proxyPassword, live.password),
      ]) {
        expect(
          tester
              .widget<AppTextField>(
                find.ancestor(
                  of: find.text(header),
                  matching: find.byType(AppTextField),
                ),
              )
              .controller
              ?.text,
          text,
        );
      }
      expect(button, findsNothing);
      expect(find.text(l10n.proxyPendingReconnect), findsOneWidget);
    });

    testWidgets('gives nothing back once its session is over', (tester) async {
      final (container, _) = await raised();
      await container
          .read(proxyProfileControllerProvider.notifier)
          .redrawPassword();
      await open(tester, container, AppRoutes.proxy);
      expect(find.text(l10n.proxyCredentialsReturn), findsOneWidget);

      container
          .read(proxySessionControllerProvider.notifier)
          .report(ProxySession.none);
      await tester.pumpAndSettle();

      expect(find.text(l10n.proxyCredentialsReturn), findsNothing);
    });

    testWidgets('a digest of another session takes the window\'s word back', (
      tester,
    ) async {
      final (container, _) = await raised();
      container
          .read(runningConfigDigestControllerProvider.notifier)
          .report('another');

      expect(container.read(liveProxyProfileProvider), isNull);
    });

    testWidgets('a shared port turned off warns until it closes', (
      tester,
    ) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      final controller = container.read(
        proxyProfileControllerProvider.notifier,
      );
      await controller.setMode(ProxyMode.share);
      container
          .read(proxySessionControllerProvider.notifier)
          .report(
            const ProxySession(
              listening: '0.0.0.0:1080',
              shared: true,
              reachable: '192.168.1.5',
            ),
          );
      await open(tester, container, AppRoutes.proxy);

      for (final (mode, title) in [
        (ProxyMode.off, l10n.proxyModeOff),
        (ProxyMode.loopback, l10n.proxyModeLoopback),
      ]) {
        await controller.setMode(mode);
        await tester.pumpAndSettle();

        expect(find.text('http://192.168.1.5:1080'), findsOneWidget);
        expect(find.text(l10n.proxyModePending(title)), findsOneWidget);
        final limits = find.text(l10n.proxyLimitsTitle);
        await tester.ensureVisible(limits);
        if (mode == ProxyMode.off) {
          await tester.tap(limits);
          await tester.pumpAndSettle();
        }
        expect(find.textContaining(l10n.proxyShareWarning), findsOneWidget);
      }
    });

    testWidgets('the Telegram code follows the network and goes with the '
        'port', (tester) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.share);
      container.read(runningTunnelConfigProvider.notifier).started({
        ConfigKeys.proxy: encodeProxyProfile(
          container.read(proxyProfileControllerProvider).value!,
        ),
      });
      final session = container.read(proxySessionControllerProvider.notifier);
      ProxySession on(String reachable) => ProxySession(
        listening: '0.0.0.0:1080',
        shared: true,
        reachable: reachable,
      );
      session.report(on('192.168.1.5'));
      await open(tester, container, AppRoutes.proxy);
      final row = find.text(l10n.proxyTelegram);
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.textContaining('server=192.168.1.5'), findsOneWidget);

      session.report(on('10.0.0.20'));
      await tester.pumpAndSettle();
      expect(find.textContaining('server=10.0.0.20'), findsOneWidget);
      expect(find.byType(QrCodesView), findsOneWidget);

      session.report(on(''));
      await tester.pumpAndSettle();
      expect(find.byType(QrCodesView), findsNothing);
      expect(find.text(l10n.proxyTelegramOpen), findsNothing);
      expect(find.textContaining('0.0.0.0'), findsNothing);

      session.report(ProxySession.none);
      await tester.pumpAndSettle();
      expect(find.byType(QrCodesView), findsNothing);
      expect(find.text(l10n.proxyNotRunning), findsWidgets);
    });

    testWidgets('a port of unknown credentials offers no link', (tester) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.loopback);
      container
          .read(proxySessionControllerProvider.notifier)
          .report(const ProxySession(listening: '127.0.0.1:1081'));

      await open(tester, container, AppRoutes.proxy);

      expect(find.text(l10n.proxyLiveUnknown), findsOneWidget);
      expect(find.text(l10n.proxyTelegram), findsNothing);
    });
  });

  group('the Telegram link', () {
    const profile = ProxyProfile(
      mode: ProxyMode.share,
      port: 1080,
      user: 'reader',
      password: 'p4ss',
    );

    test('is the SOCKS5 link Telegram reads, credentials included', () {
      expect(
        telegramProxyLink('192.168.1.5:1080', profile: profile).toString(),
        'tg://socks?server=192.168.1.5&port=1080&user=reader&pass=p4ss',
      );
      expect(
        telegramProxyLink(
          '192.168.1.5:1080',
          profile: profile,
          web: true,
        ).toString(),
        'https://t.me/socks?server=192.168.1.5&port=1080&user=reader&pass=p4ss',
      );
    });

    test('names an IPv6 address without its brackets', () {
      expect(
        telegramProxyLink(
          '[fe80::1]:1080',
          profile: profile,
        ).queryParameters['server'],
        'fe80::1',
      );
    });
  });

  group('the terminal command', () {
    const profile = ProxyProfile(
      mode: ProxyMode.share,
      port: 1080,
      user: 'reader',
      password: 'p4ss',
    );

    test('points a POSIX shell at the loopback port', () {
      expect(
        proxyShellCommand(profile, powerShell: false),
        "export http_proxy='http://reader:p4ss@127.0.0.1:1080' "
        "https_proxy='http://reader:p4ss@127.0.0.1:1080' "
        "all_proxy='socks5h://reader:p4ss@127.0.0.1:1080' "
        "no_proxy='localhost,127.0.0.1,::1'",
      );
    });

    test('points PowerShell at the loopback port', () {
      expect(
        proxyShellCommand(profile, powerShell: true),
        r"$env:HTTP_PROXY='http://reader:p4ss@127.0.0.1:1080'; "
        r"$env:HTTPS_PROXY='http://reader:p4ss@127.0.0.1:1080'; "
        r"$env:ALL_PROXY='socks5h://reader:p4ss@127.0.0.1:1080'; "
        r"$env:NO_PROXY='localhost,127.0.0.1,::1'",
      );
    });

    test('a quote or an at sign in the password cannot break out', () {
      final command = proxyShellCommand(
        profile.copyWith(password: "it's@me"),
        powerShell: false,
      );

      expect(command, contains('reader:it%27s%40me@127.0.0.1:1080'));
    });
  });

  group('the stage of the proxy screen', () {
    testWidgets('points a neighbour at the network chosen among the ones '
        'the machine stands on', (tester) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.share);
      container
          .read(proxySessionControllerProvider.notifier)
          .report(
            const ProxySession(
              listening: '0.0.0.0:1080',
              shared: true,
              reachable: '192.168.1.5',
              addresses: [
                ProxyAddress(
                  address: '192.168.1.5',
                  transport: NetworkTransport.wifi,
                ),
                ProxyAddress(
                  address: '10.0.0.20',
                  transport: NetworkTransport.ethernet,
                ),
              ],
            ),
          );

      await open(tester, container, AppRoutes.proxy);
      expect(find.text('http://192.168.1.5:1080'), findsOneWidget);

      await tester.tap(find.text(l10n.networkTransportWired));
      await tester.pumpAndSettle();

      expect(find.text('http://10.0.0.20:1080'), findsOneWidget);
      expect(find.text('socks5h://10.0.0.20:1080'), findsOneWidget);
      expect(find.text('http://192.168.1.5:1080'), findsNothing);
    });

    testWidgets('two networks alike are told apart without their addresses', (
      tester,
    ) async {
      channel.shareAddressesAnswer = const [
        ProxyAddress(address: '192.168.1.5', transport: NetworkTransport.wifi),
        ProxyAddress(address: '192.168.43.1', transport: NetworkTransport.wifi),
      ];
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.share);
      final privacy = container.read(privacyControllerProvider.notifier);
      await privacy.setEnabled(enabled: true);
      await privacy.setCategory(PrivacyCategory.addresses, hidden: true);
      await open(tester, container, AppRoutes.proxy);

      for (final running in [false, true]) {
        if (running) {
          container
              .read(proxySessionControllerProvider.notifier)
              .report(
                ProxySession(
                  listening: '0.0.0.0:1080',
                  shared: true,
                  reachable: '192.168.1.5',
                  addresses: channel.shareAddressesAnswer,
                ),
              );
          await tester.pumpAndSettle();
        }
        expect(find.textContaining('192.168.'), findsNothing);
        expect(find.bySemanticsLabel(RegExp(r'192\.168\.')), findsNothing);
        expect(find.text('${l10n.networkTransportWifi} 1'), findsOneWidget);
      }

      await tester.tap(find.text('${l10n.networkTransportWifi} 2'));
      await tester.pumpAndSettle();
      expect(container.read(proxyAddressProvider), '192.168.43.1:1080');
    });

    testWidgets('names a shared port before the start on the networks it would '
        'be heard on, and the choice holds once it opens', (tester) async {
      channel.shareAddressesAnswer = const [
        ProxyAddress(address: '192.168.1.5', transport: NetworkTransport.wifi),
        ProxyAddress(
          address: '10.0.0.20',
          transport: NetworkTransport.ethernet,
        ),
      ];
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.share);
      final port = container
          .read(proxyProfileControllerProvider)
          .requireValue
          .port;

      await open(tester, container, AppRoutes.proxy);
      expect(find.text('http://192.168.1.5:$port'), findsOneWidget);
      expect(find.textContaining('127.0.0.1'), findsNothing);

      await tester.tap(find.text(l10n.networkTransportWired));
      await tester.pumpAndSettle();
      expect(find.text('socks5h://10.0.0.20:$port'), findsOneWidget);

      container
          .read(proxySessionControllerProvider.notifier)
          .report(
            ProxySession(
              listening: '0.0.0.0:$port',
              shared: true,
              reachable: '192.168.1.5',
              addresses: channel.shareAddressesAnswer,
            ),
          );
      await tester.pumpAndSettle();

      expect(find.text('http://10.0.0.20:$port'), findsOneWidget);
    });

    group('the guests of the port', () {
      ProxySession sharing(List<ProxyGuest>? guests) => ProxySession(
        listening: '0.0.0.0:1080',
        shared: true,
        reachable: '192.168.1.5',
        guests: guests,
      );

      testWidgets('are asked in only where the port takes them', (
        tester,
      ) async {
        final container = build();
        final session = container.read(proxySessionControllerProvider.notifier);
        session.report(sharing(null));
        await open(tester, container, AppRoutes.proxy);
        expect(find.text(l10n.proxyGuestInvite), findsNothing);

        session.report(sharing(const []));
        await tester.pumpAndSettle();
        expect(find.text(l10n.proxyGuestInvite), findsOneWidget);

        session.report(const ProxySession(listening: '127.0.0.1:1080'));
        await tester.pumpAndSettle();
        expect(find.text(l10n.proxyGuestInvite), findsNothing);
      });

      testWidgets('get credentials of their own, shown in the sheet alone', (
        tester,
      ) async {
        final container = build();
        container
            .read(proxySessionControllerProvider.notifier)
            .report(sharing(const [ProxyGuest(id: '2')]));
        await open(tester, container, AppRoutes.proxy);

        await tester.tap(find.text(l10n.proxyGuestInvite));
        await tester.pumpAndSettle();
        await tester.tap(find.text(l10n.unitHoursShort(4)));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(AppButton, l10n.proxyGuestInvite));
        await tester.pumpAndSettle();

        final invited = channel.invitations.single;
        expect(invited.id, '3');
        expect(invited.term, ProxyGuestTerm.fourHours);
        expect(invited.localNetwork, isFalse);
        expect(invited.password, hasLength(20));
        expect(find.byType(QrCodesView), findsOneWidget);
        expect(find.text(invited.password), findsOneWidget);
        expect(
          find.text(
            'socks5h://${invited.user}:${invited.password}@192.168.1.5:1080',
          ),
          findsOneWidget,
        );

        await tester.tapAt(const Offset(10, 800));
        await tester.pumpAndSettle();
        expect(find.textContaining(invited.password), findsNothing);
      });

      testWidgets('see how long the code lasts, and never the code of an '
          'invitation that is over', (tester) async {
        final container = build();
        final session = container.read(proxySessionControllerProvider.notifier);
        session.report(sharing(const []));
        await open(tester, container, AppRoutes.proxy);
        await tester.tap(find.text(l10n.proxyGuestInvite));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(AppButton, l10n.proxyGuestInvite));
        await tester.pumpAndSettle();
        final sheet = find.ancestor(
          of: find.byType(QrCodesView),
          matching: find.byType(Column),
        );
        Finder inSheet(String text) =>
            find.descendant(of: sheet.first, matching: find.text(text));
        expect(inSheet(l10n.proxyGuestName('1')), findsOneWidget);
        expect(inSheet(l10n.proxyGuestChecking), findsOneWidget);

        session.report(sharing(const [ProxyGuest(id: '1')]));
        await tester.pumpAndSettle();
        expect(inSheet(l10n.proxyGuestTermSession), findsOneWidget);

        session.report(ProxySession.none);
        await tester.pumpAndSettle();
        expect(find.byType(QrCodesView), findsNothing);
        session.report(sharing(const [ProxyGuest(id: '1')]));
        await tester.pumpAndSettle();
        expect(
          find.byType(QrCodesView),
          findsOneWidget,
          reason: 'a session raised again gives its guests back',
        );

        session.report(sharing(const []));
        await tester.pumpAndSettle();
        expect(find.byType(QrCodesView), findsNothing);
        expect(find.text(l10n.proxyGuestOver), findsOneWidget);

        session.report(sharing(const [ProxyGuest(id: '1')]));
        await tester.pumpAndSettle();
        expect(find.byType(QrCodesView), findsNothing);
      });

      testWidgets(
        'that ran out while the device slept are gone on the return',
        (tester) async {
          final container = build();
          final session = container.read(
            proxySessionControllerProvider.notifier,
          );
          await open(tester, container, AppRoutes.proxy);
          session.report(
            sharing([
              ProxyGuest(
                id: '1',
                until: DateTime.now().add(const Duration(seconds: 2)),
              ),
            ]),
          );
          await tester.pumpAndSettle();
          expect(find.text(l10n.proxyGuestName('1')), findsOneWidget);

          // The clock of the wall goes on while the timers of the test stand.
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2100)),
          );
          await tester.pumpAndSettle();
          expect(find.text(l10n.proxyGuestName('1')), findsOneWidget);

          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            tester.binding.handleAppLifecycleStateChanged(state);
          }
          await tester.pumpAndSettle();
          expect(find.text(l10n.proxyGuestName('1')), findsNothing);
        },
      );

      testWidgets('are covered whole in the streamer mode', (tester) async {
        final container = build();
        container
            .read(proxySessionControllerProvider.notifier)
            .report(sharing(const []));
        await container
            .read(privacyControllerProvider.notifier)
            .setEnabled(enabled: true);
        await open(tester, container, AppRoutes.proxy);

        await tester.tap(find.text(l10n.proxyGuestInvite));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(AppButton, l10n.proxyGuestInvite));
        await tester.pumpAndSettle();

        final invited = channel.invitations.single;
        for (final secret in [invited.user, invited.password]) {
          expect(find.textContaining(secret), findsNothing);
          expect(find.bySemanticsLabel(RegExp(secret)), findsNothing);
        }
        expect(
          PrivateCover.showsChildOf(tester.element(find.byType(QrCodesView))),
          isFalse,
        );
      });

      testWidgets('say so when the port refuses', (tester) async {
        channel.refusesGuests = true;
        final container = build();
        container
            .read(proxySessionControllerProvider.notifier)
            .report(sharing(const []));
        await open(tester, container, AppRoutes.proxy);

        await tester.tap(find.text(l10n.proxyGuestInvite));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(AppButton, l10n.proxyGuestInvite));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text(l10n.proxyGuestRefused), findsOneWidget);
        expect(find.byType(QrCodesView), findsNothing);
        await tester.pumpAndSettle(const Duration(seconds: 1));
      });

      testWidgets('are listed with their terms and revoked one by one', (
        tester,
      ) async {
        final container = build();
        await channel.admitProxyGuest(
          const ProxyInvitation(
            id: '1',
            user: 'anna',
            password: 'guest',
            term: ProxyGuestTerm.untilDisconnected,
            localNetwork: true,
          ),
        );
        container
            .read(proxySessionControllerProvider.notifier)
            .report(
              sharing([
                const ProxyGuest(id: '1', localNetwork: true),
                ProxyGuest(
                  id: '2',
                  until: DateTime.now().subtract(const Duration(seconds: 1)),
                ),
              ]),
            );
        await open(tester, container, AppRoutes.proxy);

        expect(
          find.text('${l10n.proxyGuestTermSession} · ${l10n.proxyGuestLocal}'),
          findsOneWidget,
        );
        expect(find.text(l10n.proxyGuestName('2')), findsNothing);

        expect(
          find.bySemanticsLabel(
            RegExp('${l10n.clientsRevoke}, ${l10n.proxyGuestName('1')}'),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text(l10n.clientsRevoke));
        await tester.pumpAndSettle();
        expect(channel.invitations, isEmpty);
      });
    });

    testWidgets('a shared port before the start on no network says so instead '
        'of naming loopback', (tester) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.share);

      await open(tester, container, AppRoutes.proxy);

      expect(find.text(l10n.proxyNoLanAddress), findsOneWidget);
      expect(find.textContaining('127.0.0.1'), findsNothing);
    });

    testWidgets('counts the devices on a shared port the engine counts', (
      tester,
    ) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.share);
      container
          .read(proxySessionControllerProvider.notifier)
          .report(
            const ProxySession(
              listening: '0.0.0.0:1080',
              shared: true,
              reachable: '192.168.1.5',
              clients: 2,
            ),
          );

      await open(tester, container, AppRoutes.proxy);

      expect(find.text(l10n.proxyClients(2)), findsOneWidget);
    });
  });

  group('the local network on Android 17', () {
    Future<ProviderContainer> shared({required bool localNetwork}) async {
      final container = build(localNetwork: localNetwork);
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.share);
      final profile = container.read(proxyProfileControllerProvider).value!;
      container.read(runningTunnelConfigProvider.notifier).started({
        ConfigKeys.proxy: encodeProxyProfile(profile),
      });
      container
          .read(proxySessionControllerProvider.notifier)
          .report(
            const ProxySession(
              listening: '0.0.0.0:1080',
              shared: true,
              reachable: '192.168.1.5',
            ),
          );
      return container;
    }

    testWidgets('a shared port without the permission says why and offers '
        'no link for another device', (tester) async {
      await open(tester, await shared(localNetwork: false), AppRoutes.proxy);

      expect(find.text(l10n.localNetworkAccessTitle), findsOneWidget);
      expect(find.text(l10n.localNetworkAccessGrant), findsOneWidget);
      expect(find.text(l10n.proxyShareLocalNetworkDenied), findsOneWidget);
      expect(find.text(l10n.proxyStatusUnheard), findsOneWidget);
      expect(find.text(l10n.proxyTelegram), findsNothing);
    });

    testWidgets('a shared port with the permission is offered as before', (
      tester,
    ) async {
      await open(tester, await shared(localNetwork: true), AppRoutes.proxy);

      expect(find.text(l10n.localNetworkAccessTitle), findsNothing);
      expect(find.text(l10n.proxyShareLocalNetworkDenied), findsNothing);
      expect(find.text(l10n.proxyTelegram), findsOneWidget);
    });

    testWidgets('the loopback mode never asks for the local network', (
      tester,
    ) async {
      final container = build(localNetwork: false);
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.loopback);

      await open(tester, container, AppRoutes.proxy);

      expect(find.text(l10n.localNetworkAccessTitle), findsNothing);
    });
  });

  group('the kill switch screen', () {
    testWidgets('has no setting while the proxy mode is on', (tester) async {
      final container = build();
      await container.read(proxyProfileControllerProvider.future);
      await container
          .read(proxyProfileControllerProvider.notifier)
          .setMode(ProxyMode.loopback);

      await open(tester, container, AppRoutes.killSwitch);

      expect(find.text(l10n.killSwitchAbsentInProxy), findsOneWidget);
    });
  });
}

/// Writes in turn, as the real store does, each when its answer arrives.
final class _AnsweredStore implements SecureStore {
  _AnsweredStore(this._disk);

  final SecureStore _disk;
  final List<Completer<bool>> answers = [];
  Future<void> _turn = Future<void>.value();

  @override
  Future<Result<Map<String, Object?>>> load() => _disk.load();

  @override
  Future<Result<void>> save(Map<String, Object?> entries) {
    final answer = Completer<bool>();
    answers.add(answer);
    final result = _turn.then<Result<void>>(
      (_) async => await answer.future
          ? _disk.save(entries)
          : const Result<void>.failure(
              StorageFailure(StorageFailureReason.writeFailed),
            ),
    );
    _turn = result.then((_) {});
    return result;
  }

  @override
  Future<Result<Map<String, Object?>>> update(
    Map<String, Object?>? Function(Map<String, Object?> entries) change,
  ) => _disk.update(change);
}
