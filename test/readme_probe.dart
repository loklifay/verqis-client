// Not collected by `flutter test`: the screens of the README pictures.
// `flutter test test/readme_probe.dart --update-goldens --dart-define=DESIGN_THEME=dark --dart-define=README_LOCALE=en`
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/desktop/desktop_providers.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/accent.dart';
import 'package:verqis_client/app/theme/app_themes.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/app/theme/wallpaper_providers.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/install_step.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/data/tunnel/probe_result.dart';
import 'package:verqis_client/data/tunnel/probe_target.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server_catalog.dart';
import 'package:verqis_client/domain/server/subscription.dart';
import 'package:verqis_client/domain/settings/connect_button_skin.dart';
import 'package:verqis_client/domain/settings/haze_look.dart';
import 'package:verqis_client/domain/settings/switch_style.dart';
import 'package:verqis_client/domain/traffic/traffic_rule.dart';
import 'package:verqis_client/features/servers/liveness_providers.dart';
import 'package:verqis_client/features/servers/server_dropdown.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/settings/connect_button_look_providers.dart';
import 'package:verqis_client/features/settings/switch_style_providers.dart';
import 'package:verqis_client/features/setup/setup_providers.dart';
import 'package:verqis_client/features/traffic/traffic_providers.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_card.dart';

import 'app/desktop/fake_desktop.dart';
import 'data/config/config_fixtures.dart';
import 'data/desktop/test_service.dart';
import 'data/ssh/fake_ssh_session.dart';
import 'data/storage/in_memory_secure_store.dart';
import 'data/storage/test_stores.dart';
import 'data/traffic/service_availability_test.dart' show servedAnswer;
import 'data/tunnel/fake_tunnel_channel.dart';
import 'design_support.dart';

const String _language = String.fromEnvironment(
  'README_LOCALE',
  defaultValue: 'en',
);

String _in(String english, String russian) =>
    _language == 'ru' ? russian : english;

final bool _light = designTheme == 'light';

const Size _phone = Size(390, 844);
const Size _desktop = Size(1180, 760);

const String _subscription = 'nebula';

/// Id, name, address, icon, and the answer in milliseconds.
final List<(String, String, String, ChosenIcon, int)> _ownServers = [
  (
    'amsterdam',
    _in('Amsterdam', 'Амстердам'),
    '203.0.113.88',
    const FlagIcon('nl'),
    38,
  ),
  (
    'helsinki',
    _in('Helsinki', 'Хельсинки'),
    '203.0.113.24',
    const FlagIcon('fi'),
    21,
  ),
  ('tokyo', _in('Tokyo', 'Токио'), '203.0.113.57', const FlagIcon('jp'), 164),
  (
    'parents',
    _in("Mum's TV", 'Мамин телевизор'),
    '203.0.113.71',
    const SymbolIcon(IconSymbol.tv),
    44,
  ),
  (
    'games',
    _in('Game nights', 'Игровые вечера'),
    '203.0.113.90',
    const SymbolIcon(IconSymbol.console),
    29,
  ),
  (
    'travel',
    _in('On the road', 'В дороге'),
    '203.0.113.105',
    const SymbolIcon(IconSymbol.compass),
    52,
  ),
];

final List<(String, String, String, String, int)> _bought = [
  ('de', 'Berlin', '198.51.100.1', 'de', 47),
  ('sg', 'Singapore', '198.51.100.2', 'sg', 188),
  ('is', 'Reykjavik', '198.51.100.3', 'is', 76),
];

typedef _Shot = ({
  String route,
  Size size,
  AccentPreset accent,
  Future<void> Function(ProviderContainer container)? dress,
  Future<void> Function(WidgetTester tester)? open,
  List<Override> overrides,
  _Session? session,
});

typedef _Session = ({String server, Duration age, double pace});

_Shot _shot(
  String route, {
  required AccentPreset accent,
  Size size = _phone,
  Future<void> Function(ProviderContainer container)? dress,
  Future<void> Function(WidgetTester tester)? open,
  List<Override> overrides = const [],
  _Session? session,
}) => (
  route: route,
  size: size,
  accent: accent,
  dress: dress,
  open: open,
  overrides: overrides,
  session: session,
);

Future<void> _haze(ProviderContainer container) async {
  await container.read(hazeProgramProvider.future);
  await container
      .read(wallpaperKindControllerProvider.notifier)
      .select(WallpaperKind.haze);
  await container
      .read(hazeLookControllerProvider.notifier)
      .usePreset(HazePreset.vivid);
}

