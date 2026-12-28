import 'dart:async';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/ssh_password_auth.dart';
import 'package:verqis_client/data/ssh/private_key.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/l10n/failure_message.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/ssh/closed_key_fixture.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';
import '../wait_for.dart';

/// What a stock Debian machine answers to the probe of password sign-in.
const String _passwordLoginOn =
    'include=yes\ndeclared=no\nsystemd=yes\n'
    'passwordauthentication yes\nkbdinteractiveauthentication no\n';

void main() {
  late AppLocalizations l10n;
  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late FakeSshSession session;
  late ProviderContainer container;
  AppFailure? connectFailure;
  AppFailure? changeFailure;
  Future<void>? changeHeld;
  String? changedTo;

  int? refusedPort;
  late List<ServerCredentials> attempts;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    rootBundle.clear();
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    session = FakeSshSession();
    session.answer('sshd -T', stdout: _passwordLoginOn);
    connectFailure = null;
    changeFailure = null;
    changeHeld = null;
    changedTo = null;
    refusedPort = null;
    attempts = <ServerCredentials>[];

    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(servers: store).overrides,
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(({
          required String hostName,
          required credentials,
          checkHostKey,
        }) async {
          attempts.add(credentials);
          final failure = connectFailure;
          if (failure != null) throw failure;
          if (credentials.port == refusedPort) {
            throw const SshFailure(SshFailureReason.unreachable);
          }
          return session;
        }),
        sshChangePasswordProvider.overrideWithValue(({
          required String hostName,
          required credentials,
          required newPassword,
          currentPassword,
          checkHostKey,
        }) async {
          final failure = changeFailure;
          if (failure != null) throw failure;
          await changeHeld;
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

  Future<void> settle(WidgetTester tester) async {
    for (var frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2)),
      );
    }
    await tester.pump();
  }

  Future<void> openAccess(
    WidgetTester tester, {
    String secret = 'old-password',
    String? accessKey,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 2000);
    addTearDown(tester.view.reset);

    final decoded = decodeServer(id: 'server-1', json: amneziaServerJson());
    await container.read(serversControllerProvider.future);
    await container
        .read(serversControllerProvider.notifier)
        .add(
          Server(
            id: decoded.id,
            name: decoded.name,
            hostName: decoded.hostName,
            containers: decoded.containers,
            defaultContainerName: decoded.defaultContainerName,
            credentials: ServerCredentials(
              userName: 'root',
              secretData: secret,
            ),
            accessKey: accessKey,
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
    container.read(routerProvider).go('${AppRoutes.serverAccess}?id=server-1');
    await settle(tester);
  }

  ServerCredentials? stored() => container
      .read(serversControllerProvider)
      .value
      ?.servers
      .withId('server-1')
      ?.credentials;

  Future<void> fill(WidgetTester tester, String user, String secret) async {
    final fields = find.byType(AppTextField);
    await tester.enterText(fields.at(1), user);
    await tester.tap(find.byTooltip(l10n.commonReveal));
    await tester.pump();
    await tester.enterText(fields.at(2), secret);
    await settle(tester);
  }

  testWidgets('the stored credentials fill the fields', (tester) async {
    await openAccess(tester);

    expect(find.text(l10n.screenServerAccess), findsWidgets);
    expect(find.text('root'), findsOneWidget);
  });

  testWidgets('the stored password is named until it is asked for', (
    tester,
  ) async {
    await openAccess(tester);

    expect(find.text(l10n.setupCredentialsStoredPassword), findsOneWidget);
    expect(find.text('old-password'), findsNothing);

    await tester.tap(find.byTooltip(l10n.commonReveal));
    await tester.pump();
    expect(find.text('old-password'), findsOneWidget);

    await tester.tap(find.byTooltip(l10n.commonHide));
    await tester.pump();
    expect(find.text('old-password'), findsNothing);
  });

  testWidgets('a stored key is named, not printed', (tester) async {
    await openAccess(tester, secret: _somePrivateKey);

    expect(find.text(l10n.setupCredentialsStoredKey), findsOneWidget);
    expect(find.textContaining('PRIVATE KEY'), findsNothing);
  });

  testWidgets('what the server accepts replaces what was stored', (
    tester,
  ) async {
    await openAccess(tester);
    await fill(tester, 'admin', 'new-password');

    await tester.tap(find.text(l10n.serverAccessSave));
    await settle(tester);

    expect(attempts.single.userName, 'admin');
    expect(attempts.single.secretData, 'new-password');
    expect(stored()?.userName, 'admin');
    expect(stored()?.secretData, 'new-password');
  });

  testWidgets('a refusal keeps the old credentials and says why', (
    tester,
  ) async {
    await openAccess(tester);
    connectFailure = const SshFailure(SshFailureReason.authentication);
    await fill(tester, 'admin', 'wrong');

    await tester.tap(find.text(l10n.serverAccessSave));
    await settle(tester);

    expect(
      find.text(
        const SshFailure(SshFailureReason.authentication).localized(l10n),
      ),
      findsOneWidget,
    );
    expect(stored()?.userName, 'root');
    expect(stored()?.secretData, 'old-password');
  });

  group('an expired password', () {
    Future<void> changeTo(WidgetTester tester, String password) async {
      connectFailure = const SshFailure(SshFailureReason.passwordExpired);
      await tester.tap(find.text(l10n.serverAccessSave));
      await settle(tester);
      await tester.tap(find.text(l10n.sshPasswordChange));
      await settle(tester);
      await tester.enterText(
        find.widgetWithText(AppTextField, l10n.sshPasswordChangeNew),
        password,
      );
      await tester.enterText(
        find.widgetWithText(AppTextField, l10n.sshPasswordChangeRepeat),
        password,
      );
      await tester.tap(find.text(l10n.sshPasswordChangeSubmit));
      await settle(tester);
    }

    testWidgets('is replaced on the server and stored', (tester) async {
      await openAccess(tester);

      await changeTo(tester, 'fresh password');

      expect(changedTo, 'fresh password');
      expect(attempts.last.secretData, 'fresh password');
      expect(stored()?.secretData, 'fresh password');
      expect(find.text(l10n.sshPasswordExpiredTitle), findsNothing);
    });

    testWidgets('is stored with its sheet closed while the server takes it', (
      tester,
    ) async {
      await openAccess(tester);
      final taken = Completer<void>();
      changeHeld = taken.future;
      await changeTo(tester, 'fresh password');

      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      expect(find.text(l10n.sshPasswordChangeSubmit), findsNothing);
      taken.complete();
      await settle(tester);

      expect(changedTo, 'fresh password');
      expect(stored()?.secretData, 'fresh password');
    });

    testWidgets('a new one the server refuses is named in its words', (
      tester,
    ) async {
      await openAccess(tester);
      changeFailure = const SshFailure(
        SshFailureReason.newPasswordRejected,
        said: 'You must choose a longer password.',
      );

      await changeTo(tester, 'abc');

      expect(
        find.text(
          l10n.failureSshNewPasswordRejectedSaid(
            'You must choose a longer password.',
          ),
        ),
        findsOneWidget,
      );
      expect(stored()?.secretData, 'old-password');
    });
  });

  testWidgets('a key closed by a passphrase is stored open', (tester) async {
    await openAccess(tester);
    await fill(tester, 'root', closedKey);

    await tester.tap(find.text(l10n.serverAccessSave));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(AppTextField, l10n.setupPassphraseLabel),
      closedKeyPassphrase,
    );
    await tester.tap(find.text(l10n.commonApply));
    await waitFor(
      tester,
      () => !isEncryptedPrivateKey(stored()?.secretData ?? closedKey),
    );
    await settle(tester);

    expect(isEncryptedPrivateKey(attempts.first.secretData), isFalse);
    expect(isPrivateKey(stored()?.secretData ?? ''), isTrue);
    expect(isEncryptedPrivateKey(stored()?.secretData ?? ''), isFalse);
  });

  Server? server() => container
      .read(serversControllerProvider)
      .value
      ?.servers
      .withId('server-1');

  String commandsOf() => session.commands.join('\n');

  group('the key of this installation', () {
    testWidgets('a machine held by a password is offered one', (tester) async {
      await openAccess(tester);

      expect(find.text(l10n.serverAccessKeyPassword), findsOneWidget);
      expect(find.text(l10n.serverAccessKeyIssue), findsOneWidget);
      expect(find.text(l10n.serverAccessKeyRevoke), findsNothing);
    });

    testWidgets('issuing puts a line on the machine and forgets the password', (
      tester,
    ) async {
      await openAccess(tester);

      await tester.tap(find.text(l10n.serverAccessKeyIssue));
      await settle(tester);

      expect(server()?.accessKey, startsWith('ssh-ed25519 '));
      expect(commandsOf(), contains('authorized_keys'));
      expect(commandsOf(), contains(server()!.accessKey!));
      expect(
        server()?.credentials?.secretData,
        contains('OPENSSH PRIVATE KEY'),
      );
      expect(find.text(l10n.serverAccessKeyIssued), findsOneWidget);
    });

    testWidgets('a machine that refuses the key keeps the password', (
      tester,
    ) async {
      await openAccess(tester);
      session.answer('authorized_keys', exitCode: 1);

      await tester.tap(find.text(l10n.serverAccessKeyIssue));
      await settle(tester);

      expect(
        find.text(
          const SshFailure(SshFailureReason.accessKeyRefused).localized(l10n),
        ),
        findsOneWidget,
      );
      expect(server()?.accessKey, isNull);
      expect(server()?.credentials?.secretData, 'old-password');
    });

    testWidgets('the fingerprint of the issued key is on the card', (
      tester,
    ) async {
      await openAccess(tester, secret: _somePrivateKey, accessKey: _accessKey);

      expect(find.text(l10n.serverAccessKeyFingerprint), findsOneWidget);
      expect(find.text(_accessKeyFingerprint), findsOneWidget);
    });

    testWidgets('a machine held by a password has no fingerprint to show', (
      tester,
    ) async {
      await openAccess(tester);

      expect(find.text(l10n.serverAccessKeyFingerprint), findsNothing);
    });

    testWidgets('going back to the password proves it before removing', (
      tester,
    ) async {
      await openAccess(tester, secret: _somePrivateKey, accessKey: _accessKey);

      expect(find.text(l10n.serverAccessKeyIssued), findsOneWidget);
      await tester.holdToConfirm(
        find.widgetWithText(AppHoldButton, l10n.serverAccessKeyRevoke),
      );
      await settle(tester);

      await tester.enterText(
        find.byType(AppTextField).last,
        'back-to-the-password',
      );
      await tester.tap(find.text(l10n.commonApply));
      await settle(tester);

      expect(attempts.last.secretData, 'back-to-the-password');
      expect(commandsOf(), contains('grep -vxF'));
      expect(
        commandsOf().indexOf(sshPasswordAuthOnCommand),
        lessThan(commandsOf().indexOf('grep -vxF')),
      );
      expect(commandsOf(), contains(_accessKey));
      expect(server()?.accessKey, isNull);
      expect(server()?.credentials?.secretData, 'back-to-the-password');
    });

    testWidgets('a password the machine refuses leaves the key alone', (
      tester,
    ) async {
      await openAccess(tester, secret: _somePrivateKey, accessKey: _accessKey);
      await tester.holdToConfirm(
        find.widgetWithText(AppHoldButton, l10n.serverAccessKeyRevoke),
      );
      await settle(tester);

      connectFailure = const SshFailure(SshFailureReason.authentication);
      await tester.enterText(find.byType(AppTextField).last, 'not it');
      await tester.tap(find.text(l10n.commonApply));
      await settle(tester);

      expect(server()?.accessKey, _accessKey);
      expect(server()?.credentials?.secretData, _somePrivateKey);
    });

    testWidgets('a line nothing walks by is named when the machine is asked', (
      tester,
    ) async {
      await openAccess(tester);
      session.answer('grep -F', stdout: '$_accessKey\n');

      await tester.tap(find.text(l10n.serverAccessKeyInspect));
      await settle(tester);

      expect(find.text(l10n.serverAccessKeyStrayTitle), findsOneWidget);
      expect(
        find.text(l10n.serverAccessKeyStrayMessage('Test')),
        findsOneWidget,
      );

      await tester.ensureVisible(find.text(l10n.serverAccessKeyStrayRemove));
      await tester.holdToConfirm(find.text(l10n.serverAccessKeyStrayRemove));
      await settle(tester);

      expect(commandsOf(), contains('grep -vxF'));
      expect(commandsOf(), contains(_accessKey));
    });

    testWidgets('a machine with nothing of ours says so', (tester) async {
      await openAccess(tester);

      await tester.tap(find.text(l10n.serverAccessKeyInspect));
      await settle(tester);

      expect(find.text(l10n.serverAccessKeyNoStray), findsOneWidget);
      expect(find.text(l10n.serverAccessKeyStrayTitle), findsNothing);
    });
  });

  group('password sign-in', () {
    const passwordLoginOff =
        'include=yes\ndeclared=no\nsystemd=yes\n'
        'passwordauthentication no\nkbdinteractiveauthentication no\n';

    void standGuard() {
      session.answer('systemd-run', stdout: 'armed\n');
      session.answer('echo unarmed', stdout: 'unarmed\n');
    }

    Future<void> turnOff(WidgetTester tester) async {
      await tester.tap(find.text(l10n.sshPasswordLoginTitle));
      await settle(tester);
    }

    testWidgets('a machine the app reaches by password needs a key first', (
      tester,
    ) async {
      await openAccess(tester);

      expect(find.text(l10n.sshPasswordLoginNeedsKey), findsOneWidget);
      expect(commandsOf(), isNot(contains('sshd -T')));
    });

    testWidgets('turned off, only a key opens the machine', (tester) async {
      session.answerEach('sshd -T', [
        _passwordLoginOn,
        _passwordLoginOn,
        passwordLoginOff,
      ]);
      session.answer('sshd -t', stdout: 'valid\n');
      standGuard();
      await openAccess(tester, secret: _somePrivateKey);

      await turnOff(tester);

      expect(commandsOf(), contains('PasswordAuthentication no'));
      expect(commandsOf(), isNot(contains(sshPasswordAuthOnCommand)));
      expect(find.text(l10n.sshPasswordLoginOff), findsOneWidget);
    });

    testWidgets('a configuration sshd refuses is taken back', (tester) async {
      session.answer('sshd -t', stdout: '');
      standGuard();
      await openAccess(tester, secret: _somePrivateKey);

      await turnOff(tester);

      final commands = commandsOf();
      expect(
        commands.indexOf(sshPasswordAuthOnCommand),
        lessThan(commands.indexOf('echo unarmed')),
      );
      expect(find.text(l10n.sshPasswordLoginOn), findsOneWidget);
    });
  });

  group('the SSH port of the machine', () {
    /// Ubuntu 22.10 and later hand the socket to systemd, and `Port` in
    /// `sshd_config` is then read by nothing.
    void answerSocketMachine() {
      session.answer(
        'systemctl is-active ssh.socket',
        stdout: 'socket=active\nunit=ssh\ninclude=yes\nlistening=22\n',
      );
      session
        ..answer('systemd-run', stdout: 'armed\n')
        ..answer('is-active --quiet', stdout: 'unarmed\n');
    }

    Future<void> moveTo(WidgetTester tester, String port) async {
      await tester.enterText(find.byType(AppTextField).at(3), port);
      await settle(tester);
      await tester.tap(find.text(l10n.sshPortApply));
      await settle(tester);
    }

    testWidgets('a socket-activated machine is moved through ListenStream', (
      tester,
    ) async {
      answerSocketMachine();
      await openAccess(tester);

      await moveTo(tester, '2222');

      expect(
        session.commands.any(
          (command) => command.contains('ListenStream=0.0.0.0:2222'),
        ),
        isTrue,
      );
      expect(stored()?.port, 2222);
    });

    testWidgets('the new port is proved before the record is rewritten', (
      tester,
    ) async {
      answerSocketMachine();
      await openAccess(tester);

      await moveTo(tester, '2222');

      expect(attempts.map((each) => each.port), contains(2222));
      expect(stored()?.port, 2222);
    });

    testWidgets('a port that answers nowhere puts the machine back', (
      tester,
    ) async {
      answerSocketMachine();
      await openAccess(tester);
      refusedPort = 2222;

      await moveTo(tester, '2222');

      expect(
        session.commands.any((command) => command.contains('rm -f')),
        isTrue,
      );
      expect(stored()?.port, 22);
      expect(find.text(l10n.sshPortReverted), findsOneWidget);
    });

    testWidgets(
      'a port something else holds is refused before anything moves',
      (tester) async {
        answerSocketMachine();
        session.answer(
          'lsof',
          stdout: 'awg-quick 1201 root 9u IPv4 TCP *:2222 (LISTEN)',
        );
        await openAccess(tester);

        await moveTo(tester, '2222');

        expect(
          session.commands.any((command) => command.contains('ListenStream')),
          isFalse,
        );
        expect(stored()?.port, 22);
        expect(find.text(l10n.sshPortBusy), findsOneWidget);
      },
    );

    testWidgets('a number no port could be is refused on the screen', (
      tester,
    ) async {
      answerSocketMachine();
      await openAccess(tester);

      await moveTo(tester, '70000');

      expect(find.text(l10n.sshPortInvalid), findsOneWidget);
      expect(attempts.map((each) => each.port), isNot(contains(70000)));
    });
  });
}

/// A throwaway OpenSSH key, with the fingerprint `ssh-keygen -lf` printed.
const String _accessKey =
    'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMo/oaq69ANQhU3xr54IW9wXmpgO/wPQYBGs'
    'bZ8opODh verqis@Test';
const String _accessKeyFingerprint =
    'SHA256:+VOostZvOETcma1GKLCSgVRbbRkppMPqTn+0enbpB+A';

/// Any key: the screen reads only that the secret is a key, not a password.
const String _somePrivateKey =
    '-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n'
    '-----END OPENSSH PRIVATE KEY-----\n';
