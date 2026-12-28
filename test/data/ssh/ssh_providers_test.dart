import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/settings/preference_keys.dart';
import 'package:verqis_client/data/ssh/dart_ssh_session.dart';
import 'package:verqis_client/data/ssh/known_hosts.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/domain/server/server.dart';

import '../storage/in_memory_secure_store.dart';

/// Keeps the first line a client sends, its banner, and hangs up.
Future<(ServerSocket, Future<String>)> _bannerServer() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final banner = Completer<String>();
  server.listen((socket) {
    final received = StringBuffer();
    socket.listen((data) {
      received.write(String.fromCharCodes(data));
      final end = received.toString().indexOf('\r\n');
      if (end < 0 || banner.isCompleted) return;
      banner.complete(received.toString().substring(0, end));
      socket.destroy();
    }, onError: (Object _) {});
  });
  return (server, banner.future);
}

void main() {
  late ServerSocket server;
  late Future<String> banner;

  setUp(() async => (server, banner) = await _bannerServer());

  tearDown(() async => server.close());

  Future<ProviderContainer> containerWith(Map<String, Object> stored) async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.withData(stored);
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> connect(ProviderContainer container) => expectLater(
    container.read(sshConnectProvider)(
      hostName: server.address.address,
      credentials: ServerCredentials(
        userName: 'user',
        secretData: 'password',
        port: server.port,
      ),
    ),
    throwsA(isA<SshFailure>()),
  );

  test('the stored choice decides what the next connection presents', () async {
    final container = await containerWith({sshAsOpenSshKey: true});
    await connect(container);
    expect(await banner, 'SSH-2.0-OpenSSH_10.0p2 Debian-7+deb13u4');
  });

  test('without a choice the connection is plain dartssh2', () async {
    final container = await containerWith({});
    await connect(container);
    expect(await banner, 'SSH-2.0-DartSSH_2.0');
  });

  group('changing an expired password', () {
    const bastion = ServerCredentials(userName: 'jump', secretData: 'old-jump');
    const credentials = ServerCredentials(
      userName: 'root',
      secretData: 'server-password',
      jumpHost: SshJumpHost(hostName: 'bastion.example', credentials: bastion),
    );
    late List<(String, ServerCredentials, String?)> changes;

    Future<void> change({
      required String hostName,
      required ServerCredentials credentials,
      required String newPassword,
      String? currentPassword,
      HostKeyCheck? checkHostKey,
    }) async => changes.add((hostName, credentials, currentPassword));

    setUp(() => changes = []);

    test('of the jump host is changed there and kept there', () async {
      final changed = await changeServerPassword(
        change: change,
        knownHosts: KnownHostsRepository(InMemorySecureStore()),
        hostName: 'server.example',
        credentials: credentials,
        newPassword: 'new-jump',
        holder: PasswordHolder.jumpHost,
      );

      expect(changes.single.$1, 'bastion.example');
      expect(changes.single.$2, bastion);
      expect(
        changed,
        isA<Success<ServerCredentials>>().having(
          (success) => success.value,
          'value',
          const ServerCredentials(
            userName: 'root',
            secretData: 'server-password',
            jumpHost: SshJumpHost(
              hostName: 'bastion.example',
              credentials: ServerCredentials(
                userName: 'jump',
                secretData: 'new-jump',
              ),
            ),
          ),
        ),
      );
    });

    test('of an account signed in by key leaves the key in place', () async {
      const keyed = ServerCredentials(
        userName: 'admin',
        secretData:
            '-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n'
            '-----END OPENSSH PRIVATE KEY-----\n',
      );

      final changed = await changeServerPassword(
        change: change,
        knownHosts: KnownHostsRepository(InMemorySecureStore()),
        hostName: 'server.example',
        credentials: keyed,
        newPassword: 'new-password',
        currentPassword: 'old-password',
      );

      expect(asksCurrentPassword(keyed), isTrue);
      expect(changes.single.$3, 'old-password');
      expect(
        changed,
        isA<Success<ServerCredentials>>().having(
          (success) => success.value,
          'value',
          keyed,
        ),
      );
    });
  });
}