Future<void> _glassPulse(ProviderContainer container) async {
  await _glass(container);
  await container.read(hazeProgramProvider.future);
  await container
      .read(wallpaperKindControllerProvider.notifier)
      .select(WallpaperKind.haze);
  await container
      .read(hazeLookControllerProvider.notifier)
      .usePreset(HazePreset.pulse);
  await container.read(blobPatternControllerProvider.notifier).select(2);
  await container
      .read(wallpaperFadeControllerProvider.notifier)
      .select(WallpaperFadeController.minimum);
}

Future<void> _blobs(ProviderContainer container) => container
    .read(wallpaperKindControllerProvider.notifier)
    .select(WallpaperKind.blobs);

Future<void> _glass(ProviderContainer container) => container
    .read(
      themeSlotControllerProvider(_light ? Brightness.light : Brightness.dark)
          .notifier,
    )
    .select((_light ? BuiltInTheme.glassLight : BuiltInTheme.glassBlack).name);

Future<void> _button(ProviderContainer container, ConnectButtonSkin skin) =>
    container.read(connectButtonSkinControllerProvider.notifier).select(skin);

Future<void> _rules(ProviderContainer container) async {
  await container
      .read(switchStyleControllerProvider.notifier)
      .setSkin(SwitchSkin.round);
  await container.read(trafficPolicyControllerProvider.future);
  final policies = container.read(trafficPolicyControllerProvider.notifier);
  await policies.setRulesEnabled(enabled: true);
  Future<String?> group(String name, IconSymbol symbol) async {
    await policies.addGroup(name);
    final id = container
        .read(trafficPolicyControllerProvider)
        .value
        ?.groups
        .last
        .id;
    if (id != null) await policies.setGroupIcon(id, SymbolIcon(symbol));
    return id;
  }

  final films = await group(_in('Films', 'Кино'), IconSymbol.video);
  final banks = await group(_in('Banks', 'Банки'), IconSymbol.bank);
  final work = await group(_in('Work', 'Работа'), IconSymbol.work);
  for (final (kind, value, direction, groupId) in [
    (RuleKind.domain, 'youtube.com', RuleDirection.tunnel, films),
    (RuleKind.domain, 'netflix.com', RuleDirection.tunnel, films),
    (RuleKind.domain, 'twitch.tv', RuleDirection.tunnel, films),
    (RuleKind.domain, 'mybank.example', RuleDirection.bypass, banks),
    (RuleKind.domain, 'taxes.example', RuleDirection.bypass, banks),
    (RuleKind.zone, 'corp.example', RuleDirection.bypass, work),
    (RuleKind.domain, 'wikipedia.org', RuleDirection.tunnel, null),
    (RuleKind.domain, 'ads.example', RuleDirection.block, null),
    (RuleKind.ip, '192.168.1.0/24', RuleDirection.bypass, null),
  ]) {
    await policies.addRule(
      TrafficRule(
        kind: kind,
        value: value,
        direction: direction,
        groupId: groupId,
      ),
    );
  }
}

Future<void> _openDropdown(WidgetTester tester) => tester.tap(
  find.descendant(
    of: find.byType(ServerDropdown),
    matching: find.byType(AppCard),
  ),
);

final class _Installing extends InstallController {
  @override
  InstallActivity build() => const InstallActivity(
    job: InstallJob(
      target: ProtocolInstall(DockerContainer.awg2),
      hostName: '203.0.113.88',
      route: AppRoutes.setupInstalling,
    ),
    progress: InstallRunning([
      InstallStep.checkAccess,
      InstallStep.checkServer,
      InstallStep.installDocker,
      InstallStep.checkPort,
      InstallStep.buildContainer,
      InstallStep.runContainer,
      InstallStep.configureContainer,
      InstallStep.startContainer,
      InstallStep.applyPatches,
      InstallStep.issueClientConfig,
    ], InstallStep.applyPatches),
  );
}

