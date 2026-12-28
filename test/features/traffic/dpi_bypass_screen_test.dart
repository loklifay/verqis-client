import 'dart:async';
import 'dart:io';

import 'dart:convert';

import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/traffic/dpi_presets.dart';
import 'package:verqis_client/data/traffic/dpi_strategy_codec.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/server/local_session.dart';
import 'package:verqis_client/domain/settings/experimental_feature.dart';
import 'package:verqis_client/domain/traffic/dpi_service.dart';
import 'package:verqis_client/domain/traffic/dpi_strategy.dart';
import 'package:verqis_client/features/home/connection_fallback_providers.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/data/traffic/dpi_engine_plan.dart';
import 'package:verqis_client/data/traffic/dpi_engine.dart';
import 'package:verqis_client/features/traffic/dpi_auto_providers.dart';
import 'package:verqis_client/features/traffic/dpi_bypass_screen.dart';
import 'package:verqis_client/features/traffic/dpi_engine_card.dart';
import 'package:verqis_client/features/traffic/dpi_engine_providers.dart';
import 'package:verqis_client/features/traffic/dpi_names_screen.dart';
import 'package:verqis_client/features/traffic/dpi_preset_labels.dart';
import 'package:verqis_client/features/traffic/telegram_community_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/app_toast.dart';
import 'package:verqis_client/features/settings/settings_screen.dart';
import 'package:verqis_client/features/traffic/dpi_manual_screen.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_dialog.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_choice.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/shared/widgets/private_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/traffic/dpi_probe.dart';
import 'package:verqis_client/data/traffic/telegram_check.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/domain/traffic/telegram_endpoints.dart';
import 'package:verqis_client/domain/traffic/telegram_relay.dart';
import 'package:verqis_client/features/traffic/telegram_relay_providers.dart';
import 'package:verqis_client/data/traffic/dpi_probe_candidates.dart';
import 'package:verqis_client/features/traffic/dpi_probe_providers.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/fake_service.dart';
import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/traffic/fake_dpi_engine.dart';
import '../../shared/widgets/hold.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// A probe that answers with a fixed set of outcomes, so the screen can be
/// driven to a finished search without a device.
final class _FakeDpiProbe implements DpiProbe {
  _FakeDpiProbe(
    this.outcomes, {
    this.quic,
    this.quicAnswers = const {},
    this.held,
  });

  int begun = 0;

  final List<DpiProbeOutcome> outcomes;

  /// Every call waits for it, so a search can be caught running.
  final Future<void>? held;

  /// Null stands for an engine that cannot ask.
  final DpiQuicOutcome? quic;

  /// What one name is answered instead of [quic].
  final Map<String, Result<DpiQuicOutcome>> quicAnswers;

  @override
  List<DpiStrategy> get candidates => [
    for (final outcome in outcomes) outcome.strategy,
  ];

  @override
  int get concurrency => 1;

  @override
  Duration get budget => dpiProbeBudget;

  @override
  Future<Result<DpiProbeRun>> begin() async {
    begun++;
    return Result.success(DpiProbeRun(1, budget));
  }

  @override
  Future<Result<DpiProbeAnswer>> probe(
    DpiProbeRun run, {
    required String name,
    required List<DpiStrategy> candidates,
    required Duration timeout,
    required Duration budget,
    bool firstOnly = false,
  }) async {
    await held;
    return Result.success(
      DpiProbeAnswer([
        for (final outcome in outcomes)
          if (candidates.contains(outcome.strategy)) outcome,
      ]),
    );
  }

  @override
  Future<Result<DpiQuicOutcome>> probeQuic(
    DpiProbeRun run, {
    required String name,
    required Duration timeout,
  }) async =>
      quicAnswers[name] ??
      switch (quic) {
        final DpiQuicOutcome outcome => Result.success(outcome),
        null => const Result.failure(
          PlatformFailure(PlatformFailureReason.channelMissing),
        ),
      };

  @override
  Future<void> end(DpiProbeRun run) async {}
}

/// A disk that keeps switches but no text, where a strategy is stored.
final class _RefusingStrings extends InMemorySharedPreferencesAsync {
  _RefusingStrings() : super.empty();

  @override
  Future<bool> setString(
    String key,
    String value,
    SharedPreferencesOptions options,
  ) => throw PlatformException(code: 'disk-full');
}

