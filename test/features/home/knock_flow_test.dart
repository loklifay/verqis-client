import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/tunnel/knock.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/server/knock.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

Map<String, Object?> _serverWithKnock({bool allowed = false}) =>
    <String, Object?>{
      ...amneziaServerJson(),
      'send_payload': <Object?>[
        <String, Object?>{
          'endpoint': '198.51.100.9:1234',
          'protocol': 'udp',
          'payload': '<b 0xdeadbeef>',
        },
      ],
      if (allowed) 'knockAllowed': true,
    };

final class _Harness {
  _Harness(this.container, this.channel, this.knocks, this.startedFirst);

  final ProviderContainer container;
  final FakeTunnelChannel channel;
  final List<ServerKnock> knocks;

  /// Whether the tunnel had already been asked to start when the knock ran.
  final List<bool> startedFirst;

  Future<void> addServer(Map<String, Object?> json) => container
      .read(serversControllerProvider.notifier)
      .add(decodeServer(id: 'a', json: json));

  Future<void> connect() =>
      container.read(connectionStateControllerProvider.notifier).connect();
}

Future<void> _withHarness(Future<void> Function(_Harness harness) body) async {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  final preferences = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(
      allowList: appPreferenceKeys,
    ),
  );
  final channel = FakeTunnelChannel();
  final knocks = <ServerKnock>[];
  final startedFirst = <bool>[];
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      tunnelChannelProvider.overrideWithValue(channel),
      ...TestStores().overrides,
      knockRunnerProvider.overrideWithValue((knock) async {
        knocks.add(knock);
        startedFirst.add(channel.startedWith.isNotEmpty);
        return const <KnockOutcome>[];
      }),
    ],
  );
  container.read(connectionStateControllerProvider);
  try {
    await body(_Harness(container, channel, knocks, startedFirst));
  } finally {
    container.dispose();
    await channel.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'an allowed knock is sent, and before the tunnel is asked for',
    (tester) => _withHarness((harness) async {
      await harness.addServer(_serverWithKnock(allowed: true));
      await harness.connect();
      await tester.pump();

      expect(harness.knocks, hasLength(1));
      expect(harness.knocks.single.entries.single.port, 1234);
      expect(
        harness.startedFirst.single,
        isFalse,
        reason: 'the point of a knock is that it arrives first',
      );
      expect(harness.channel.startedWith, hasLength(1));
    }),
  );

  testWidgets(
    'a knock nobody agreed to is not sent, and the tunnel still goes up',
    (tester) => _withHarness((harness) async {
      await harness.addServer(_serverWithKnock());
      await harness.connect();
      await tester.pump();

      expect(harness.knocks, isEmpty);
      expect(harness.channel.startedWith, hasLength(1));
    }),
  );

  testWidgets(
    'a server that asks for nothing knocks on nothing',
    (tester) => _withHarness((harness) async {
      await harness.addServer(amneziaServerJson());
      await harness.connect();
      await tester.pump();

      expect(harness.knocks, isEmpty);
      expect(harness.channel.startedWith, hasLength(1));
    }),
  );
}