final Map<String, _Shot> _shots = {
  'desktop': _shot(
    AppRoutes.home,
    size: _desktop,
    accent: AccentPreset.neutral,
    dress: (container) async {
      await container
          .read(sidebarCollapsedControllerProvider.notifier)
          .toggle();
      await _glassPulse(container);
    },
    session: (
      server: 'amsterdam',
      age: const Duration(hours: 2, minutes: 47, seconds: 12),
      pace: 5.2,
    ),
  ),
  'installing': _shot(
    AppRoutes.setupInstalling,
    accent: AccentPreset.orange,
    overrides: [installControllerProvider.overrideWith(_Installing.new)],
  ),
  'home': _shot(
    AppRoutes.home,
    accent: AccentPreset.pink,
    dress: _blobs,
    session: (
      server: 'amsterdam',
      age: const Duration(hours: 1, minutes: 8, seconds: 35),
      pace: 3.1,
    ),
  ),
  'share': _shot(
    AppRoutes.share,
    accent: AccentPreset.violet,
    dress: (container) =>
        container.read(serversControllerProvider.notifier).activate('travel'),
    open: (tester) async {
      final share = find.widgetWithText(AppButton, _in('Share', 'Поделиться'));
      await tester.ensureVisible(share.last);
      await tester.tap(share.last);
    },
  ),
  'dropdown': _shot(
    AppRoutes.home,
    accent: AccentPreset.neutral,
    dress: _glassPulse,
    open: _openDropdown,
    session: (
      server: 'helsinki',
      age: const Duration(minutes: 26, seconds: 4),
      pace: 2.4,
    ),
  ),
  'servers': _shot(AppRoutes.servers, accent: AccentPreset.blue),
  'rules': _shot(
    AppRoutes.siteSplitTunneling,
    accent: AccentPreset.green,
    dress: _rules,
  ),
  'services': _shot(
    '${AppRoutes.serviceAvailability}?id=helsinki',
    accent: AccentPreset.pink,
  ),
  'settings': _shot(AppRoutes.settings, accent: AccentPreset.blue),
  'server': _shot(
    '${AppRoutes.serverDetails}?id=helsinki',
    accent: AccentPreset.orange,
  ),
  'home-arc': _shot(
    AppRoutes.home,
    accent: AccentPreset.green,
    dress: (container) async {
      await _glass(container);
      await _blobs(container);
      await _button(container, ConnectButtonSkin.arc);
    },
    session: (
      server: 'helsinki',
      age: const Duration(hours: 5, minutes: 31, seconds: 48),
      pace: 7.7,
    ),
  ),
  'home-ticks': _shot(
    AppRoutes.home,
    accent: AccentPreset.orange,
    dress: (container) async {
      await _haze(container);
      await _button(container, ConnectButtonSkin.ticks);
    },
    session: (
      server: 'tokyo',
      age: const Duration(minutes: 12, seconds: 20),
      pace: 1.3,
    ),
  ),
  'home-disc': _shot(
    AppRoutes.home,
    accent: AccentPreset.blue,
    dress: (container) async {
      await _blobs(container);
      await _button(container, ConnectButtonSkin.disc);
    },
    session: (
      server: 'travel',
      age: const Duration(days: 1, hours: 3, minutes: 14, seconds: 9),
      pace: 4.4,
    ),
  ),
  'home-tile': _shot(
    AppRoutes.home,
    accent: AccentPreset.pink,
    dress: (container) => _button(container, ConnectButtonSkin.tile),
    session: (
      server: 'games',
      age: const Duration(minutes: 53, seconds: 41),
      pace: 9.6,
    ),
  ),
  'appearance': _shot(AppRoutes.appearance, accent: AccentPreset.violet),
};

