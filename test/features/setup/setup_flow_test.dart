import 'dart:async';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/awg_generator.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/install_record.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/install/install_step.dart';
import 'package:verqis_client/data/ssh/container_runtime.dart';
import 'package:verqis_client/data/ssh/private_key.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/data/storage/secure_store.dart';
import 'package:verqis_client/domain/connection/connection_state.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/setup/setup_providers.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_choice.dart';
import 'package:verqis_client/shared/widgets/install_bubble.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:verqis_client/shared/widgets/private_cover.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/config/config_fixtures.dart';
import '../../data/desktop/test_service.dart';
import '../../data/premium/fake_gateway_transport.dart';
import '../../data/storage/test_stores.dart';
import '../../data/ssh/closed_key_fixture.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/install/recording_install_foreground.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';
import '../wait_for.dart';

/// What only `install_docker.sh` says, so the fake answers that script by it.
const String _installsDocker = 'Container runtime service not running';

const String _serverPublicKey = 'c2VydmVyUHVibGljS2V5MDAwMDAwMDAwMDAwMDAwMD0=';
const String _presharedKey = 'cHJlc2hhcmVkS2V5MDAwMDAwMDAwMDAwMDAwMDAwMDA9';

/// `rootBundle` caches each asset's future in the zone of the test that loaded
/// it, hence `rootBundle.clear()` in `setUp`.
void main() {
  late FakeTunnelChannel channel;
  late TestStores stores;
  late FakeSshSession session;
  late ProviderContainer container;
  late RecordingInstallForeground foreground;
  late SharedPreferencesWithCache preferences;
  late int connections;
  AppFailure? connectFailure;
  String? changedTo;

  /// The key the server shows, put to the check as the transport would.
  ({String algorithm, String fingerprint})? shownKey;

  /// The credentials the last session was opened with.
  ServerCredentials? dialled;
  String? dialledHost;

  setUp(() async {
    rootBundle.clear();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    stores = TestStores();
    connections = 0;
    connectFailure = null;
    changedTo = null;
    shownKey = null;

    foreground = RecordingInstallForeground();
    session = FakeSshSession();
    // A machine that can raise an interface, or the install stops at the TUN probe.
    session.answer('modprobe tun', stdout: 'tun=yes\nvirt=kvm\n');
    session.containerFiles['/opt/amnezia/awg/wireguard_server_public_key.key'] =
        _serverPublicKey;
    session.containerFiles['/opt/amnezia/awg/wireguard_psk.key'] =
        _presharedKey;

    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        installForegroundProvider.overrideWithValue(foreground),
        ...TestService(channel: channel).overrides,
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...stores.overrides,
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(({
          required String hostName,
          required credentials,
          checkHostKey,
        }) async {
          connections++;
          dialled = credentials;
          dialledHost = hostName;
          if ((shownKey, checkHostKey) case (final key?, final check?)) {
            if (!await check.admit(hostName, key.algorithm, key.fingerprint)) {
              throw const SshFailure(SshFailureReason.hostKeyRejected);
            }
          }
          final failure = connectFailure;
          if (failure != null) throw failure;
          return session;
        }),
        sshChangePasswordProvider.overrideWithValue(({
          required String hostName,
          required credentials,
          required newPassword,
          currentPassword,
          checkHostKey,
        }) async {
          changedTo = newPassword;
          connectFailure = null;
        }),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> go(WidgetTester tester, String location) async {
    container.read(routerProvider).go(location);
    await tester.pumpAndSettle();
  }

  /// Real event-loop turns: the work reads assets and talks to a fake server.
  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
  }

  Future<void> tapRow(WidgetTester tester, String title) async {
    await tester.ensureVisible(find.text(title));
    await tester.tap(find.text(title));
    await settle(tester);
  }

  Future<void> tapButton(WidgetTester tester, String label) async {
    final button = find.widgetWithText(AppButton, label).first;
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await settle(tester);
  }

  /// The install screen animates its current step forever.
  Future<void> runInstall(WidgetTester tester) async {
    for (var attempt = 0; attempt < 60; attempt++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      final progress = container.read(installControllerProvider).progress;
      if (progress is! InstallRunning && progress is! InstallPending) break;
    }
    await tester.pump();
  }

  Future<void> fillCredentials(WidgetTester tester) async {
    await tester.enterText(
      find.widgetWithText(AppTextField, 'Address').first,
      '203.0.113.10',
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(AppTextField, 'Password or private key').first,
      'secret',
    );
    await tester.pumpAndSettle();
  }

  Server storedServer({String hostName = '203.0.113.10'}) => Server(
    id: 'stored',
    name: 'My server',
    hostName: hostName,
    containers: const [
      ContainerConfig(
        containerName: 'amnezia-awg',
        protocolConfig: AwgProtocolConfig(server: {}, client: {}),
      ),
    ],
    defaultContainerName: 'amnezia-awg',
    credentials: const ServerCredentials(
      userName: 'root',
      secretData: 'secret',
    ),
  );

  void seedServer(Server server) => stores.servers = InMemorySecureStore(
    entries: <String, Object?>{
      StorageKeys.serversList: [
        {
          ...encodeServer(server, includeCredentials: true),
          storedServerIdKey: server.id,
        },
      ],
      StorageKeys.defaultServerId: server.id,
    },
  );

  group('the wizard', () {
    testWidgets('adding a server starts with the choice of source', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.servers);

      await tapButton(tester, 'Add server');

      expect(find.text('Deploy a server'), findsOneWidget);
      expect(find.text('A key, a link or a subscription'), findsOneWidget);
    });

    testWidgets(
      'a build without the gateway key neither offers nor reads Premium',
      (tester) async {
        await pumpApp(tester);
        await go(tester, AppRoutes.setupSource);

        expect(find.text('Amnezia Premium'), findsNothing);

        await tester.enterText(find.byType(AppTextField).first, premiumKey);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();

        expect(find.text('Read as an Amnezia Premium key'), findsNothing);

        await tapButton(tester, 'Continue');

        expect(
          find.text('Amnezia subscription configurations are not supported.'),
          findsOneWidget,
        );
      },
    );

    testWidgets('one field reads what is pasted for what it is', (
      tester,
    ) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.getData') {
              return <String, Object?>{
                'text': 'https://panel.example/sub/token',
              };
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await pumpApp(tester);
      await go(tester, AppRoutes.setupSource);

      await tester.tap(find.text('Paste'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(find.text('Read as a subscription'), findsOneWidget);
    });

    testWidgets('a protocol does not borrow the description of another', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupProtocols);

      expect(find.text('XRay'), findsOneWidget);
      expect(
        find.text('Plain WireGuard: faster, and recognizable as a VPN.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('it goes through where UDP is cut'),
        findsOneWidget,
      );
    });

    testWidgets('the streamer mode covers the field the key is pasted into', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);
      expect(find.byType(PrivateCover), findsNothing);

      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await tester.pumpAndSettle();

      expect(find.byType(PrivateCover), findsOneWidget);
    });

    testWidgets('the streamer mode covers the address a config is called by', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupSource);
      await tester.enterText(find.byType(AppTextField).first, wireGuardConf);
      await tester.pumpAndSettle();
      expect(find.text('Read as a config: 203.0.113.10'), findsOneWidget);

      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await tester.pumpAndSettle();

      expect(find.textContaining('Read as a config'), findsOneWidget);
      expect(find.textContaining('Read as a config: 203'), findsNothing);
    });

    testWidgets('every step fits a narrow phone at double text size', (
      tester,
    ) async {
      await pumpApp(tester);
      tester.view.physicalSize = const Size(360, 800);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      for (final route in [
        AppRoutes.setupSource,
        AppRoutes.setupCredentials,
        AppRoutes.setupProtocols,
      ]) {
        await go(tester, route);
        expect(tester.takeException(), isNull, reason: route);
      }
      await tapButton(tester, 'Next');
      expect(find.text('Obfuscation'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('an empty address is not taken for a server in the list', (
      tester,
    ) async {
      seedServer(storedServer(hostName: ''));
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      expect(
        find.text('A server with this address is already in the list.'),
        findsNothing,
      );
    });

    testWidgets('a refused password is explained under the field', (
      tester,
    ) async {
      connectFailure = const SshFailure(SshFailureReason.authentication);
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');

      expect(
        find.text('Could not sign in. Check the login and the password.'),
        findsOneWidget,
      );
      expect(find.text('Protocol'), findsNothing);
    });

    testWidgets('a changed host key offers to forget the old one', (
      tester,
    ) async {
      connectFailure = const SshFailure(SshFailureReason.hostKeyRejected);
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');

      expect(find.text('Forget the old key'), findsOneWidget);
    });

    testWidgets('a new server is let in only once its key is held to trust', (
      tester,
    ) async {
      shownKey = (
        algorithm: 'rsa-sha2-512',
        fingerprint: 'SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s',
      );
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');

      expect(find.text('This server is new here'), findsOneWidget);
      expect(find.text('RSA key, SHA256'), findsOneWidget);
      expect(
        find.text('uNiV ztks CsDh cc0u 9e8B ujQX VUpK ZIDT MczC vj3t D2s'),
        findsOneWidget,
      );
      expect(
        await container.read(hostFingerprintProvider('203.0.113.10').future),
        isNull,
      );

      await tester.holdToConfirm(find.text('Hold to trust'));
      await settle(tester);

      expect(find.text('Protocol'), findsWidgets);
      container.invalidate(hostFingerprintProvider('203.0.113.10'));
      expect(
        await container.read(hostFingerprintProvider('203.0.113.10').future),
        'SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s',
      );
    });

    testWidgets('an expired password is replaced and the check goes on', (
      tester,
    ) async {
      connectFailure = const SshFailure(SshFailureReason.passwordExpired);
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Set a new password');
      await tester.enterText(
        find.widgetWithText(AppTextField, 'New password'),
        'fresh password',
      );
      await tester.enterText(
        find.widgetWithText(AppTextField, 'New password again'),
        'fresh password',
      );
      await tapButton(tester, 'Change the password');

      expect(changedTo, 'fresh password');
      expect(dialled?.secretData, 'fresh password');
      expect(find.text('Protocol'), findsWidgets);
    });

    testWidgets('the old host key is forgotten only by holding', (
      tester,
    ) async {
      stores.knownHosts = InMemorySecureStore(
        entries: const <String, Object?>{
          StorageKeys.knownHosts: {'203.0.113.10': 'SHA256:abcdef'},
        },
      );
      connectFailure = const SshFailure(SshFailureReason.hostKeyRejected);
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      final forget = find.text('Forget the old key');
      await tester.ensureVisible(forget);
      await tester.pumpAndSettle();

      await tester.tap(forget);
      await settle(tester);
      expect(
        await container.read(hostFingerprintProvider('203.0.113.10').future),
        'SHA256:abcdef',
      );

      await tester.holdToConfirm(forget);
      await settle(tester);

      expect(find.text('The server key has changed'), findsNothing);
      container.invalidate(hostFingerprintProvider('203.0.113.10'));
      expect(
        await container.read(hostFingerprintProvider('203.0.113.10').future),
        isNull,
      );
    });

    testWidgets('a jump host reaches the session and the stored server', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tester.tap(find.text('Jump host'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(AppTextField, 'Jump host address'),
        'bastion.example.com',
      );
      await tester.pumpAndSettle();
      await tapButton(tester, 'Check access');

      expect(dialled!.jumpHost!.hostName, 'bastion.example.com');
      expect(dialled!.jumpHost!.credentials.userName, 'root');

      await tapButton(tester, 'Next');
      await tapButton(tester, 'Install');
      await runInstall(tester);

      final stored = container.read(activeServerProvider)!;
      expect(stored.credentials!.jumpHost!.hostName, 'bastion.example.com');
    });

    testWidgets('an IPv6 address in brackets is dialled bare on its port', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tester.enterText(
        find.widgetWithText(AppTextField, 'Address').first,
        '[2001:db8::1]:2222',
      );
      await tester.pumpAndSettle();
      await tapButton(tester, 'Check access');

      expect(dialledHost, '2001:db8::1');
      expect(dialled!.port, 2222);
    });

    testWidgets('a key closed by a passphrase is opened before anything', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await tester.enterText(
        find.widgetWithText(AppTextField, 'Address').first,
        '203.0.113.10',
      );
      await tester.enterText(
        find.widgetWithText(AppTextField, 'Password or private key').first,
        closedKey,
      );
      await tester.pumpAndSettle();
      await tapButton(tester, 'Check access');
      await tester.enterText(
        find.widgetWithText(AppTextField, 'Passphrase'),
        closedKeyPassphrase,
      );
      await tapButton(tester, 'Apply');
      await waitFor(tester, () => dialled != null);
      await settle(tester);

      expect(isPrivateKey(dialled?.secretData ?? ''), isTrue);
      expect(isEncryptedPrivateKey(dialled?.secretData ?? ''), isFalse);

      await tapButton(tester, 'Next');
      await tapButton(tester, 'Install');
      await runInstall(tester);

      final stored = container.read(activeServerProvider)?.credentials;
      expect(isEncryptedPrivateKey(stored?.secretData ?? closedKey), isFalse);
    });

    testWidgets('a deployed server lands in the list and becomes active', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      expect(find.text('AmneziaWG'), findsWidgets);

      await tapButton(tester, 'Next');
      expect(find.text('Obfuscation'), findsOneWidget);

      await tapButton(tester, 'Install');
      await runInstall(tester);

      final servers = container.read(serversControllerProvider).value!;
      expect(servers.servers, hasLength(1));
      expect(servers.activeServer!.hostName, '203.0.113.10');
      expect(servers.activeServer!.defaultContainer!.isConnectable, isTrue);
      // The credentials check, the install, and the login that proves the key.
      expect(connections, 3);
    });

    testWidgets('a server deployed under a live tunnel is not switched to', (
      tester,
    ) async {
      seedServer(storedServer(hostName: '198.51.100.7'));
      await pumpApp(tester);
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');
      await tapButton(tester, 'Install');
      await runInstall(tester);

      final servers = container.read(serversControllerProvider).value!;
      expect(servers.servers, hasLength(2));
      expect(servers.activeServer!.id, 'stored');
      expect(channel.startedWith, isEmpty);
      expect(find.text('Switch to it'), findsOneWidget);
      // One announcement: the toast that offers the switch says it is ready.
      expect(find.text('The server is ready'), findsOneWidget);
      expect(find.text('Server added'), findsNothing);

      channel.emitStatus(ConnectionStatus.disconnected);
      await settle(tester);
    });

    testWidgets('a deployed server is left walking by a key of its own', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');
      await tapButton(tester, 'Install');
      await runInstall(tester);

      final server = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single;
      expect(server.accessKey, startsWith('ssh-ed25519 '));
      expect(server.credentials!.secretData, contains('OPENSSH PRIVATE KEY'));
      expect(session.commands.join('\n'), contains('authorized_keys'));
    });

    testWidgets('a machine that already serves is added without a choice', (
      tester,
    ) async {
      session.answer(
        'docker ps',
        stdout: 'amnezia-awg2 0.0.0.0:55424->55424/udp\n',
      );
      session.containerFiles['/opt/amnezia/awg/awg0.conf'] =
          '[Interface]\nAddress = 10.8.1.0/24\nListenPort = 55424\n'
          'Jc = 4\nJmin = 10\nJmax = 50\nS1 = 77\nS2 = 120\n'
          'H1 = 1\nH2 = 2\nH3 = 3\nH4 = 4\n';
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      final release = Completer<void>();
      session.hold('authorized_keys', release.future);
      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      expect(find.text('Found on the server'), findsOneWidget);
      expect(find.text('AmneziaWG'), findsOneWidget);

      release.complete();
      await runInstall(tester);

      final server = container.read(activeServerProvider);
      expect(server?.defaultContainer?.containerName, 'amnezia-awg2');
      expect(server?.defaultContainer?.isConnectable, isTrue);
      expect(server?.accessKey, startsWith('ssh-ed25519 '));
      expect(session.scripts.join('\n'), isNot(contains('docker build')));
    });

    testWidgets('a server is added without installing a protocol', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Add without installing');
      await runInstall(tester);

      final server = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single;
      expect(server.hostName, '203.0.113.10');
      expect(server.containers, isEmpty);
      expect(server.accessKey, startsWith('ssh-ed25519 '));
      expect(session.scripts.join('\n'), isNot(contains('docker build')));
    });

    testWidgets('unticking the key leaves the password where it was', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');

      final tile = find.text('Reach the server by a key of its own');
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();

      await tapButton(tester, 'Install');
      await runInstall(tester);

      final server = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single;
      expect(server.accessKey, isNull);
      expect(server.credentials!.secretData, 'secret');
      expect(session.commands.join('\n'), isNot(contains('authorized_keys')));
    });

    /// Android stops serving a backgrounded app's sockets soon after the screen
    /// goes off.
    testWidgets('the process is held for as long as the installation runs', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');
      expect(foreground.held, isFalse);

      await tapButton(tester, 'Install');
      await runInstall(tester);

      expect(foreground.held, isFalse, reason: 'released once it ended');
      expect(foreground.shown.first, (step: 0, steps: 0));
      expect(
        foreground.shown.map((notice) => notice.step),
        containsAllInOrder(<int>[0, 1, 2]),
      );
      expect(foreground.shown.last.steps, greaterThan(1));
    });

    testWidgets('a failure keeps no note for the next launch', (tester) async {
      session.answer(_installsDocker, stdout: 'sh: 1: docker: not found\n');
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');
      await tapButton(tester, 'Install');
      await runInstall(tester);

      expect(foreground.failedWith, isNotNull);
      expect(preferences.getString(installRecordKey), isNull);
    });

    testWidgets('a failure leaves a mark that outlives its screen', (
      tester,
    ) async {
      session.answer(_installsDocker, stdout: 'sh: 1: docker: not found\n');
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');
      await tapButton(tester, 'Install');
      await runInstall(tester);

      final mark = find.descendant(
        of: find.byType(InstallBubble),
        matching: find.byIcon(AppIcons.error),
      );
      expect(mark, findsNothing, reason: 'the screen itself is the mark');

      await go(tester, AppRoutes.home);
      expect(mark, findsOneWidget);

      await tester.tap(mark);
      await tester.pumpAndSettle();
      expect(find.text('The installation stopped'), findsOneWidget);

      await tapButton(tester, 'Close');
      await tester.pumpAndSettle();
      expect(mark, findsNothing);
    });

    testWidgets('the installation is stopped by holding, not by a tap', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);
      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');

      final release = Completer<void>();
      session.hold(RegExp('.'), release.future);
      final install = find.widgetWithText(AppButton, 'Install').first;
      await tester.ensureVisible(install);
      await tester.pump();
      await tester.tap(install);
      for (var frame = 0; frame < 10; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
      }
      final stop = find.text('Stop the installation');
      await tester.ensureVisible(stop);
      await tester.pump();

      await tester.tap(stop);
      await tester.pump();
      expect(container.read(installControllerProvider).isRunning, isTrue);

      await tester.holdToConfirm(stop);
      release.complete();
      await runInstall(tester);

      expect(
        container.read(installControllerProvider).progress,
        isA<InstallCancelled>(),
      );
      expect(find.text('The installation was stopped'), findsOneWidget);
      expect(container.read(serversControllerProvider).value!.servers, isEmpty);
    });

    testWidgets('a step that fails says which one it was', (tester) async {
      session.answer(_installsDocker, stdout: 'sh: 1: docker: not found\n');
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');
      await tapButton(tester, 'Install');
      await runInstall(tester);

      expect(find.text('The installation stopped'), findsOneWidget);
      expect(
        find.textContaining(
          'Installing Docker — There is no Docker on the server.',
        ),
        findsOneWidget,
      );
      expect(container.read(serversControllerProvider).value!.servers, isEmpty);
    });

    testWidgets('the obfuscation is generated, editable and checked', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);
      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');

      expect(find.text('Junk packets'), findsOneWidget);
      expect(find.widgetWithText(AppTextField, 'Jc'), findsNothing);

      await tester.tap(find.text('Junk packets'));
      await settle(tester);
      expect(find.widgetWithText(AppTextField, 'Jc'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(AppTextField, 'Jc').first,
        'five',
      );
      await settle(tester);
      await tapButton(tester, 'Install');

      expect(find.text('A whole number.'), findsOneWidget);
      expect(container.read(serversControllerProvider).value!.servers, isEmpty);

      await tester.enterText(
        find.widgetWithText(AppTextField, 'Jc').first,
        '7',
      );
      await settle(tester);
      await tapButton(tester, 'Install');
      await runInstall(tester);

      final servers = container.read(serversControllerProvider).value!;
      expect(servers.servers, hasLength(1));
      final installed = servers.activeServer!.defaultContainer!.protocolConfig;
      expect(installed.server['Jc'], '7');
    });

    testWidgets('a set built in the generator comes back to the wizard', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);
      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');

      await tapRow(tester, 'Build a set...');
      await tester.tap(
        find.descendant(
          of: find.byType(AppChoiceList<AwgVersion>),
          matching: find.text('2'),
        ),
      );
      await settle(tester);
      await tester.ensureVisible(
        find.widgetWithText(AppButton, 'Use this set'),
      );
      await tapButton(tester, 'Use this set');

      expect(find.text('No server with this protocol.'), findsNothing);
      expect(find.widgetWithText(AppButton, 'Install'), findsOneWidget);
      expect(
        awgVersionOf(container.read(setupControllerProvider).serverParameters),
        AwgVersion.v2,
      );
    });

    testWidgets('a FreeBSD machine is held to what its module takes', (
      tester,
    ) async {
      session.system = HostSystem.freeBsd;
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);
      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');

      await tester.tap(find.text('Sizes and headers'));
      await settle(tester);
      await tester.enterText(
        find.widgetWithText(AppTextField, 'S4').first,
        '200',
      );
      await settle(tester);
      await tester.ensureVisible(find.widgetWithText(AppButton, 'Install'));
      await tapButton(tester, 'Install');

      expect(
        find.text('The FreeBSD kernel module takes no more than 160.'),
        findsOneWidget,
      );
      expect(container.read(serversControllerProvider).value!.servers, isEmpty);
    });

    testWidgets('the engine is said to be compiled where Docker builds it', (
      tester,
    ) async {
      const hint =
          'The AmneziaWG engine is compiled on the server, with the Verqis '
          'fixes.';
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);
      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');
      expect(find.text(hint), findsOneWidget);

      session.system = HostSystem.freeBsd;
      await go(tester, AppRoutes.setupCredentials);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');
      expect(find.text(hint), findsNothing);
    });

    testWidgets('a second protocol folds into the server it belongs to', (
      tester,
    ) async {
      seedServer(storedServer());
      await pumpApp(tester);
      await go(tester, '${AppRoutes.serverDetails}?id=stored');

      session.containerFiles['/opt/amnezia/wireguard/wireguard_server_public_key.key'] =
          _serverPublicKey;
      session.containerFiles['/opt/amnezia/wireguard/wireguard_psk.key'] =
          _presharedKey;
      await tapRow(tester, 'Add a protocol');
      await tester.tap(find.text('WireGuard'));
      await settle(tester);
      await tapButton(tester, 'Next');
      await tapButton(tester, 'Install');
      await runInstall(tester);

      final servers = container.read(serversControllerProvider).value!;
      expect(servers.servers, hasLength(1));
      final server = servers.servers.single;
      expect(server.name, 'My server');
      expect(server.containers.map((entry) => entry.containerName), [
        'amnezia-awg',
        'amnezia-wireguard',
      ]);
      expect(server.defaultContainerName, 'amnezia-wireguard');
      expect(server.defaultContainer!.isConnectable, isTrue);
    });

    testWidgets('a protocol added under a live tunnel is not switched to', (
      tester,
    ) async {
      seedServer(storedServer());
      await pumpApp(tester);
      channel.emitStatus(ConnectionStatus.connected);
      await tester.pump();
      await go(tester, '${AppRoutes.serverDetails}?id=stored');

      session.containerFiles['/opt/amnezia/wireguard/wireguard_server_public_key.key'] =
          _serverPublicKey;
      session.containerFiles['/opt/amnezia/wireguard/wireguard_psk.key'] =
          _presharedKey;
      await tapRow(tester, 'Add a protocol');
      await tester.tap(find.text('WireGuard'));
      await settle(tester);
      await tapButton(tester, 'Next');
      await tapButton(tester, 'Install');
      await runInstall(tester);

      Server stored() =>
          container.read(serversControllerProvider).value!.servers.single;
      expect(stored().containers, hasLength(2));
      expect(stored().defaultContainerName, 'amnezia-awg');
      expect(find.text('The server is ready'), findsOneWidget);

      await tester.tap(find.text('Switch to it'));
      await settle(tester);
      expect(stored().defaultContainerName, 'amnezia-wireguard');

      channel.emitStatus(ConnectionStatus.disconnected);
      await settle(tester);
    });

    testWidgets('AmneziaWG on a server that has it is a second entrance', (
      tester,
    ) async {
      session.containerFiles['/opt/amnezia/awg-alt/wireguard_server_public_key.key'] =
          _serverPublicKey;
      session.containerFiles['/opt/amnezia/awg-alt/wireguard_psk.key'] =
          _presharedKey;
      seedServer(storedServer());
      await pumpApp(tester);
      await go(tester, '${AppRoutes.serverDetails}?id=stored');

      await tapRow(tester, 'Add a protocol');
      expect(
        find.text('A second entrance: its own set, port and subnet'),
        findsOneWidget,
      );
      await tapButton(tester, 'Next');
      await tapButton(tester, 'Install');
      await runInstall(tester);

      final server = container
          .read(serversControllerProvider)
          .value!
          .servers
          .single;
      expect(server.containers.map((entry) => entry.containerName), [
        'amnezia-awg',
        'verqis-awg-alt',
      ]);
      expect(
        server.defaultContainerName,
        'amnezia-awg',
        reason: 'the spare entrance never becomes the default door',
      );
      expect(
        [
          ...session.commands,
          ...session.scripts,
        ].any((command) => command.contains('amnezia-awg2')),
        isFalse,
      );
    });

    testWidgets('a protocol the server already runs is not offered again', (
      tester,
    ) async {
      seedServer(
        storedServer().withContainers(const [
          ContainerConfig(
            containerName: 'verqis-awg-alt',
            protocolConfig: AwgProtocolConfig(server: {}, client: {}),
          ),
        ], defaultContainerName: 'amnezia-awg'),
      );
      await pumpApp(tester);
      await go(tester, '${AppRoutes.serverDetails}?id=stored');

      await tester.ensureVisible(find.text('Add a protocol'));
      await tester.tap(find.text('Add a protocol'));
      await tester.pumpAndSettle();

      expect(find.text('Already on this server'), findsOneWidget);
      expect(
        container.read(setupControllerProvider).container,
        isNot(DockerContainer.awgAlt),
      );
    });

    testWidgets('the remembered server key is shown on the card', (
      tester,
    ) async {
      seedServer(storedServer());
      stores.knownHosts = InMemorySecureStore(
        entries: const <String, Object?>{
          StorageKeys.knownHosts: {'203.0.113.10': 'SHA256:abcdef'},
        },
      );
      await pumpApp(tester);
      await go(tester, '${AppRoutes.serverDetails}?id=stored');

      expect(find.text('SHA256:abcdef'), findsOneWidget);
    });

    testWidgets('the port and the subnet are checked before anything starts', (
      tester,
    ) async {
      await pumpApp(tester);
      await go(tester, AppRoutes.setupCredentials);

      await fillCredentials(tester);
      await tapButton(tester, 'Check access');
      await tapButton(tester, 'Next');

      await tester.enterText(
        find.widgetWithText(AppTextField, 'Port').first,
        '99999',
      );
      await tester.enterText(
        find.widgetWithText(AppTextField, 'Tunnel subnet').first,
        'not an address',
      );
      // The field brings its caret into view a frame later.
      await settle(tester);
      await tapButton(tester, 'Install');

      expect(
        find.text('The port is a number from 1 to 65535.'),
        findsOneWidget,
      );
      expect(
        find.text('The subnet is an address like 10.8.1.0.'),
        findsOneWidget,
      );
      expect(connections, 1);
    });
  });
}
