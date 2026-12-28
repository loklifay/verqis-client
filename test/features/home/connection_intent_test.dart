import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/tunnel/knock.dart';
import 'package:verqis_client/data/tunnel/tunnel_channel_provider.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/features/home/connection_providers.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// The knock is the one step before a tunnel that waits on the network.
Map<String, Object?> _serverThatKnocks() => <String, Object?>{
  ...amneziaServerJson(),
  'send_payload': <Object?>[
    <String, Object?>{
      'endpoint': '198.51.100.9:1234',
      'protocol': 'udp',
      'payload': '<b 0xdeadbeef>',
    },
  ],
  'knockAllowed': true,
};

final class _Harness {
  _Harness(this.container, this.channel, this.knocking);

  final ProviderContainer container;
  final FakeTunnelChannel channel;

  /// Holds the knock open: the window a stop slips through.
  final Completer<void> knocking;

  ConnectionStateController get tunnel =>
      container.read(connectionStateControllerProvider.notifier);

  Future<void> addServer() => container
      .read(serversControllerProvider.notifier)
      .add(decodeServer(id: 'a', json: _serverThatKnocks()));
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
  final knocking = Completer<void>();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      tunnelChannelProvider.overrideWithValue(channel),
      ...TestStores().overrides,
      knockRunnerProvider.overrideWithValue((knock) async {
        await knocking.future;
        return const <KnockOutcome>[];
      }),
    ],
  );
  container.read(connectionStateControllerProvider);
  try {
    await body(_Harness(container, channel, knocking));
  } finally {
    container.dispose();
    await channel.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'a stop sent while the knock is in the air takes the raise with it',
    (tester) => _withHarness((harness) async {
      await harness.addServer();
      final raising = harness.tunnel.connect();
      await tester.pump();

      await harness.tunnel.disconnect();
      harness.knocking.complete();
      await raising;
      await tester.pump();

      expect(
        harness.channel.startedWith,
        isEmpty,
        reason: 'the tunnel came up after it was asked to go down',
      );
      expect(harness.channel.stopCalls, 1);
    }),
  );

  testWidgets(
    'a server chosen while the knock is in the air is the only one raised',
    (tester) => _withHarness((harness) async {
      harness.container.listen(connectionStateControllerProvider, (_, _) {});
      final servers = harness.container.read(
        serversControllerProvider.notifier,
      );
      await harness.addServer();
      await servers.add(decodeServer(id: 'b', json: amneziaServerJson()));
      await servers.activate('a');
      await tester.pump();
      final raising = harness.tunnel.connect();
      await tester.pump();

      await servers.activate('b');
      harness.container.read(activeServerProvider);
      await tester.pump(const Duration(milliseconds: 1));
      expect(harness.channel.stopCalls, 1);
      harness.channel
        ..startFailure = const TunnelFailure(TunnelFailureReason.startFailed)
        ..emitStatus(ConnectionStatus.disconnected);
      harness.knocking.complete();
      await raising;
      for (var turn = 0; turn < 10; turn++) {
        await tester.pump(const Duration(milliseconds: 1));
      }

      expect(
        harness.channel.startedWith.map((config) => config['sessionServerId']),
        ['b'],
      );
    }),
  );

  testWidgets(
    'the next connection after a stop still goes up',
    (tester) => _withHarness((harness) async {
      await harness.addServer();
      final raising = harness.tunnel.connect();
      await tester.pump();
      await harness.tunnel.disconnect();
      harness.knocking.complete();
      await raising;
      await tester.pump();

      harness.channel.emitStatus(ConnectionStatus.disconnected);
      await tester.pump();
      await harness.tunnel.connect();
      await tester.pump();

      expect(
        harness.channel.startedWith,
        hasLength(1),
        reason: 'the intent stayed claimed and nothing could be raised again',
      );
    }),
  );

  testWidgets(
    'a second tap on connect is one intent, not two',
    (tester) => _withHarness((harness) async {
      await harness.addServer();
      final first = harness.tunnel.connect();
      final second = harness.tunnel.connect();
      await tester.pump();
      harness.knocking.complete();
      await Future.wait(<Future<void>>[first, second]);
      await tester.pump();

      expect(harness.channel.startedWith, hasLength(1));
    }),
  );
}
