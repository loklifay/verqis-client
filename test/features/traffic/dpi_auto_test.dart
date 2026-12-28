import 'package:verqis_client/domain/traffic/dpi_auto_name.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/traffic/dpi_presets.dart';
import 'package:verqis_client/domain/network/trusted_network.dart';
import 'package:verqis_client/features/networks/trusted_networks_providers.dart';
import 'package:verqis_client/features/settings/settings_providers.dart';
import 'package:verqis_client/features/traffic/dpi_auto_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../data/tunnel/fake_tunnel_channel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late SharedPreferencesWithCache preferences;
  late FakeTunnelChannel channel;

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    channel = FakeTunnelChannel();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        tunnelChannelProvider.overrideWithValue(channel),
      ],
    );
  });

  tearDown(() => container.dispose());

  DpiAutoNamesController controller() =>
      container.read(dpiAutoNamesControllerProvider.notifier);

  List<String> names() => [
    for (final learned in container.read(dpiAutoNamesControllerProvider))
      learned.name,
  ];

  List<DpiAutoName> learned() => container.read(dpiAutoNamesControllerProvider);

  test('a name a session learned outlives it', () async {
    await controller().observe(const ['blocked.example']);

    expect(names(), ['blocked.example']);
    expect(
      preferences.getStringList(dpiAutoNamesKey),
      ['blocked.example	0'],
      reason:
          'the router forgets the list with the session; this is what does not',
    );
  });

  test('the same list arriving again writes nothing', () async {
    await controller().observe(const ['blocked.example']);
    await controller().observe(const ['blocked.example']);

    expect(names(), ['blocked.example']);
  });

  test('what the session added is kept in the order it was learned', () async {
    await controller().observe(const ['first.example']);
    await controller().observe(const ['first.example', 'second.example']);

    expect(names(), ['first.example', 'second.example']);
  });

  test('clearing empties the list here and in the running session', () async {
    await controller().observe(const ['blocked.example']);

    await controller().clear();

    expect(names(), isEmpty);
    expect(preferences.getStringList(dpiAutoNamesKey), isEmpty);
    expect(
      channel.autoBypassClears,
      1,
      reason: 'a list cleared on screen has to stop being written at once',
    );
  });

  test('one name can be taken out and the rest stay', () async {
    await controller().observe(const ['first.example', 'second.example']);

    await controller().forget('first.example');

    expect(names(), ['second.example']);
    expect(preferences.getStringList(dpiAutoNamesKey), ['second.example	0']);
    expect(channel.autoBypassForgotten, [
      'first.example',
    ], reason: 'a name taken out on screen has to stop being written at once');
    expect(
      channel.autoBypassClears,
      0,
      reason: 'the names that stay go on being written in the session',
    );
  });

  test('a name taken out comes back to its place', () async {
    await controller().observe(const [
      'first.example',
      'second.example',
      'third.example',
    ]);

    final forgotten = await controller().forget('second.example');
    if (forgotten == null) fail('the name was held');
    await controller().restore(forgotten);

    expect(names(), ['first.example', 'second.example', 'third.example']);
    expect(preferences.getStringList(dpiAutoNamesKey), [
      'first.example	0',
      'second.example	0',
      'third.example	0',
    ]);
  });

  test('a report read before the session forgot a name does not bring it '
      'back', () async {
    await controller().observe(const ['first.example', 'second.example']);

    await controller().forget('first.example');
    await controller().observe(const ['first.example', 'second.example']);

    expect(names(), ['second.example']);
  });

  test('taking out a name nobody learned changes nothing', () async {
    await controller().observe(const ['blocked.example']);

    await controller().forget('other.example');

    expect(names(), ['blocked.example']);
    expect(channel.autoBypassClears, 0);
  });

  test('clearing an empty list still reaches the session', () async {
    await controller().clear();

    expect(channel.autoBypassClears, 1);
  });

  test('the list stops growing at its bound', () async {
    await controller().observe([
      for (var index = 0; index < dpiAutoNamesLimit + 8; index++)
        'name$index.example',
    ]);

    expect(names(), hasLength(dpiAutoNamesLimit));
    expect(names().first, 'name0.example');
  });

  test('a name that moved up a set replaces the one that was held', () async {
    await controller().observe(const ['blocked.example	0']);
    await controller().observe(const ['blocked.example	2']);

    expect(learned(), [const DpiAutoName('blocked.example', rung: 2)]);
    expect(
      [
        for (final line
            in preferences.getStringList(dpiAutoNamesKey) ?? const <String>[])
          DpiAutoName.parse(line),
      ],
      [const DpiAutoName('blocked.example', rung: 2)],
      reason: 'a climb finished today must not start again from the bottom',
    );
    expect(
      learned().single.climbedAt,
      isNotNull,
      reason: 'when it climbed is what lets it come down a day later',
    );
  });

  test(
    'a freeze marks the name where it stands, and goes as it came',
    () async {
      await controller().observe(const [
        'frozen.example\t0\t\t\t\t4t\tsilence',
      ]);
      await controller().observe(const [
        'frozen.example\t0\t\t\t\t4t\tsilence\tfrozen',
      ]);

      expect(learned().single.frozen, isTrue);
      expect(
        learned().single.climbedAt,
        isNull,
        reason: 'a freeze is no climb',
      );
      expect(preferences.getStringList(dpiAutoNamesKey), [
        'frozen.example\t0\t\t\t\t4t\tsilence\tfrozen',
      ]);

      await controller().observe(const [
        'frozen.example\t0\t\t\t\t4t\tsilence',
      ]);

      expect(learned().single.frozen, isFalse);
    },
  );

  test('a climb notes the network it happened on', () async {
    const home = NetworkFingerprint(
      transport: NetworkTransport.wifi,
      subnet: '192.168.0.0/24',
      gateway: '192.168.0.1',
    );
    container.dispose();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        tunnelChannelProvider.overrideWithValue(channel),
        currentNetworkProvider.overrideWith(
          (ref) async =>
              (fingerprint: home, name: null, metered: false, routerMac: null),
        ),
      ],
    );

    await controller().observe(const ['blocked.example\t2']);

    expect(learned().single.network, home.toString());
    expect(
      DpiAutoName.parse(
        (preferences.getStringList(dpiAutoNamesKey) ?? const <String>[]).single,
      ).network,
      home.toString(),
    );
  });

  test(
    'each network keeps the rungs learned on it until the name goes',
    () async {
      const home = NetworkFingerprint(
        transport: NetworkTransport.wifi,
        subnet: '192.168.0.0/24',
        gateway: '192.168.0.1',
      );
      const mobile = NetworkFingerprint(transport: NetworkTransport.cellular);
      var here = home;
      container.dispose();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          tunnelChannelProvider.overrideWithValue(channel),
          currentNetworkProvider.overrideWith(
            (ref) async => (
              fingerprint: here,
              name: null,
              metered: false,
              routerMac: null,
            ),
          ),
        ],
      );

      await controller().observe(const ['blocked.example	-1', 'other.example']);
      here = mobile;
      await controller().observe(const ['blocked.example	2', 'other.example']);

      Map<NetworkFingerprint, List<String>> table() => {
        for (final entry
            in container.read(dpiNetworkRungsControllerProvider).networks)
          entry.network: [
            for (final name in entry.names) '${name.name} ${name.rung}',
          ],
      };
      expect(table(), {
        mobile: ['blocked.example 2'],
        home: ['blocked.example -1', 'other.example 0'],
      });
      expect(preferences.getStringList(dpiNetworkRungsKey), hasLength(2));

      await controller().forget('blocked.example');

      expect(table(), {
        home: ['other.example 0'],
      });
    },
  );

  test('the paths of one name are learned apart', () async {
    await controller().observe(const [
      'split.example\t0\t\t\t\t4t\tsilence',
      'split.example\t1\t\t\t\t6t\tsilence',
    ]);
    await controller().observe(const [
      'split.example\t0\t\t\t\t4t\tsilence',
      'split.example\t2\t\t\t\t6t\trace',
    ]);

    expect(learned(), [
      const DpiAutoName('split.example', path: '4t'),
      const DpiAutoName('split.example', rung: 2, path: '6t'),
    ], reason: 'a climb over IPv6 must not move what IPv4 learned');
    expect(learned().last.source, 'race');
    expect(learned().first.climbedAt, isNull, reason: 'IPv4 never climbed');
  });

  test(
    'a name kept without a path comes back as a hint for both families',
    () async {
      await preferences.setStringList(dpiAutoNamesKey, const [
        'old.example\t2',
      ]);
      container.invalidate(dpiAutoNamesControllerProvider);

      expect(learned(), [
        const DpiAutoName('old.example', rung: 2, path: '4t'),
        const DpiAutoName('old.example', rung: 2, path: '6t'),
      ]);
      expect({for (final name in learned()) name.source}, {dpiHintSource});
    },
  );

  test('a name with no rung on it is read as the first set', () async {
    await controller().observe(const ['blocked.example']);

    expect(learned(), [const DpiAutoName('blocked.example')]);
  });

  test('a climbed name keeps to its strategy when a probe reorders the '
      'climb', () async {
    final ready = dpiClimbOf(const []);
    await controller().observe(const ['blocked.example	2']);
    expect(learned().single.strategy, dpiClimbMarks(ready)[2]);

    await container.read(dpiClimbOrderControllerProvider.notifier).set([
      ready[2],
      ready[0],
      ready[1],
    ]);
    final climbedAt = learned().single.climbedAt;
    await controller().observe(const ['blocked.example	0']);

    expect(
      learned().single.climbedAt,
      climbedAt,
      reason: 'the session reported the same strategy on its new rung',
    );
  });
}