void main() {
  late ProviderContainer container;
  late FakeTunnelChannel channel;
  late FakeDesktopWindow window;
  late FakeDesktopTray tray;

  setUpAll(loadDesignFonts);

  Future<void> furnish() async {
    final servers = container.read(serversControllerProvider.notifier);
    for (final (id, name, host, icon, _) in _ownServers) {
      final json =
          (id == 'tokyo'
                ? twoContainerServerJson(
                    name: name,
                    host: host,
                    defaultContainer: 'amnezia-xray',
                  )
                : amneziaServerJson(name: name, host: host))
            ..addAll({
              if (id != 'travel') ...{'userName': 'root', 'password': 'secret'},
            });
      await servers.add(decodeServer(id: id, json: json));
      await servers.setIcon(id, icon);
    }
    for (final (name, symbol, members) in [
      (_in('Family', 'Семья'), IconSymbol.family, ['parents', 'games']),
    ]) {
      if (await servers.createGroup(name, serverId: members.first) case Success(
        value: final id,
      )) {
        for (final (index, member) in members.indexed.skip(1)) {
          await servers.moveServer(member, (groupId: id, index: index));
        }
        await servers.setGroupIcon(id, SymbolIcon(symbol));
      }
    }
    await servers.settleSubscription(
      ServerGroup(
        id: _subscription,
        name: 'Nebula',
        source: SubscriptionSource(
          url: 'https://nebula.example/sub',
          arrival: SubscriptionArrival(
            usage: SubscriptionUsage(
              download: 34 << 30,
              total: 100 << 30,
              expire: DateTime(2027, 6),
            ),
            updatedAt: DateTime(2026, 12, 27),
          ),
        ),
      ),
      [
        for (final (id, name, host, _, _) in _bought)
          decodeServer(
            id: id,
            json: amneziaServerJson(name: name, host: host),
          ),
      ],
    );
    await servers.setGroupIcon(
      _subscription,
      const SymbolIcon(IconSymbol.rocket),
    );
    for (final (id, _, _, flag, _) in _bought) {
      await servers.setIcon(id, FlagIcon(flag));
    }
    await servers.activate('amsterdam');
  }

  setUp(() async {
    WidgetsApp.debugAllowBannerOverride = false;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    window = FakeDesktopWindow();
    tray = FakeDesktopTray();
    final session = FakeSshSession()
      ..answerEach('for s in', [servedAnswer])
      ..answer(
        'docker ps -a',
        stdout: 'amnezia-awg\tUp 3 weeks\t0.0.0.0:55424->55424/udp\n',
      );
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestStores(localCopies: InMemorySecureStore()).overrides,
        ...TestService(channel: channel).overrides,
        desktopWindowProvider.overrideWithValue(window),
        desktopTrayProvider.overrideWithValue(tray),
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(
          ({required hostName, required credentials, checkHostKey}) async =>
              session,
        ),
        probeRunnerProvider.overrideWithValue((target, {until}) async {
          final answers = {
            for (final (_, _, host, _, answer) in _ownServers) host: answer,
            for (final (_, _, host, _, answer) in _bought) host: answer,
          };
          return switch (target) {
            HandshakeTarget(:final host) when answers.containsKey(host) =>
              ProbeAnswered(Duration(milliseconds: answers[host] ?? 0)),
            _ => const ProbeAnswered(Duration(milliseconds: 164)),
          };
        }),
      ],
    );
    await furnish();
  });

  tearDown(() async {
    WidgetsApp.debugAllowBannerOverride = true;
    container.dispose();
    await channel.dispose();
    await window.dispose();
    await tray.dispose();
  });

  Future<void> rest(WidgetTester tester) async {
    for (var round = 0; round < 3; round++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      for (var frame = 0; frame < 8; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }
  }

  Future<void> goLive(WidgetTester tester, _Session session) async {
    unawaited(
      container
          .read(serversControllerProvider.notifier)
          .activate(session.server),
    );
    await rest(tester);
    channel.emitStatus(ConnectionStatus.connected, connectedFor: session.age);
    await tester.pump(const Duration(milliseconds: 100));
    var received = (session.age.inSeconds * session.pace * 60 * 1024).round();
    var sent = received ~/ 14;
    for (var second = 0; second < 64; second++) {
      final wave =
          1.4 +
          math.sin(second / 5 + session.pace) * 0.6 +
          math.sin(second / 1.7 * session.pace) * 0.35 +
          math.sin(second * 2.3) * 0.25;
      received += (wave * session.pace * (1 << 20)).round();
      sent += (wave * session.pace * 60 * 1024).round();
      channel.emitStatistics(
        receivedBytes: received,
        sentBytes: sent,
        bypassReceivedBytes: received ~/ 9,
        bypassSentBytes: sent ~/ 7,
        sampledAt: Duration(seconds: 1000 + second),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  for (final MapEntry(key: name, value: shot) in _shots.entries) {
    testWidgets(name, (tester) async {
      await container
          .read(themeModeControllerProvider.notifier)
          .select(_light ? ThemeMode.light : ThemeMode.dark);
      await container
          .read(accentControllerProvider.notifier)
          .select(shot.accent.settings);
      const locale = Locale(_language);
      tester.platformDispatcher.localeTestValue = locale;
      tester.platformDispatcher.localesTestValue = const [locale];
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = shot.size * 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      final scope = shot.overrides.isEmpty
          ? container
          : ProviderContainer(parent: container, overrides: shot.overrides);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: VerqisApp(desktopShell: shot.size == _desktop),
        ),
      );
      await rest(tester);
      if (shot.dress case final dress?) {
        var done = false;
        unawaited(dress(scope).whenComplete(() => done = true));
        for (var round = 0; !done && round < 200; round++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(done, isTrue, reason: 'the look of $name did not settle');
      }
      if (shot.session case final session?) await goLive(tester, session);
      scope.read(routerProvider).go(shot.route);
      await rest(tester);
      if (shot.open case final open?) {
        await open(tester);
        await rest(tester);
      }
      await expectLater(
        find.byType(VerqisApp),
        matchesGoldenFile('../build/readme/$_language-$designTheme/$name.png'),
      );
      if (shot.session != null) {
        channel.emitStatus(ConnectionStatus.disconnected);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpWidget(const SizedBox.shrink());
      if (scope != container) scope.dispose();
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
