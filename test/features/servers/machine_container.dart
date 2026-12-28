import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';

import '../../data/desktop/test_service.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/test_stores.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';

/// The app's providers with everything in memory and every login answered by
/// [connect], or by [session] without one. Released with the test, a [channel]
/// handed in as well.
Future<ProviderContainer> machineContainer(
  FakeSshSession session, {
  SshConnect? connect,
  FakeTunnelChannel? channel,
  TestStores? stores,
  SshSessionPool? pool,
  List<Override> overrides = const [],
}) async {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  final preferences = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(
      allowList: appPreferenceKeys,
    ),
  );
  final tunnel = channel ?? FakeTunnelChannel();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      ...TestService(channel: tunnel).overrides,
      ...(stores ?? TestStores()).overrides,
      sshSessionPoolProvider.overrideWithValue(
        pool ?? SshSessionPool(idle: Duration.zero),
      ),
      sshConnectProvider.overrideWithValue(
        connect ??
            ({
              required String hostName,
              required credentials,
              checkHostKey,
            }) async => session,
      ),
      ...overrides,
    ],
  );
  addTearDown(() async {
    container.dispose();
    await tunnel.dispose();
  });
  return container;
}