void main() {
  late FakeTunnelChannel channel;
  late ProviderContainer container;
  late AppLocalizations l10n;

  setUpAll(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  late SharedPreferencesWithCache preferences;
  var communityAsked = 0;

  /// The Android screen unless [engine] stands for the Windows service.
  ProviderContainer containerFor({
    FakeDpiEngine? engine,
    DpiProbe? probe,
    TelegramCheck? telegramCheck,
    FakeService? service,
    bool routesNames = false,
  }) => ProviderContainer(
    overrides: [
      if (routesNames) nameRoutingProvider.overrideWithValue(true),
      sharedPreferencesProvider.overrideWithValue(preferences),
      ...TestService(channel: channel, service: service).overrides,
      ...TestStores().overrides,
      onDesktopHostProvider.overrideWithValue(engine != null),
      dpiEngineProvider.overrideWithValue(
        engine ?? const UnsupportedDpiEngine(),
      ),
      if (probe != null) dpiProbeChannelProvider.overrideWithValue(probe),
      if (telegramCheck != null)
        telegramCheckProvider.overrideWithValue(telegramCheck),
      telegramCommunityFetchProvider.overrideWithValue(() async {
        communityAsked++;
        return null;
      }),
    ],
  );

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    communityAsked = 0;
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = containerFor();
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  /// The bypass is off on a fresh device, so it is turned on first.
  Future<void> open(
    WidgetTester tester, {
    bool bypass = true,
    Size size = const Size(1200, 2400),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    if (bypass) {
      await container
          .read(dpiBypassEnabledControllerProvider.notifier)
          .set(enabled: true);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go(AppRoutes.dpiBypass);
    await tester.pumpAndSettle();
  }

  DpiStrategy strategy() => container.read(dpiStrategyControllerProvider);

  Future<void> choose(WidgetTester tester, String title) async {
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
  }

  /// The row under the sets offers the same word.
  Future<void> undoFromToast(WidgetTester tester) async {
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(
      find.descendant(
        of: find.byType(AppToast),
        matching: find.bySemanticsLabel(l10n.commonUndo),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder fieldNamed(String header) => find.byWidgetPredicate(
    (widget) => widget is AppTextField && widget.header == header,
  );

  /// The TLS group comes first, above the datagram one that names hops alike.
  Finder tlsField(String header) => fieldNamed(header).first;

  Finder documentField() => find.byWidgetPredicate(
    (widget) => widget is AppTextField && widget.maxLines != 1,
  );

  Future<void> ensure(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }

  /// Every single field and the document sit a screen deeper.
  Future<void> openManual(WidgetTester tester) async {
    await ensure(tester, find.text(l10n.dpiManualTitle));
    await choose(tester, l10n.dpiManualTitle);
  }

  TextEditingController fieldController(WidgetTester tester, Finder field) {
    final controller = tester.widget<AppTextField>(field).controller;
    if (controller == null) fail('the field carries no controller');
    return controller;
  }

  group('the switch above the whole feature', () {
    testWidgets('is off on a fresh device and leaves nothing under it', (
      tester,
    ) async {
      await open(tester, bypass: false);

      expect(find.text(l10n.dpiBypassEnabled), findsOneWidget);
      expect(
        find.byType(AppChoiceList<DpiStrategy>),
        findsNothing,
        reason: 'the sets belong to a bypass, and there is none',
      );
      expect(
        find.byType(AppStageWell),
        findsNothing,
        reason: 'the stage folds away what a bypass that is off would do',
      );
      expect(find.text(l10n.dpiBypassEverything), findsNothing);
    });

    testWidgets('brings the rest of the screen back', (tester) async {
      await open(tester, bypass: false);

      await tester.tap(find.text(l10n.dpiBypassEnabled));
      await tester.pumpAndSettle();

      expect(container.read(dpiBypassEnabledControllerProvider), isTrue);
      expect(find.byType(AppChoiceList<DpiStrategy>), findsOneWidget);
      expect(find.byType(AppStageWell), findsNWidgets(3));
      expect(find.text(l10n.dpiEchNote), findsOneWidget);
      expect(find.text(l10n.dpiPresetsNote), findsOneWidget);
    });
  });

  group('the ready sets', () {
    testWidgets('one of them writes the strategy and fills the fields', (
      tester,
    ) async {
      await open(tester);

      await choose(tester, l10n.dpiPresetName);

      expect(strategy(), DpiPreset.name.strategy);

      await openManual(tester);
      expect(
        fieldController(tester, tlsField(l10n.dpiFieldSplit)).text,
        'midsld',
        reason: 'the fields show the set that was chosen, not the one before',
      );
    });

    testWidgets('one chosen without a session is said to wait for it', (
      tester,
    ) async {
      await open(tester);

      await tester.tap(find.text(l10n.dpiPresetName));
      // Two pumps at most: settling would run the clock past the toast.
      await tester.pump();
      await tester.pump();

      expect(find.text(l10n.dpiStrategySaved), findsOneWidget);
      expect(find.text(l10n.commonAppliesAfterReconnect), findsOneWidget);
    });

    testWidgets('the one before stays a tap away until it is put back', (
      tester,
    ) async {
      await open(tester);
      await choose(tester, l10n.dpiPresetName);
      await choose(tester, l10n.dpiPresetDisorder);

      final row = find.widgetWithText(AppListTile, l10n.dpiStrategyPrevious);
      expect(
        find.descendant(of: row, matching: find.text(l10n.dpiPresetName)),
        findsOneWidget,
      );
      await ensure(tester, row);
      await tester.tap(
        find.descendant(of: row, matching: find.text(l10n.commonUndo)),
      );
      await tester.pumpAndSettle();

      expect(strategy(), DpiPreset.name.strategy);
      expect(find.text(l10n.dpiStrategyPrevious), findsNothing);
    });

    testWidgets('the toast of a choice takes it back', (tester) async {
      await open(tester);

      await tester.tap(find.text(l10n.dpiPresetName));
      // Two pumps at most: settling would run the clock past the toast.
      await tester.pump();
      await tester.pump();
      await undoFromToast(tester);

      expect(strategy(), DpiStrategy.none);
      expect(find.text(l10n.dpiStrategyPrevious), findsNothing);
    });

    testWidgets('an edit by hand takes the way back along', (tester) async {
      await open(tester);
      await choose(tester, l10n.dpiPresetName);
      await openManual(tester);

      await tester.enterText(tlsField(l10n.dpiFieldSplit), 'sld');
      await tester.pumpAndSettle();
      container.read(routerProvider).go(AppRoutes.dpiBypass);
      await tester.pumpAndSettle();

      expect(strategy().tls.split, ['sld']);
      expect(find.text(l10n.dpiStrategyPrevious), findsNothing);
    });

    testWidgets('a field edited by hand leaves the ready ones behind', (
      tester,
    ) async {
      await open(tester);
      await choose(tester, l10n.dpiPresetName);
      await openManual(tester);

      await tester.enterText(tlsField(l10n.dpiFieldSplit), 'sld, -1');
      await tester.pumpAndSettle();

      expect(strategy().tls.split, ['sld', '-1']);

      container.read(routerProvider).go(AppRoutes.dpiBypass);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AppChoiceList<DpiStrategy>),
          matching: find.text(l10n.dpiPresetCustom),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AppStage),
          matching: find.text(dpiStrategyLabel(strategy(), l10n)),
        ),
        findsOneWidget,
        reason: 'the stage says what the set does, not only that it is custom',
      );
    });

    testWidgets('the one the last search ranked first says so', (tester) async {
      await container.read(dpiClimbOrderControllerProvider.notifier).set([
        DpiPreset.fake.strategy,
      ]);
      await open(tester);

      expect(
        find.text(l10n.dpiPresetRanked(1, l10n.dpiPresetFakesCaption)),
        findsOneWidget,
      );
    });

    group('the stage of a live session', () {
      Map<String, Object?> sessionOver(
        VpnProtocol protocol, {
        bool bypassing = false,
      }) => {
        ConfigKeys.protocol: protocol.wireName,
        if (protocol == VpnProtocol.xray)
          protocol.configDataKey: {
            ConfigKeys.config: jsonEncode({
              'outbounds': [
                {'tag': 'proxy'},
                if (bypassing) {'tag': 'direct-dpi'},
              ],
            }),
          }
        else if (bypassing)
          DpiKeys.bypass: const <String, Object?>{},
      };

      /// A null [config] is a session raised by the console.
      Future<void> live(
        WidgetTester tester,
        VpnProtocol? protocol,
        Map<String, Object?>? config,
      ) async {
        if (config != null) {
          container.read(runningTunnelConfigProvider.notifier).started(config);
        }
        channel.emitStatus(
          ConnectionStatus.connected,
          session: RunningSession(serverId: 'a', protocol: protocol),
        );
        await tester.pump();
        await tester.pump();
      }

      Future<void> end(WidgetTester tester) async {
        channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pumpAndSettle();
      }

      for (final (name, protocol, bypassing, said) in [
        (
          'AmneziaWG with nothing to bypass',
          VpnProtocol.awg,
          false,
          () => l10n.dpiStageIdle,
        ),
        (
          'AmneziaWG with a rule for it',
          VpnProtocol.awg,
          true,
          () => l10n.dpiStageWorking,
        ),
        (
          'XRay with no rule for it',
          VpnProtocol.xray,
          false,
          () => l10n.dpiStageNotHere,
        ),
        (
          'XRay with a rule for it',
          VpnProtocol.xray,
          true,
          () => l10n.dpiStageWorkingBy('XRay'),
        ),
      ]) {
        testWidgets('is told from its config: $name', (tester) async {
          await open(tester);
          await live(
            tester,
            protocol,
            sessionOver(protocol, bypassing: bypassing),
          );

          expect(find.text(said()), findsOneWidget);

          await end(tester);
        });
      }

      testWidgets('is not moved by an edit, nor by the switch off', (
        tester,
      ) async {
        await open(tester);
        await live(
          tester,
          VpnProtocol.awg,
          sessionOver(VpnProtocol.awg, bypassing: true),
        );

        await container
            .read(dpiStrategyControllerProvider.notifier)
            .set(DpiStrategy.none);
        await tester.pump();
        expect(find.text(l10n.dpiStageWorking), findsOneWidget);

        await container
            .read(dpiBypassEnabledControllerProvider.notifier)
            .set(enabled: false);
        await tester.pump();
        expect(find.text(l10n.dpiStageStillWorks), findsOneWidget);

        await end(tester);
        expect(find.text(l10n.dpiStageStillWorks), findsNothing);
      });

      testWidgets('raised by the console is said to be unknown', (
        tester,
      ) async {
        await open(tester);
        await live(tester, VpnProtocol.awg, null);

        expect(find.text(l10n.dpiStageUnknown), findsOneWidget);

        await end(tester);
      });

      testWidgets('on a computer is the core\'s own without the component', (
        tester,
      ) async {
        container.dispose();
        container = containerFor(engine: FakeDpiEngine());
        await open(tester);
        expect(find.text(l10n.dpiStageNeedsEngine), findsOneWidget);

        await live(
          tester,
          VpnProtocol.xray,
          sessionOver(VpnProtocol.xray, bypassing: true),
        );
        expect(find.text(l10n.dpiStageWorkingBy('XRay')), findsOneWidget);
        expect(find.text(l10n.dpiStageNeedsEngine), findsNothing);

        container
            .read(dpiEngineStateControllerProvider.notifier)
            .report(DpiEngineState.running);
        await tester.pump();
        expect(find.text(l10n.dpiStageWorkingBy('zapret2')), findsOneWidget);

        await end(tester);
      });
    });

    testWidgets('the stage names the chosen one', (tester) async {
      await open(tester);
      await choose(tester, l10n.dpiPresetRecords);

      expect(
        find.descendant(
          of: find.byType(AppStage),
          matching: find.text(l10n.dpiPresetRecords),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the stage draws what the chosen one does to the name', (
      tester,
    ) async {
      await open(tester);
      Finder onStage(String text) =>
          find.descendant(of: find.byType(AppStage), matching: find.text(text));

      expect(onStage('example.com'), findsOneWidget);

      await choose(tester, l10n.dpiPresetName);
      expect(onStage('exa'), findsOneWidget);
      expect(onStage('mple.com'), findsOneWidget);

      await choose(tester, l10n.dpiPresetFake);
      await choose(tester, l10n.experimentalConfirm);
      expect(onStage(domesticFakeName), findsOneWidget);
      expect(onStage('example.com'), findsOneWidget);
    });

    testWidgets('the picture on the stage leads to the sets', (tester) async {
      await open(tester, size: const Size(400, 1200));
      final list = find.byType(AppChoiceList<DpiStrategy>);
      final before = tester.getTopLeft(list).dy;

      await tester.tap(find.byType(AppStageWell).first);
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(list).dy, lessThan(before));
    });
  });

  group('the picture of a ready set', () {
    test('keeps a cut by records in one packet', () {
      expect(namePiecesOf(DpiPreset.records.strategy.tls), const [
        NamePiece('exa', marked: true),
        NamePiece('mple.com', joined: true),
      ]);
    });

    test('lets the late piece come last', () {
      expect(namePiecesOf(DpiPreset.disorder.strategy.tls), const [
        NamePiece('mple.com'),
        NamePiece('exa', marked: true),
      ]);
    });

    test('sends a decoy under its own name ahead of the real one', () {
      expect(namePiecesOf(DpiPreset.everything.strategy.tls), const [
        NamePiece(whitelistedFakeName, marked: true),
        NamePiece('example.com'),
      ]);
    });

    test('singles nothing out of a set edited by hand', () {
      expect(namePiecesOf(DpiPreset.name.strategy.tls, marked: false), const [
        NamePiece('exa'),
        NamePiece('mple.com'),
      ]);
    });
  });

  group('the decoy', () {
    testWidgets('says a position is needed when none is named', (tester) async {
      await open(tester);
      await choose(tester, l10n.dpiPresetName);
      await openManual(tester);

      await tester.enterText(tlsField(l10n.dpiFieldSplit), '');
      await tester.pumpAndSettle();
      expect(find.text(l10n.dpiFakeNeedsSplit), findsNothing);

      await ensure(tester, find.text(l10n.dpiFieldStreamFake).first);
      await tester.tap(find.text(l10n.dpiFieldStreamFake).first);
      await tester.pumpAndSettle();
      await choose(tester, l10n.experimentalConfirm);

      expect(strategy().tls.fake, isTrue);
      expect(find.text(l10n.dpiFakeNeedsSplit), findsOneWidget);
    });

    testWidgets('is given a hop limit of its own', (tester) async {
      await open(tester);
      await choose(tester, l10n.dpiPresetFake);
      await choose(tester, l10n.experimentalConfirm);

      expect(strategy(), DpiPreset.fake.strategy);

      await openManual(tester);
      final hops = tester.widget<AppTextField>(tlsField(l10n.dpiFieldFakeHops));
      expect(hops.controller?.text, isEmpty);
      expect(hops.hint, l10n.dpiFieldHopsAuto);
      expect(hops.helper, l10n.dpiFieldHopsAutoAndroid);
    });

    testWidgets('asks its price, and declining changes nothing', (
      tester,
    ) async {
      await open(tester);
      await choose(tester, l10n.dpiPresetName);
      await choose(tester, l10n.dpiPresetFake);

      expect(find.text(l10n.experimentalDpiFakeMessage), findsOneWidget);
      await choose(tester, l10n.commonCancel);

      expect(strategy(), DpiPreset.name.strategy);
      expect(container.read(experimentalAcceptanceControllerProvider), isEmpty);
    });

    testWidgets('asks its price once', (tester) async {
      await open(tester);
      await choose(tester, l10n.dpiPresetFake);
      await choose(tester, l10n.experimentalConfirm);
      await choose(tester, l10n.dpiPresetName);
      await tester.tap(
        find.descendant(
          of: find.byType(AppChoiceList<DpiStrategy>),
          matching: find.text(l10n.dpiPresetFake),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(l10n.experimentalDpiFakeMessage), findsNothing);
      expect(strategy(), DpiPreset.fake.strategy);
    });
  });

  testWidgets('the largest segment says what it costs', (tester) async {
    await open(tester);
    await openManual(tester);
    await ensure(tester, find.text(l10n.dpiFieldMaxSegmentHint));
    await tester.tap(find.text(l10n.dpiFieldMaxSegmentHint));
    await tester.pumpAndSettle();

    expect(find.text(l10n.dpiFieldMaxSegmentHelper), findsOneWidget);
  });

  testWidgets('a datagram fake can wait for a QUIC Initial', (tester) async {
    await open(tester);
    await openManual(tester);
    await ensure(tester, find.text(l10n.dpiFieldFake));
    await tester.tap(find.text(l10n.dpiFieldFake));
    await tester.pumpAndSettle();

    await ensure(tester, find.text(l10n.dpiFakeOnQuic));
    await tester.tap(find.text(l10n.dpiFakeOnQuic));
    await tester.pumpAndSettle();

    expect(strategy().datagram?.on, DpiFake.quicDatagram);
  });

  testWidgets('a position the router would refuse is named and not stored', (
    tester,
  ) async {
    await open(tester);
    await choose(tester, l10n.dpiPresetName);
    await openManual(tester);

    await tester.enterText(tlsField(l10n.dpiFieldSplit), 'midsld, tld');
    await tester.pumpAndSettle();

    expect(find.text(l10n.dpiPositionInvalid('tld')), findsOneWidget);
    expect(strategy(), DpiPreset.name.strategy);
  });

  group('the document', () {
    testWidgets('applies, and the fields follow it', (tester) async {
      await open(tester);
      await openManual(tester);

      await tester.enterText(
        documentField(),
        jsonEncode({
          'tls': {
            'split': ['host+1'],
            'disorder': true,
            'hops': 3,
          },
        }),
      );
      await ensure(tester, find.text(l10n.dpiExpertApply));
      await tester.tap(find.text(l10n.dpiExpertApply));
      await tester.pumpAndSettle();

      expect(
        strategy().tls,
        const DpiStream(split: ['host+1'], disorder: true, hops: 3),
      );

      expect(
        fieldController(tester, tlsField(l10n.dpiFieldSplit)).text,
        'host+1',
      );
      expect(fieldController(tester, tlsField(l10n.dpiFieldHops)).text, '3');
    });

    testWidgets('taken back from the toast, the fields follow it', (
      tester,
    ) async {
      await open(tester);
      await openManual(tester);
      await ensure(tester, documentField());
      await tester.enterText(
        documentField(),
        jsonEncode(encodeDpiStrategy(DpiPreset.name.strategy)),
      );
      await ensure(tester, find.text(l10n.dpiExpertApply));
      await tester.tap(find.text(l10n.dpiExpertApply));
      await tester.pump();
      await tester.pump();
      await undoFromToast(tester);

      expect(strategy(), DpiStrategy.none);
      expect(fieldController(tester, documentField()).text, isEmpty);
    });

    testWidgets('applied without a session is said to wait for it', (
      tester,
    ) async {
      await open(tester);
      await openManual(tester);

      await tester.enterText(
        documentField(),
        jsonEncode({
          'tls': {
            'split': ['host+1'],
          },
        }),
      );
      await ensure(tester, find.text(l10n.dpiExpertApply));
      await tester.tap(find.text(l10n.dpiExpertApply));
      await tester.pump();
      await tester.pump();

      expect(find.text(l10n.dpiStrategySaved), findsOneWidget);
    });

    testWidgets('one that cannot be read changes nothing', (tester) async {
      await open(tester);
      await choose(tester, l10n.dpiPresetName);
      await openManual(tester);

      await tester.enterText(documentField(), '{"tls": ');
      await ensure(tester, find.text(l10n.dpiExpertApply));
      await tester.tap(find.text(l10n.dpiExpertApply));
      await tester.pumpAndSettle();

      expect(find.text(l10n.dpiExpertInvalid), findsOneWidget);
      expect(strategy(), DpiPreset.name.strategy);
    });

    testWidgets('one half typed outlives the fields and asks before it '
        'replaces them', (tester) async {
      await open(tester);
      await openManual(tester);

      await tester.enterText(documentField(), '{"tls": ');
      await ensure(tester, tlsField(l10n.dpiFieldSplit));
      await tester.enterText(tlsField(l10n.dpiFieldSplit), '1');
      await tester.pumpAndSettle();
      expect(strategy().tls.split, ['1']);
      expect(fieldController(tester, documentField()).text, '{"tls": ');
      expect(find.text(l10n.dpiExpertDraftStale), findsOneWidget);

      final text = jsonEncode(encodeDpiStrategy(DpiPreset.name.strategy));
      await tester.enterText(documentField(), text);
      await ensure(tester, find.text(l10n.dpiExpertApply));
      await tester.tap(find.text(l10n.dpiExpertApply));
      await tester.pumpAndSettle();
      expect(find.text(l10n.dpiExpertReplaceTitle), findsOneWidget);
      await tester.tap(find.widgetWithText(AppButton, l10n.commonCancel).last);
      await tester.pumpAndSettle();
      expect(strategy().tls.split, ['1']);
      expect(fieldController(tester, documentField()).text, text);

      await tester.tap(find.text(l10n.dpiExpertApply));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(AppButton, l10n.dpiExpertApply).last,
      );
      await tester.pumpAndSettle();
      expect(strategy(), DpiPreset.name.strategy);
      expect(find.text(l10n.dpiExpertDraftStale), findsNothing);
    });

    testWidgets('one not applied is asked about on the way out alone', (
      tester,
    ) async {
      await open(tester);
      await openManual(tester);
      await tester.enterText(documentField(), '{"tls": ');
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(l10n.dpiExpertLeaveMessage), findsOneWidget);
      await tester.tap(find.widgetWithText(AppButton, l10n.commonCancel).last);
      await tester.pumpAndSettle();
      expect(fieldController(tester, documentField()).text, '{"tls": ');

      await ensure(tester, find.widgetWithText(AppButton, l10n.commonCancel));
      await tester.tap(find.widgetWithText(AppButton, l10n.commonCancel));
      await tester.pumpAndSettle();
      expect(fieldController(tester, documentField()).text, isEmpty);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(l10n.dpiExpertLeaveMessage), findsNothing);
      expect(find.byType(DpiManualScreen), findsNothing);
    });

    testWidgets('one not applied is asked about before a neighbour of the '
        'list beside it opens', (tester) async {
      await open(tester, size: const Size(1600, 2400));
      await openManual(tester);
      String location() => container.read(routerProvider).state.uri.path;
      final manual = location();
      final neighbour = find.descendant(
        of: find.byWidgetPredicate(
          (widget) => widget is SettingsScreen && widget.list,
        ),
        matching: find.text(l10n.screenKillSwitch),
      );
      Future<void> openNeighbour() async {
        await ensure(tester, neighbour);
        await tester.tap(neighbour);
        await tester.pumpAndSettle();
      }

      await tester.enterText(documentField(), '{"tls": ');
      await tester.pumpAndSettle();
      await openNeighbour();
      expect(find.text(l10n.dpiExpertLeaveMessage), findsOneWidget);
      await tester.tap(find.widgetWithText(AppButton, l10n.commonCancel).last);
      await tester.pumpAndSettle();
      expect(location(), manual);
      expect(fieldController(tester, documentField()).text, '{"tls": ');

      await openNeighbour();
      await tester.holdToConfirm(
        find.widgetWithText(AppHoldButton, l10n.commonReset),
      );
      await tester.pumpAndSettle();
      expect(location(), isNot(manual));
      expect(find.byType(DpiManualScreen), findsNothing);

      container.read(routerProvider).go(AppRoutes.dpiManual);
      await tester.pumpAndSettle();
      expect(fieldController(tester, documentField()).text, isEmpty);
      await openNeighbour();
      expect(find.text(l10n.dpiExpertLeaveMessage), findsNothing);
      expect(location(), isNot(manual));
    });

    testWidgets('one carrying an impossible position is refused by it', (
      tester,
    ) async {
      await open(tester);
      await openManual(tester);

      await tester.enterText(
        documentField(),
        jsonEncode({
          'tls': {
            'split': ['midsld', 'tld+1'],
          },
        }),
      );
      await ensure(tester, find.text(l10n.dpiExpertApply));
      await tester.tap(find.text(l10n.dpiExpertApply));
      await tester.pumpAndSettle();

      expect(find.text(l10n.dpiPositionInvalid('tld+1')), findsOneWidget);
      expect(strategy(), DpiStrategy.none);
    });

    testWidgets('an empty one turns the bypass off', (tester) async {
      await open(tester);
      await choose(tester, l10n.dpiPresetName);
      await openManual(tester);

      await tester.enterText(documentField(), '   ');
      await ensure(tester, find.text(l10n.dpiExpertApply));
      await tester.tap(find.text(l10n.dpiExpertApply));
      await tester.pumpAndSettle();

      expect(strategy(), DpiStrategy.none);
    });
  });

  testWidgets('the bypass of everything is a switch of its own', (
    tester,
  ) async {
    await open(tester);

    expect(container.read(dpiBypassEverythingControllerProvider), isFalse);

    await tester.tap(find.text(l10n.dpiBypassEverything));
    await tester.pumpAndSettle();

    expect(container.read(dpiBypassEverythingControllerProvider), isTrue);
    expect(
      strategy(),
      DpiStrategy.none,
      reason: 'what is written and what it is written on are two settings',
    );
  });

  testWidgets('a service is a switch that turns its names on', (tester) async {
    await open(tester);

    expect(container.read(dpiServicesControllerProvider), isEmpty);
    expect(find.text(l10n.dpiFactServices(0)), findsOneWidget);

    await ensure(tester, find.text(l10n.dpiServiceYoutube));
    await choose(tester, l10n.dpiServiceYoutube);
    await choose(tester, l10n.experimentalConfirm);

    expect(
      container.read(dpiServicesControllerProvider),
      contains(DpiService.youtube),
    );
    expect(
      container.read(experimentalAcceptanceControllerProvider),
      contains(ExperimentalFeature.dpiFakeStream),
    );
    expect(find.textContaining(l10n.dpiAutoStrategySkipsFake), findsNothing);
    expect(strategy(), DpiStrategy.none);
    expect(
      tester
          .widget<AppToggleTile>(
            find.widgetWithText(AppToggleTile, l10n.dpiServiceYoutube),
          )
          .value,
      isTrue,
    );
    expect(
      find.text(l10n.dpiFactServices(1)),
      findsOneWidget,
      reason: 'the stage counts what was turned on',
    );
  });

  testWidgets('a service asks the price of its fake, and a refusal turns it on '
      'without', (tester) async {
    await open(tester);

    await ensure(tester, find.text(l10n.dpiServiceYoutube));
    await choose(tester, l10n.dpiServiceYoutube);
    expect(find.text(l10n.experimentalDpiFakeMessage), findsOneWidget);
    await choose(tester, l10n.commonCancel);

    expect(
      container.read(dpiServicesControllerProvider),
      contains(DpiService.youtube),
    );
    expect(container.read(experimentalAcceptanceControllerProvider), isEmpty);
    expect(find.textContaining(l10n.dpiAutoStrategySkipsFake), findsOneWidget);

    await choose(tester, l10n.dpiServiceYoutube);

    expect(find.text(l10n.experimentalDpiFakeMessage), findsNothing);
    expect(find.textContaining(l10n.dpiAutoStrategySkipsFake), findsNothing);
    expect(container.read(dpiServicesControllerProvider), isEmpty);
  });

  testWidgets('the telegram relay is a switch beside the services', (
    tester,
  ) async {
    await open(tester);

    expect(container.read(dpiTelegramRelayControllerProvider), isFalse);

    await ensure(tester, find.text(l10n.dpiServiceTelegram));
    await tester.tap(find.text(l10n.dpiServiceTelegram));
    await tester.pumpAndSettle();

    expect(container.read(dpiTelegramRelayControllerProvider), isTrue);
  });

  testWidgets('a relay that is on takes a Worker and the shared list', (
    tester,
  ) async {
    await container
        .read(dpiTelegramRelayControllerProvider.notifier)
        .set(enabled: true);
    await open(tester);

    final workers = find.widgetWithText(AppTextField, l10n.dpiTelegramWorkers);
    await ensure(tester, workers);
    await tester.enterText(
      find.descendant(of: workers, matching: find.byType(EditableText)),
      'relay.someone.workers.dev, second.workers.dev',
    );
    await tester.pumpAndSettle();

    expect(container.read(dpiTelegramWorkersControllerProvider), [
      'relay.someone.workers.dev',
      'second.workers.dev',
    ]);

    await ensure(tester, find.text(l10n.dpiTelegramCommunity));
    await tester.tap(find.text(l10n.dpiTelegramCommunity));
    await tester.pumpAndSettle();

    expect(container.read(dpiTelegramCommunityControllerProvider), isTrue);
    expect(communityAsked, 1);
  });

  testWidgets('a check of the relay says which datacenters answered', (
    tester,
  ) async {
    container.dispose();
    container = containerFor(
      telegramCheck: const _AnsweringTelegramCheck(
        TelegramCheckOutcome([
          TelegramReach.reached(
            datacenter: 2,
            endpoint: 'kws2.web.telegram.org',
            kind: TelegramEndpointKind.direct,
            elapsed: Duration(milliseconds: 40),
          ),
          TelegramReach.failed(
            datacenter: 4,
            failure: TelegramReachFailure.silent,
          ),
          TelegramReach.failed(
            datacenter: 5,
            failure: TelegramReachFailure.unfinished,
          ),
        ]),
      ),
    );
    await container
        .read(dpiTelegramRelayControllerProvider.notifier)
        .set(enabled: true);
    await open(tester);

    await ensure(tester, find.text(l10n.dpiTelegramCheck));
    await tester.tap(find.text(l10n.dpiTelegramCheck));
    await tester.pumpAndSettle();

    expect(
      find.text(l10n.dpiTelegramCheckReached(2, l10n.dpiTelegramViaDirect, 40)),
      findsOneWidget,
    );
    expect(find.text(l10n.dpiTelegramCheckSilent(4)), findsOneWidget);
    expect(find.text(l10n.dpiTelegramCheckUnfinished(5)), findsOneWidget);
  });

  group('turning the bypass off with the serverless session selected', () {
    testWidgets(
      'does not warn while the session is down, and drops the choice',
      (tester) async {
        await open(tester);
        await container
            .read(serversControllerProvider.notifier)
            .activate(localSessionId);
        await tester.pumpAndSettle();
        expect(container.read(localSessionActiveProvider), isTrue);

        await tester.tap(find.text(l10n.dpiBypassEnabled));
        await tester.pumpAndSettle();

        expect(
          find.text(l10n.dpiBypassOffTitle),
          findsNothing,
          reason: 'nothing is running, so there is nothing to warn about',
        );
        expect(container.read(dpiBypassEnabledControllerProvider), isFalse);
        expect(
          container.read(localSessionActiveProvider),
          isFalse,
          reason: 'the vanished session can no longer be the active choice',
        );
      },
    );

    testWidgets(
      'warns while the session is live, and declining changes nothing',
      (tester) async {
        await open(tester);
        await container
            .read(serversControllerProvider.notifier)
            .activate(localSessionId);
        channel.emitStatus(ConnectionStatus.connected);
        await tester.pumpAndSettle();

        await tester.tap(find.text(l10n.dpiBypassEnabled));
        await tester.pumpAndSettle();

        expect(find.text(l10n.dpiBypassOffTitle), findsOneWidget);

        // Declining leaves the live session running.
        await tester.tap(find.text(l10n.commonCancel));
        await tester.pumpAndSettle();

        expect(container.read(dpiBypassEnabledControllerProvider), isTrue);
        expect(container.read(localSessionActiveProvider), isTrue);

        // Stop the session so its duration timer does not outlive the test.
        channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pumpAndSettle();
      },
    );
  });

  group('the list the session learns', () {
    testWidgets('is on by default and can be turned off', (tester) async {
      await open(tester);

      expect(container.read(dpiAutoLearnControllerProvider), isTrue);

      await ensure(tester, find.text(l10n.dpiAutoTitle));
      await tester.tap(find.text(l10n.dpiAutoTitle));
      await tester.pumpAndSettle();

      expect(container.read(dpiAutoLearnControllerProvider), isFalse);
    });

    testWidgets(
      'climbing by itself asks the price of the sets that fake, and a refusal '
      'climbs without them',
      (tester) async {
        await open(tester);

        await ensure(tester, find.text(l10n.dpiAutoStrategyTitle));
        await choose(tester, l10n.dpiAutoStrategyTitle);
        expect(find.text(l10n.experimentalDpiFakeMessage), findsOneWidget);
        await choose(tester, l10n.commonCancel);

        expect(container.read(dpiAutoStrategyControllerProvider), isTrue);
        expect(
          container.read(experimentalAcceptanceControllerProvider),
          isEmpty,
        );
        expect(
          find.textContaining(l10n.dpiAutoStrategySkipsFake),
          findsOneWidget,
        );
      },
    );

    testWidgets('climbing by itself with the price accepted skips nothing', (
      tester,
    ) async {
      await open(tester);

      await ensure(tester, find.text(l10n.dpiAutoStrategyTitle));
      await choose(tester, l10n.dpiAutoStrategyTitle);
      await choose(tester, l10n.experimentalConfirm);

      expect(container.read(dpiAutoStrategyControllerProvider), isTrue);
      expect(find.textContaining(l10n.dpiAutoStrategySkipsFake), findsNothing);
    });

    testWidgets('opens the names on a screen of their own', (tester) async {
      await open(tester);
      await container.read(dpiAutoNamesControllerProvider.notifier).observe(
        const ['blocked.example'],
      );
      await tester.pumpAndSettle();

      final row = find.text(l10n.dpiAutoListTitle).last;
      await ensure(tester, row);
      await tester.tap(row);
      await tester.pumpAndSettle();

      expect(find.byType(DpiNamesScreen), findsOneWidget);
      expect(find.text('blocked.example'), findsOneWidget);
    });

    testWidgets('the stage counts the names and leads to them', (tester) async {
      await open(tester);
      await container.read(dpiAutoNamesControllerProvider.notifier).observe(
        const ['blocked.example'],
      );
      await tester.pumpAndSettle();

      final well = find.widgetWithText(AppStageWell, l10n.dpiAutoListTitle);
      expect(
        find.descendant(of: well, matching: find.text(l10n.dpiAutoCount(1))),
        findsOneWidget,
      );
      await tester.tap(well);
      await tester.pumpAndSettle();

      expect(find.byType(DpiNamesScreen), findsOneWidget);
    });
  });

  testWidgets('a number keeps the caret behind the digit that was typed', (
    tester,
  ) async {
    await open(tester);
    await choose(tester, l10n.dpiPresetDisorder);
    await openManual(tester);

    await tester.enterText(tlsField(l10n.dpiFieldHops), '2');
    await tester.pumpAndSettle();

    expect(strategy().tls.hops, 2);
    expect(
      fieldController(tester, tlsField(l10n.dpiFieldHops)).selection.baseOffset,
      1,
    );
  });

  group('the strategy search', () {
    final winner = DpiPreset.records.strategy;

    ProviderContainer probing({bool routesNames = false}) => containerFor(
      routesNames: routesNames,
      probe: _FakeDpiProbe([
        const DpiProbeOutcome(strategy: DpiStrategy.none, answered: false),
        DpiProbeOutcome(
          strategy: winner,
          answered: true,
          elapsed: const Duration(milliseconds: 120),
        ),
      ]),
    );

    /// The serverless session up, taking a new config or not: a session
    /// that learns names is handed the strategy from its first flow.
    Future<void> connected(WidgetTester tester, {required bool takes}) async {
      await container
          .read(serversControllerProvider.notifier)
          .activate(localSessionId);
      channel.reconfigureAnswer = takes;
      await container
          .read(connectionStateControllerProvider.notifier)
          .connect();
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
    }

    Future<void> applyWinner(WidgetTester tester) async {
      await ensure(tester, fieldNamed(l10n.dpiProbeName));
      await tester.enterText(fieldNamed(l10n.dpiProbeName), 'example.com');
      await ensure(tester, find.text(l10n.dpiProbeStart));
      await tester.tap(find.text(l10n.dpiProbeStart));
      await tester.pumpAndSettle();

      final apply = find.text(l10n.dpiProbeApply);
      await ensure(tester, apply);
      await tester.tap(apply);
      // Two pumps at most: settling would run the clock past the toast.
      await tester.pump();
      await tester.pump();
    }

    testWidgets('applying the winner without a session leaves it for later', (
      tester,
    ) async {
      container = probing();

      await open(tester);
      await applyWinner(tester);

      expect(strategy(), winner);
      expect(find.text(l10n.dpiStrategySaved), findsOneWidget);
      expect(find.text(l10n.commonAppliesAfterReconnect), findsOneWidget);
      expect(find.text(l10n.dpiProbeApplied), findsNothing);
      expect(find.text(l10n.dpiProbeCurrent), findsOneWidget);
      expect(find.text(l10n.dpiProbeApply), findsNothing);
    });

    testWidgets('a winner the session takes is said to be applied', (
      tester,
    ) async {
      container = probing(routesNames: true);
      await open(tester);
      await connected(tester, takes: true);

      await applyWinner(tester);

      expect(channel.reconfiguredWith, isNotEmpty);
      expect(find.text(l10n.dpiProbeApplied), findsOneWidget);
      expect(find.text(l10n.dpiStrategyApplying), findsNothing);
      await container
          .read(connectionFallbackControllerProvider.notifier)
          .disconnect();
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });

    testWidgets('a winner the session refuses is said to wait', (tester) async {
      container = probing(routesNames: true);
      await open(tester);
      await connected(tester, takes: false);

      await applyWinner(tester);

      expect(strategy(), winner);
      expect(find.text(l10n.dpiStrategyRefusedLive), findsOneWidget);
      expect(find.text(l10n.dpiProbeApplied), findsNothing);
      await container
          .read(connectionFallbackControllerProvider.notifier)
          .disconnect();
      channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pumpAndSettle();
    });

    testWidgets('a winner the disk refused is not applied and says so', (
      tester,
    ) async {
      SharedPreferencesAsyncPlatform.instance = _RefusingStrings();
      preferences = await SharedPreferencesWithCache.create(
        cacheOptions: const SharedPreferencesWithCacheOptions(
          allowList: appPreferenceKeys,
        ),
      );
      container = probing();

      await open(tester);
      await applyWinner(tester);

      expect(strategy(), DpiStrategy.none);
      expect(find.text(l10n.dpiStrategyNotSaved), findsOneWidget);
      expect(find.text(l10n.dpiStrategySaved), findsNothing);
      expect(find.text(l10n.dpiProbeApply), findsOneWidget);
    });

    testWidgets('a text with no name in it cannot start a search', (
      tester,
    ) async {
      await open(tester);
      await ensure(tester, fieldNamed(l10n.dpiProbeName));
      await tester.enterText(fieldNamed(l10n.dpiProbeName), 'localhost');
      await tester.pump();
      final start = find.widgetWithText(AppButton, l10n.dpiProbeStart);
      await ensure(tester, start);

      expect(tester.widget<AppButton>(start).onPressed, isNull);
      expect(find.text(l10n.dpiProbeNamesDropped(1)), findsOneWidget);

      await tester.enterText(
        fieldNamed(l10n.dpiProbeName),
        'localhost, example.com',
      );
      await tester.pump();

      expect(tester.widget<AppButton>(start).onPressed, isNotNull);
      expect(find.text(l10n.dpiProbeNamesDropped(1)), findsOneWidget);

      await tester.enterText(fieldNamed(l10n.dpiProbeName), 'example.com');
      await tester.pump();

      expect(find.text(l10n.dpiProbeNamesDropped(1)), findsNothing);
    });

    testWidgets('says the result was checked over TCP alone', (tester) async {
      container = containerFor(
        probe: _FakeDpiProbe([
          const DpiProbeOutcome(strategy: DpiStrategy.none, answered: false),
          DpiProbeOutcome(
            strategy: DpiPreset.records.strategy,
            answered: true,
            elapsed: const Duration(milliseconds: 120),
          ),
        ]),
      );

      await open(tester);
      expect(find.text(l10n.dpiProbeTcpOnlyShort), findsNothing);
      await ensure(tester, fieldNamed(l10n.dpiProbeName));
      await tester.enterText(fieldNamed(l10n.dpiProbeName), 'example.com');
      await ensure(tester, find.text(l10n.dpiProbeStart));
      await tester.tap(find.text(l10n.dpiProbeStart));
      await tester.pumpAndSettle();

      await ensure(tester, find.text(l10n.dpiProbeTcpOnlyShort));
      expect(find.text(l10n.dpiProbeTcpOnlyShort), findsOneWidget);
    });

    Future<void> search(
      WidgetTester tester,
      DpiQuicOutcome? quic, {
      Map<String, Result<DpiQuicOutcome>> quicAnswers = const {},
      String names = 'example.com',
      bool? http3,
    }) async {
      container = containerFor(
        probe: _FakeDpiProbe(
          [
            const DpiProbeOutcome(strategy: DpiStrategy.none, answered: false),
            DpiProbeOutcome(
              strategy: DpiPreset.records.strategy,
              answered: true,
              elapsed: const Duration(milliseconds: 120),
              http3: http3,
            ),
          ],
          quic: quic,
          quicAnswers: quicAnswers,
        ),
      );
      await open(tester);
      await ensure(tester, fieldNamed(l10n.dpiProbeName));
      await tester.enterText(fieldNamed(l10n.dpiProbeName), names);
      await ensure(tester, find.text(l10n.dpiProbeStart));
      await tester.tap(find.text(l10n.dpiProbeStart));
      await tester.pumpAndSettle();
      await ensure(tester, find.text(l10n.dpiProbeTcpOnlyShort));
    }

    testWidgets('a running search counts its candidates, and stops at once', (
      tester,
    ) async {
      final held = Completer<void>();
      container = containerFor(
        probe: _FakeDpiProbe([
          const DpiProbeOutcome(strategy: DpiStrategy.none, answered: false),
          DpiProbeOutcome(
            strategy: DpiPreset.records.strategy,
            answered: true,
            elapsed: const Duration(milliseconds: 120),
          ),
        ], held: held.future),
      );
      await open(tester);
      await ensure(tester, fieldNamed(l10n.dpiProbeName));
      await tester.enterText(fieldNamed(l10n.dpiProbeName), 'example.com');
      await ensure(tester, find.text(l10n.dpiProbeStart));
      await tester.tap(find.text(l10n.dpiProbeStart));
      await tester.pump();
      await tester.pump();

      await ensure(tester, find.text(l10n.dpiProbePhaseQuick(0, 2)));
      await ensure(tester, find.text(l10n.dpiProbeStop));
      await tester.tap(find.text(l10n.dpiProbeStop));
      await tester.pump();

      expect(find.text(l10n.dpiProbeCancelled), findsOneWidget);
      expect(find.text(l10n.dpiProbeStart), findsOneWidget);
      held.complete();
      await tester.pumpAndSettle();
      expect(find.text(l10n.dpiProbeCancelled), findsOneWidget);
      expect(find.text(l10n.dpiProbeTcpOnlyShort), findsNothing);
    });

    testWidgets('a name out of reach is told apart from what was measured', (
      tester,
    ) async {
      container = containerFor(
        probe: _FakeDpiProbe([
          const DpiProbeOutcome(
            strategy: DpiStrategy.none,
            answered: false,
            problem: 'IPv4: no connection was made',
            unreachable: true,
          ),
          DpiProbeOutcome(
            strategy: DpiPreset.records.strategy,
            answered: true,
            elapsed: const Duration(milliseconds: 120),
          ),
        ]),
      );
      await open(tester);
      await ensure(tester, fieldNamed(l10n.dpiProbeName));
      await tester.enterText(fieldNamed(l10n.dpiProbeName), 'example.com');
      await ensure(tester, find.text(l10n.dpiProbeStart));
      await tester.tap(find.text(l10n.dpiProbeStart));
      await tester.pumpAndSettle();

      await ensure(tester, find.text(l10n.dpiProbeUnreachable(1, 1)));
      expect(find.text(l10n.dpiProbeMeasured(1)), findsOneWidget);
      expect(
        find.text(l10n.dpiProbeNothing),
        findsNothing,
        reason: 'no set was tried on a name nothing reaches',
      );
      expect(find.textContaining('Skipped'), findsNothing);
    });

    testWidgets('a non-public answer is put down to the network resolver', (
      tester,
    ) async {
      container = containerFor(
        probe: _FakeDpiProbe([
          const DpiProbeOutcome(
            strategy: DpiStrategy.none,
            answered: false,
            problem: "the network's resolver answered only reserved addresses",
            unreachable: true,
            spoofed: true,
          ),
        ]),
      );
      await open(tester);
      await ensure(tester, fieldNamed(l10n.dpiProbeName));
      await tester.enterText(fieldNamed(l10n.dpiProbeName), 'example.com');
      await ensure(tester, find.text(l10n.dpiProbeStart));
      await tester.tap(find.text(l10n.dpiProbeStart));
      await tester.pumpAndSettle();

      await ensure(tester, find.text(l10n.dpiProbeSpoofed(1, 1)));
      expect(find.text(l10n.dpiProbeUnreachable(1, 1)), findsNothing);
    });

    testWidgets('says QUIC gets through where it does', (tester) async {
      await search(tester, const DpiQuicOutcome(answered: true));

      expect(find.text(l10n.dpiProbeQuicPasses), findsOneWidget);
      expect(find.text(l10n.dpiProbeQuicDrop), findsNothing);
    });

    testWidgets('says QUIC gets through for every name once all are checked', (
      tester,
    ) async {
      await search(
        tester,
        const DpiQuicOutcome(answered: true),
        names: 'example.com, example.org',
      );

      expect(find.text(l10n.dpiProbeQuicPasses), findsOneWidget);
      expect(find.text(l10n.dpiProbeQuicUnchecked(1, 2)), findsNothing);
    });

    for (final MapEntry(key: cause, value: answer) in {
      'the budget ended before': const Result.success(
        DpiQuicOutcome(answered: false, over: true),
      ),
      'the probe failed on': const Result<DpiQuicOutcome>.failure(
        PlatformFailure(PlatformFailureReason.callFailed),
      ),
    }.entries) {
      testWidgets('a name $cause is counted apart from QUIC getting through', (
        tester,
      ) async {
        await search(
          tester,
          const DpiQuicOutcome(answered: true),
          quicAnswers: {'example.org': answer},
          names: 'example.com, example.org',
        );

        expect(find.text(l10n.dpiProbeQuicPasses), findsNothing);
        expect(find.text(l10n.dpiProbeQuicPassesSome(1, 2)), findsOneWidget);
        expect(find.text(l10n.dpiProbeQuicUnchecked(1, 2)), findsOneWidget);
      });
    }

    testWidgets('a silenced QUIC can be dropped from the sets found', (
      tester,
    ) async {
      await search(
        tester,
        const DpiQuicOutcome(answered: false, problem: 'silenced'),
      );

      expect(find.text(l10n.dpiProbeQuicSilenced(1, 1)), findsOneWidget);
      await ensure(tester, find.text(l10n.dpiProbeQuicDrop));
      await tester.tap(find.text(l10n.dpiProbeQuicDrop));
      await tester.pumpAndSettle();

      expect(find.text(l10n.dpiProbeQuicDropped), findsOneWidget);
      expect(
        container.read(dpiClimbOrderControllerProvider).single,
        DpiPreset.records.strategy.copyWith(blockQuic: true),
      );
    });

    testWidgets('a name without HTTP/3 is not called silenced', (tester) async {
      await search(
        tester,
        const DpiQuicOutcome(answered: false, problem: 'silenced'),
        http3: false,
      );

      expect(find.text(l10n.dpiProbeQuicUndeclared(1)), findsOneWidget);
      expect(find.textContaining('QUIC is silenced'), findsNothing);
      expect(find.text(l10n.dpiProbeQuicPasses), findsNothing);
      expect(find.text(l10n.dpiProbeQuicDrop), findsNothing);
    });

    testWidgets('a server not speaking QUIC version 1 is not called silenced', (
      tester,
    ) async {
      await search(
        tester,
        const DpiQuicOutcome(answered: true, answer: DpiQuicAnswer.negotiation),
      );

      expect(find.text(l10n.dpiProbeQuicUndeclared(1)), findsOneWidget);
      expect(find.text(l10n.dpiProbeQuicPasses), findsNothing);
    });

    testWidgets('a box reading QUIC version 1 alone is named', (tester) async {
      await search(
        tester,
        const DpiQuicOutcome(
          answered: false,
          problem: 'silenced',
          versionTwo: true,
        ),
      );

      expect(find.text(l10n.dpiProbeQuicSilenced(1, 1)), findsOneWidget);
      expect(find.text(l10n.dpiProbeQuicVersionFiltered(1)), findsOneWidget);
      expect(find.text(l10n.dpiProbeQuicPrelude(1)), findsNothing);
    });

    testWidgets('a box a reserved prelude gets past is named', (tester) async {
      await search(
        tester,
        const DpiQuicOutcome(
          answered: false,
          problem: 'silenced',
          prelude: true,
        ),
      );

      expect(find.text(l10n.dpiProbeQuicPrelude(1)), findsOneWidget);
    });

    testWidgets('an engine that cannot ask about QUIC says nothing of it', (
      tester,
    ) async {
      await search(tester, null);

      expect(find.text(l10n.dpiProbeQuicPasses), findsNothing);
      expect(find.textContaining('QUIC is silenced'), findsNothing);
    });

    testWidgets('offers the names of the services turned on', (tester) async {
      await container
          .read(dpiServicesControllerProvider.notifier)
          .set(DpiService.youtube, enabled: true);
      await open(tester);

      final suggestion = find.text('youtube.com');
      await ensure(tester, suggestion);
      await tester.tap(suggestion);
      await tester.pumpAndSettle();

      expect(
        fieldController(tester, fieldNamed(l10n.dpiProbeName)).text,
        'youtube.com',
      );
      expect(
        find.text('youtube.com'),
        findsOneWidget,
        reason: 'a name already typed is not offered again',
      );
    });

    testWidgets('a covered name is offered covered', (tester) async {
      final semantics = tester.ensureSemantics();
      await container
          .read(dpiServicesControllerProvider.notifier)
          .set(DpiService.youtube, enabled: true);
      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await open(tester);

      final suggestion = find.text(PrivateText.dotsFor('youtube.com'));
      await ensure(tester, suggestion);

      expect(find.text('youtube.com'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('youtube')), findsNothing);

      await tester.tap(suggestion);
      await tester.pumpAndSettle();

      expect(
        fieldController(tester, fieldNamed(l10n.dpiProbeName)).text,
        'youtube.com',
      );
      semantics.dispose();
    });
  });

  group('on Windows', () {
    late FakeDpiEngine engine;

    Future<void> openOnWindows(WidgetTester tester) async {
      engine = FakeDpiEngine();
      container.dispose();
      container = containerFor(engine: engine);
      await open(tester);
    }

    testWidgets('offers the component and nothing only the router does', (
      tester,
    ) async {
      await openOnWindows(tester);

      expect(find.text(l10n.dpiStageNeedsEngine), findsOneWidget);
      expect(find.text(l10n.dpiEngineAbsent), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppStageWell),
          matching: find.text(l10n.dpiEngineAbsentShort),
        ),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(find.byType(DpiEngineCard)).dy,
        lessThan(tester.getTopLeft(find.byType(AppStage)).dy),
        reason: 'what wants doing stands above the stage',
      );
      expect(find.text(l10n.dpiBypassEverything), findsNothing);
      expect(find.text(l10n.dpiAutoTitle), findsNothing);
      expect(fieldNamed(l10n.dpiFieldMaxSegment), findsNothing);
      expect(find.text(l10n.dpiEchNote), findsNothing);
      expect(find.text(l10n.dpiServiceYoutube), findsOneWidget);
    });

    testWidgets('the set of TLS records says the records do nothing', (
      tester,
    ) async {
      await openOnWindows(tester);
      await choose(tester, l10n.dpiPresetRecords);

      expect(find.text(l10n.dpiPresetRecordsDesktopNote), findsWidgets);
      expect(find.text(l10n.dpiPresetRecordsNote), findsNothing);
    });

    group('the telegram relay', () {
      late FakeService service;

      Future<void> openWithService(
        WidgetTester tester,
        Map<String, Object?> port,
      ) async {
        service = FakeService()..telegramRelay = port;
        container.dispose();
        container = containerFor(engine: FakeDpiEngine(), service: service);
        await open(tester);
        await ensure(tester, find.text(l10n.dpiServiceTelegram));
        await tester.tap(find.text(l10n.dpiServiceTelegram));
        await tester.pumpAndSettle();
      }

      testWidgets('opens a port Telegram is pointed at, credentials made up', (
        tester,
      ) async {
        await openWithService(tester, <String, Object?>{
          'state': 'listening',
          'port': 11443,
        });

        final port = container.read(dpiTelegramPortControllerProvider);
        expect(port.hasCredentials, isTrue);
        expect(
          find.text(l10n.dpiTelegramPortListening('127.0.0.1:11443')),
          findsOneWidget,
        );
        final stated =
            service.requests.lastWhere(
                  (request) =>
                      request['method'] == ServiceProtocol.methodTelegramRelay,
                )['params']!
                as Map<String, Object?>;
        expect(stated['enabled'], isTrue);
        expect(stated['port'], port.port);
        expect(stated['password'], port.password);
      });

      testWidgets('says the kill switch holds it', (tester) async {
        await openWithService(tester, <String, Object?>{
          'state': 'listening',
          'port': 11443,
          'held': true,
        });

        expect(find.text(l10n.dpiTelegramPortHeld), findsOneWidget);
      });

      testWidgets('says a port another program holds', (tester) async {
        await openWithService(tester, <String, Object?>{
          'state': 'failed',
          'port': 11443,
        });

        expect(find.text(l10n.proxyPortTaken(11443)), findsOneWidget);
      });
    });

    testWidgets('installs the component only after asking', (tester) async {
      await openOnWindows(tester);

      await tester.tap(find.text(l10n.dpiEngineInstall));
      await tester.pumpAndSettle();
      expect(find.text(l10n.dpiEngineInstallTitle), findsOneWidget);
      expect(engine.actions, isEmpty);

      await tester.tap(find.text(l10n.dpiEngineInstall).last);
      await tester.pumpAndSettle();

      expect(engine.actions, ['install']);
      expect(find.text(l10n.dpiEngineInstalled('1.0.5.2')), findsOneWidget);
    });

    /// Asks for the component, leaves while it is worked on, and comes back
    /// once the engine has answered [refusal].
    Future<void> leaveWhile(
      WidgetTester tester, {
      required DpiEngineFailureReason refusal,
      required Future<void> Function() asking,
      required String busy,
    }) async {
      final gate = engine.gate = Completer<void>();
      engine.refusal = Result.failure(DpiEngineFailure(refusal));
      await asking();
      expect(find.text(busy), findsOneWidget);

      container.read(routerProvider).go(AppRoutes.killSwitch);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(DpiEngineCard), findsNothing);
      gate.complete();
      engine.gate = null;
      await tester.pumpAndSettle();
      expect(find.byType(AppDialog), findsNothing);

      container.read(routerProvider).go(AppRoutes.dpiBypass);
      await tester.pumpAndSettle();
    }

    testWidgets('a refused installation is told after coming back', (
      tester,
    ) async {
      await openOnWindows(tester);
      await leaveWhile(
        tester,
        refusal: DpiEngineFailureReason.declined,
        busy: l10n.dpiEngineInstalling,
        asking: () async {
          await tester.tap(find.text(l10n.dpiEngineInstall));
          await tester.pumpAndSettle();
          await tester.tap(find.text(l10n.dpiEngineInstall).last);
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
        },
      );

      expect(engine.actions, ['install']);
      expect(find.text(l10n.failureDpiEngineDeclined), findsOneWidget);

      engine.refusal = null;
      await tester.tap(find.text(l10n.dpiEngineInstall));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l10n.dpiEngineInstall).last);
      await tester.pumpAndSettle();
      expect(find.text(l10n.failureDpiEngineDeclined), findsNothing);
      expect(find.text(l10n.dpiEngineInstalled('1.0.5.2')), findsOneWidget);
    });

    testWidgets('a removal through an open folder asks after coming back', (
      tester,
    ) async {
      await openOnWindows(tester);
      engine.held = const DpiEngineStatus(
        component: DpiComponent.installed,
        version: '1.0.5.2',
      );
      container.invalidate(dpiEngineControllerProvider);
      await tester.pumpAndSettle();
      final remove = find.descendant(
        of: find.byType(DpiEngineCard),
        matching: find.text(l10n.commonDelete),
      );
      await leaveWhile(
        tester,
        refusal: DpiEngineFailureReason.exposed,
        busy: l10n.dpiEngineRemoving,
        asking: () async {
          await ensure(tester, remove);
          await tester.tap(remove);
          await tester.pumpAndSettle();
          await tester.holdToConfirm(
            find.widgetWithText(AppHoldButton, l10n.commonDelete),
          );
          await tester.pump(const Duration(seconds: 1));
        },
      );

      expect(find.text(l10n.serviceInstallExposedTitle), findsOneWidget);
      engine.refusal = null;
      await tester.holdToConfirm(
        find.widgetWithText(AppHoldButton, l10n.commonDelete),
      );
      await tester.pumpAndSettle();
      expect(engine.actions, ['remove', 'remove anyway']);
      expect(find.text(l10n.dpiEngineAbsent), findsOneWidget);
    });

    testWidgets('says the antivirus took it and offers to try again', (
      tester,
    ) async {
      await openOnWindows(tester);
      engine.held = const DpiEngineStatus(
        component: DpiComponent.blocked,
        version: '1.0.5.2',
      );
      container.invalidate(dpiEngineControllerProvider);
      await tester.pumpAndSettle();

      expect(find.text(l10n.dpiEngineBlocked), findsOneWidget);
      expect(find.text(l10n.commonRetry), findsOneWidget);
    }, skip: !Platform.isWindows);

    testWidgets('tells how winws2 does beside the session', (tester) async {
      await openOnWindows(tester);
      engine.held = const DpiEngineStatus(
        component: DpiComponent.installed,
        version: '1.0.5.2',
      );
      container.invalidate(dpiEngineControllerProvider);
      container
          .read(dpiEngineStateControllerProvider.notifier)
          .report(DpiEngineState.running);
      await tester.pumpAndSettle();

      expect(find.text(l10n.dpiEngineInstalled('1.0.5.2')), findsOneWidget);
      expect(find.text(l10n.dpiEngineRunning), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(DpiEngineCard)).dy,
        greaterThan(tester.getTopLeft(find.byType(AppStage)).dy),
        reason: 'an installed component wants nothing, so it waits below',
      );
    });

    testWidgets('says the sites go without the bypass while winws2 is not up', (
      tester,
    ) async {
      await openOnWindows(tester);
      engine.held = const DpiEngineStatus(
        component: DpiComponent.installed,
        version: '1.0.5.2',
      );
      container.invalidate(dpiEngineControllerProvider);
      for (final (state, said) in [
        (DpiEngineState.starting, l10n.dpiEngineStarting),
        (DpiEngineState.failed, l10n.dpiEngineFailed),
      ]) {
        container.read(dpiEngineStateControllerProvider.notifier).report(state);
        await tester.pumpAndSettle();

        expect(find.text(said), findsOneWidget, reason: '$state');
        expect(find.text(l10n.dpiEngineGap), findsOneWidget, reason: '$state');
      }
    });

    testWidgets('starts no search the service is known to refuse', (
      tester,
    ) async {
      engine = FakeDpiEngine();
      final probe = _FakeDpiProbe(const [
        DpiProbeOutcome(strategy: DpiStrategy.none, answered: true),
      ]);
      container.dispose();
      container = containerFor(engine: engine, probe: probe);
      await open(tester);
      final name = fieldNamed(l10n.dpiProbeName);
      final start = find.widgetWithText(AppButton, l10n.dpiProbeStart);
      Future<void> submit() async {
        await ensure(tester, name);
        await tester.enterText(name, 'example.com');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }

      await submit();
      expect(find.text(l10n.failureDpiEngineNotInstalled), findsOneWidget);
      expect(tester.widget<AppButton>(start).onPressed, isNull);

      engine.held = const DpiEngineStatus(component: DpiComponent.installed);
      container.invalidate(dpiEngineControllerProvider);
      final session = container.read(dpiEngineStateControllerProvider.notifier)
        ..report(DpiEngineState.running);
      await tester.pumpAndSettle();
      await submit();
      expect(find.text(l10n.dpiProbeCarrying), findsOneWidget);
      expect(tester.widget<AppButton>(start).onPressed, isNull);
      expect(fieldController(tester, name).text, 'example.com');
      expect(probe.begun, 0);

      session.report(DpiEngineState.off);
      await tester.pumpAndSettle();
      expect(find.text(l10n.dpiProbeCarrying), findsNothing);
      await submit();
      expect(probe.begun, 1);
    });

    testWidgets('leaves a search to the service while its state is unknown', (
      tester,
    ) async {
      await openOnWindows(tester);
      engine.held = DpiEngineStatus.unknown;
      container.invalidate(dpiEngineControllerProvider);
      await tester.pumpAndSettle();
      final name = fieldNamed(l10n.dpiProbeName);
      await ensure(tester, name);
      await tester.enterText(name, 'example.com');
      await tester.pump();

      final start = find.widgetWithText(AppButton, l10n.dpiProbeStart);
      expect(tester.widget<AppButton>(start).onPressed, isNotNull);
    });

    testWidgets('keeps only arguments the service takes', (tester) async {
      await openOnWindows(tester);
      await openManual(tester);
      final arguments = fieldNamed(l10n.dpiEngineArguments);
      final applyArguments = find.descendant(
        of: find.byType(DpiEngineArgumentsField),
        matching: find.text(l10n.commonApply),
      );
      await ensure(tester, arguments);

      await tester.enterText(arguments, '--lua-init=@C:/secret.lua');
      await tester.tap(applyArguments);
      await tester.pumpAndSettle();

      expect(
        find.text(l10n.dpiEngineArgumentRefused('--lua-init=@C:/secret.lua')),
        findsOneWidget,
      );
      expect(container.read(dpiEngineArgumentsControllerProvider), isEmpty);

      await tester.enterText(
        arguments,
        '--payload=tls_client_hello --lua-desync=fakedsplit:pos=midsld',
      );
      await tester.tap(applyArguments);
      await tester.pumpAndSettle();

      expect(container.read(dpiEngineArgumentsControllerProvider), [
        '--payload=tls_client_hello',
        '--lua-desync=fakedsplit:pos=midsld',
      ]);
    }, skip: !Platform.isWindows);

    testWidgets("leaves the decoy's limit to the server's answer", (
      tester,
    ) async {
      await openOnWindows(tester);
      await choose(tester, l10n.dpiPresetFake);
      await choose(tester, l10n.experimentalConfirm);
      await openManual(tester);

      for (final field in [
        fieldNamed(l10n.dpiFieldFakeHops),
        fieldNamed(l10n.dpiFieldHops),
      ]) {
        final hops = tester.widget<AppTextField>(field);
        expect(hops.controller?.text, isEmpty);
        expect(hops.hint, l10n.dpiFieldHopsAuto);
        expect(hops.helper, l10n.dpiFieldHopsAutoDesktop);
      }
    });

    testWidgets('keeps only ports the service takes', (tester) async {
      await openOnWindows(tester);
      await openManual(tester);
      final tcp = fieldNamed(l10n.dpiEnginePortsTcp);
      final udp = fieldNamed(l10n.dpiEnginePortsUdp);
      final applyPorts = find.descendant(
        of: find.byType(DpiEnginePortsField),
        matching: find.text(l10n.commonApply),
      );
      await ensure(tester, applyPorts);

      await tester.enterText(tcp, '8443, 1-65535');
      await tester.tap(applyPorts);
      await tester.pumpAndSettle();

      expect(find.text(l10n.dpiEnginePortsRefused('1-65535')), findsOneWidget);
      expect(
        container.read(dpiEnginePortsControllerProvider),
        standardDpiEnginePorts,
      );

      await tester.enterText(tcp, '8443, 9000-9010');
      await tester.enterText(udp, '8443');
      await tester.tap(applyPorts);
      await tester.pumpAndSettle();

      final ports = container.read(dpiEnginePortsControllerProvider);
      expect(ports.tcp, ['8443', '9000-9010']);
      expect(ports.udp, ['8443']);
    });
  });
}

final class _AnsweringTelegramCheck implements TelegramCheck {
  const _AnsweringTelegramCheck(this.outcome);

  final TelegramCheckOutcome outcome;

  @override
  Future<Result<TelegramCheckOutcome>> check(
    TelegramEndpoints endpoints,
  ) async => Result.success(outcome);
}
